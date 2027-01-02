import AVFoundation
import CrucibleCore
import Foundation
import MidgarCore

/// Everything a finished clip is made of. Two orders that are equal make the same file.
package struct ClipOrder: Sendable {
    package let material: ClipMaterial
    package let range: ClosedRange<Double>
    package let recipe: ClipRecipe
    package let picture: ClipPicture
    package let words: ClipWords

    package init(material: ClipMaterial, range: ClosedRange<Double>, recipe: ClipRecipe, picture: ClipPicture, words: ClipWords) {
        self.material = material
        self.range = range
        self.recipe = recipe
        self.picture = picture
        self.words = words
    }

    package func makesTheSame(as other: ClipOrder) -> Bool {
        range == other.range && recipe == other.recipe && picture == other.picture && words == other.words
    }
}

/// Writes a clip as an H.264 and AAC film with its index in front, which every app, site and phone it may be sent to plays.
package enum ClipExporter {
    /// How long the sound takes to come in and go, so a cut in the middle of a word does not click.
    private static let fade = 0.03

    package static func write(_ order: ClipOrder, to url: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let started = ContinuousClock.now
        try? FileManager.default.removeItem(at: url)
        let timeline = try cut(order)
        let layout = ClipLayout(recipe: order.recipe, frameWidth: order.material.frameSize.width, frameHeight: order.material.frameSize.height, picture: order.picture)
        let painter = ClipPainter(
            layout: layout, recipe: order.recipe, range: order.range,
            overlays: order.words.overlays(recipe: order.recipe, layout: layout, range: order.range),
            begins: order.range.lowerBound, pace: order.recipe.speed.rawValue
        )
        let isNormal = order.recipe.speed == .normal
        let frameRate = isNormal ? order.material.frameRate : 30
        let run = try Run(
            timeline: timeline, video: ClipPainterBox(painter).videoComposition(duration: timeline.duration, frameRate: isNormal ? nil : frameRate),
            layout: layout, frameRate: frameRate, fade: fade, title: order.words.title, url: url, progress: progress
        )
        do {
            try await withTaskCancellationHandler { try await run.finish() } onCancel: { run.cancel() }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        let took = (ContinuousClock.now - started).milliseconds
        let length = timeline.duration.seconds
        MidgarLog.notice(
            "Clip: wrote \(String(format: "%.1f", length)) s at \(layout.width)x\(layout.height) in \(took) ms, \(String(format: "%.1f", length * 1000 / Double(max(took, 1))))x as fast as it plays, look=\(order.recipe.look.rawValue)",
            category: .playback
        )
    }

    /// The stretch of the title on a timeline of its own, at the speed it plays at.
    private static func cut(_ order: ClipOrder) throws -> AVComposition {
        let source = order.material.composition
        let timeline = AVMutableComposition()
        let stretch = CMTimeRange(start: order.material.time(at: order.range.lowerBound), end: order.material.time(at: order.range.upperBound))
        for (kind, id) in [(AVMediaType.video, CMPersistentTrackID(1)), (.audio, 2)] {
            guard let track = source.tracks(withMediaType: kind).first, let copy = timeline.addMutableTrack(withMediaType: kind, preferredTrackID: id) else { continue }
            let part = stretch.intersection(track.timeRange)
            guard part.duration > .zero else { continue }
            try copy.insertTimeRange(part, of: track, at: part.start - stretch.start)
        }
        guard timeline.duration > .zero else { throw ClipMaterialError.noPicture }
        if order.recipe.speed != .normal {
            let whole = CMTimeRange(start: .zero, duration: timeline.duration)
            timeline.scaleTimeRange(whole, toDuration: CMTimeMultiplyByFloat64(whole.duration, multiplier: 1 / order.recipe.speed.rawValue))
        }
        return timeline
    }

    /// One file being written. Picture and sound each have a queue, and the file is done when both are.
    private final class Run: @unchecked Sendable {
        private let reader: AVAssetReader
        private let writer: AVAssetWriter
        private var lanes: [(output: AVAssetReaderOutput, input: AVAssetWriterInput)] = []
        private let duration: Double
        private let progress: @Sendable (Double) -> Void

        init(
            timeline: AVComposition, video: AVVideoComposition, layout: ClipLayout, frameRate: Double, fade: Double, title: String, url: URL,
            progress: @escaping @Sendable (Double) -> Void
        ) throws {
            reader = try AVAssetReader(asset: timeline)
            writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
            duration = timeline.duration.seconds
            self.progress = progress
            writer.shouldOptimizeForNetworkUse = true
            writer.metadata = [Self.name(title)]

            let picture = AVAssetReaderVideoCompositionOutput(videoTracks: timeline.tracks(withMediaType: .video), videoSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            ])
            picture.videoComposition = video
            picture.alwaysCopiesSampleData = false
            add(picture, AVAssetWriterInput(mediaType: .video, outputSettings: Self.pictureSettings(layout, frameRate: frameRate)))

            let sounds = timeline.tracks(withMediaType: .audio)
            guard let sound = sounds.first, sound.timeRange.duration > .zero else { return }
            let heard = AVAssetReaderAudioMixOutput(audioTracks: sounds, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            ])
            heard.audioTimePitchAlgorithm = .spectral
            heard.audioMix = Self.fades(sound, over: fade, of: timeline.duration)
            add(heard, AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 192_000,
            ]))
        }

        private func add(_ output: AVAssetReaderOutput, _ input: AVAssetWriterInput) {
            guard reader.canAdd(output), writer.canAdd(input) else { return }
            input.expectsMediaDataInRealTime = false
            reader.add(output)
            writer.add(input)
            lanes.append((output, input))
        }

        private static func pictureSettings(_ layout: ClipLayout, frameRate: Double) -> [String: Any] {
            [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: layout.width,
                AVVideoHeightKey: layout.height,
                AVVideoColorPropertiesKey: [
                    AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                    AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                    AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
                ],
                AVVideoCompressionPropertiesKey: [
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                    AVVideoAverageBitRateKey: layout.bitrate(frameRate: frameRate),
                    AVVideoExpectedSourceFrameRateKey: Int(frameRate.rounded()),
                    AVVideoMaxKeyFrameIntervalDurationKey: 2,
                ],
            ]
        }

        private static func fades(_ track: AVAssetTrack, over fade: Double, of duration: CMTime) -> AVAudioMix {
            let length = CMTime(seconds: min(fade, duration.seconds / 4), preferredTimescale: 48_000)
            let volume = AVMutableAudioMixInputParameters(track: track)
            volume.setVolumeRamp(fromStartVolume: 0, toEndVolume: 1, timeRange: CMTimeRange(start: .zero, duration: length))
            volume.setVolumeRamp(fromStartVolume: 1, toEndVolume: 0, timeRange: CMTimeRange(start: duration - length, duration: length))
            let mix = AVMutableAudioMix()
            mix.inputParameters = [volume]
            return mix
        }

        private static func name(_ title: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = .commonIdentifierTitle
            item.value = title as NSString
            item.extendedLanguageTag = "und"
            return item
        }

        func cancel() { reader.cancelReading() }

        func finish() async throws {
            try Task.checkCancellation()
            guard reader.startReading() else { throw reader.error ?? ClipMaterialError.noPicture }
            guard writer.startWriting() else { throw writer.error ?? ClipMaterialError.noPicture }
            writer.startSession(atSourceTime: .zero)
            await withTaskGroup(of: Void.self) { group in
                for index in lanes.indices { group.addTask { await self.pump(index) } }
            }
            guard reader.status == .completed, writer.status == .writing else {
                let error = Task.isCancelled ? CancellationError() : reader.error ?? writer.error ?? ClipMaterialError.noPicture
                reader.cancelReading()
                writer.cancelWriting()
                throw error
            }
            writer.endSession(atSourceTime: CMTime(seconds: duration, preferredTimescale: 90_000))
            await writer.finishWriting()
            guard writer.status == .completed else { throw writer.error ?? ClipMaterialError.noPicture }
            progress(1)
        }

        private func pump(_ index: Int) async {
            let (output, input) = lanes[index]
            let box = Lane(output: output, input: input)
            let isPicture = index == 0
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let queue = DispatchQueue(label: "com.guitaripod.crucible.clip-export.\(index)", qos: .userInitiated)
                box.input.requestMediaDataWhenReady(on: queue) { [self] in
                    while box.input.isReadyForMoreMediaData {
                        guard let sample = box.output.copyNextSampleBuffer(), box.input.append(sample) else {
                            if writer.status == .failed { reader.cancelReading() }
                            box.input.markAsFinished()
                            return continuation.resume()
                        }
                        if isPicture, duration > 0 { progress(min(sample.presentationTimeStamp.seconds / duration, 0.99)) }
                    }
                }
            }
        }

        /// One track on its way from the reader to the writer, touched only from the queue that feeds its input.
        private struct Lane: @unchecked Sendable {
            let output: AVAssetReaderOutput
            let input: AVAssetWriterInput
        }
    }
}
