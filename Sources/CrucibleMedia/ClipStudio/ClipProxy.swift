import AVFoundation
import CoreImage
import CrucibleCore
import Foundation
import MidgarCore
import VideoToolbox

/// A small copy of one piece of the title in which every frame stands on its own, so any of them is on screen as fast as it can be
/// decoded, however far apart the key frames of the title are.
package struct ClipReel: @unchecked Sendable {
    let asset: AVURLAsset
    package let range: ClosedRange<Double>
}

/// A frame for the timeline, `seconds` into the title.
package struct ClipThumb: @unchecked Sendable {
    package let seconds: Double
    package let image: CGImage
}

/// Makes reels out of pieces as they arrive, the one nearest to where the viewer is first. Each piece is decoded once: the frames
/// of the timeline and the black bars of the picture are read on the way.
package actor ClipProxyMaker {
    package struct Progress: Sendable {
        /// Every reel made so far, in order.
        package let reels: [ClipReel]
        package let thumbs: [ClipThumb]
        package let picture: ClipPicture
    }

    /// The most a reel's shorter side measures, and how often the timeline gets a frame.
    private static let shortSide = 360.0
    package static let thumbStep = 0.5
    private static let thumbHeight = 120
    private static let barStep = 2.0
    /// Pieces made at the same time: two keep the decoder and the encoder both busy, but of a picture larger than HD one is as fast,
    /// and leaves the decoder something for the player a finger is moving through.
    private static func hands(for piece: ClipMaterial) -> Int { min(piece.frameSize.width, piece.frameSize.height) > 1100 ? 1 : 2 }

    private let folder: URL
    private let onProgress: @Sendable (Progress) async -> Void
    private var waiting: [ClipSource.Arrival] = []
    private var reels: [ClipReel] = []
    private var thumbs: [ClipThumb] = []
    private var bars: [PictureBars.Frame] = []
    private var focus: Double
    private var working = 0
    private var isStopped = false

    package init(folder: URL, focus: Double, onProgress: @escaping @Sendable (Progress) async -> Void) {
        self.folder = folder
        self.focus = focus
        self.onProgress = onProgress
    }

    package func add(_ arrival: ClipSource.Arrival) {
        guard !isStopped else { return }
        waiting.append(arrival)
        takeUp()
    }

    /// Where the viewer is, which decides what is made next.
    package func look(at seconds: Double) { focus = seconds }

    package func stop() {
        isStopped = true
        waiting = []
    }

    private func takeUp() {
        while !isStopped, let next = nearest(), working < Self.hands(for: waiting[next].piece) {
            working += 1
            let arrival = waiting.remove(at: next)
            Task(priority: .userInitiated) { await make(arrival) }
        }
    }

    private func nearest() -> Int? {
        waiting.indices.min { distance(waiting[$0]) < distance(waiting[$1]) }
    }

    private func distance(_ arrival: ClipSource.Arrival) -> Double {
        let range = arrival.piece.range
        return max(range.lowerBound - focus, focus - range.upperBound, 0)
    }

    private func make(_ arrival: ClipSource.Arrival) async {
        let started = ContinuousClock.now
        let made = await Self.copy(arrival.piece, to: folder.appendingPathComponent("reel-\(UUID().uuidString).mp4"))
        try? FileManager.default.removeItem(at: arrival.file)
        working -= 1
        guard !isStopped else { return }
        if let made {
            reels = (reels + [made.reel]).sorted { $0.range.lowerBound < $1.range.lowerBound }
            thumbs = (thumbs + made.thumbs).sorted { $0.seconds < $1.seconds }
            bars += made.bars
            MidgarLog.debug("Clip: reel of \(made.frames) frames in \((ContinuousClock.now - started).milliseconds) ms", category: .playback)
            await onProgress(Progress(reels: reels, thumbs: thumbs, picture: PictureBars.picture(in: bars)))
        } else {
            MidgarLog.error("Clip: no reel of the piece at \(Int(arrival.piece.range.lowerBound)) s", category: .playback)
        }
        takeUp()
    }

    // MARK: - One piece

    private struct Made: Sendable {
        let reel: ClipReel
        let thumbs: [ClipThumb]
        let bars: [PictureBars.Frame]
        let frames: Int
    }

    private nonisolated static func copy(_ piece: ClipMaterial, to url: URL) async -> Made? {
        let size = small(piece.frameSize)
        guard let track = piece.composition.tracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: piece.composition),
              let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return nil }
        let output = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ])
        output.videoComposition = shrinking(track, of: piece, to: size)
        output.alwaysCopiesSampleData = false
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings(size, frameRate: piece.frameRate))
        input.expectsMediaDataInRealTime = false
        guard reader.canAdd(output), writer.canAdd(input) else { return nil }
        reader.add(output)
        writer.add(input)
        guard reader.startReading(), writer.startWriting() else { return nil }
        let job = Job(reader: reader, output: output, writer: writer, input: input, origin: piece.origin, begins: track.segments.firstPicture ?? .zero)
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { job.run(url: url, frame: 1 / piece.frameRate) { continuation.resume(returning: $0) } }
        }
    }

    private nonisolated static func small(_ size: CGSize) -> CGSize {
        let scale = min(1, shortSide / max(min(size.width, size.height), 1))
        return CGSize(width: max((size.width * scale / 2).rounded() * 2, 2), height: max((size.height * scale / 2).rounded() * 2, 2))
    }

    /// AVFoundation's own drawing, which brings HDR down to standard video as it shrinks the picture.
    private nonisolated static func shrinking(_ track: AVAssetTrack, of piece: ClipMaterial, to size: CGSize) -> AVVideoComposition {
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(CGAffineTransform(scaleX: size.width / piece.frameSize.width, y: size.height / piece.frameSize.height), at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: piece.composition.duration + CMTime(value: 1, timescale: 1))
        instruction.layerInstructions = [layer]
        let video = AVMutableVideoComposition()
        video.renderSize = size
        video.frameDuration = CMTime(seconds: 1 / piece.frameRate, preferredTimescale: 90_000)
        video.sourceTrackIDForFrameTiming = track.trackID
        video.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        video.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        video.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        video.instructions = [instruction]
        return video
    }

    private nonisolated static func settings(_ size: CGSize, frameRate: Double) -> [String: Any] {
        [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [
                AVVideoMaxKeyFrameIntervalKey: 1,
                AVVideoAllowFrameReorderingKey: false,
                AVVideoAverageBitRateKey: Int(size.width * size.height * frameRate * 1.2),
                AVVideoExpectedSourceFrameRateKey: Int(frameRate.rounded()),
            ],
        ]
    }

    /// One piece on its way through the decoder and the encoder, all on one queue.
    private struct Job: @unchecked Sendable {
        let reader: AVAssetReader
        let output: AVAssetReaderVideoCompositionOutput
        let writer: AVAssetWriter
        let input: AVAssetWriterInput
        let origin: Double
        let begins: CMTime

        func run(url: URL, frame: Double, done: @escaping @Sendable (Made?) -> Void) {
            let notes = Notes()
            let queue = DispatchQueue(label: "com.guitaripod.crucible.clip-reel", qos: .userInitiated)
            input.requestMediaDataWhenReady(on: queue) {
                while input.isReadyForMoreMediaData {
                    guard let sample = output.copyNextSampleBuffer() else {
                        input.markAsFinished()
                        return finish(notes, url: url, frame: frame, done: done)
                    }
                    let time = sample.presentationTimeStamp
                    if time < begins { continue }
                    if notes.first == nil {
                        notes.first = time
                        writer.startSession(atSourceTime: time)
                    }
                    notes.last = time
                    notes.count += 1
                    if let buffer = sample.imageBuffer { notes.look(at: buffer, seconds: origin + time.seconds) }
                    guard input.append(sample) else {
                        reader.cancelReading()
                        input.markAsFinished()
                        return finish(notes, url: url, frame: frame, done: done)
                    }
                }
            }
        }

        private func finish(_ notes: Notes, url: URL, frame: Double, done: @escaping @Sendable (Made?) -> Void) {
            guard reader.status == .completed, let first = notes.first, let last = notes.last else {
                writer.cancelWriting()
                return done(nil)
            }
            let made = Made(
                reel: ClipReel(asset: AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true]), range: (origin + first.seconds)...(origin + last.seconds + frame)),
                thumbs: notes.thumbs, bars: notes.bars, frames: notes.count
            )
            writer.finishWriting { done(writer.status == .completed ? made : nil) }
        }
    }

    /// What is written down about a piece while it passes by; only ever touched on its job's queue.
    private final class Notes: @unchecked Sendable {
        var first: CMTime?
        var last: CMTime?
        var count = 0
        var thumbs: [ClipThumb] = []
        var bars: [PictureBars.Frame] = []
        private var nextThumb = -Double.infinity
        private var nextBars = -Double.infinity

        func look(at buffer: CVPixelBuffer, seconds: Double) {
            if seconds >= nextThumb {
                nextThumb = ((seconds / ClipProxyMaker.thumbStep).rounded(.down) + 1) * ClipProxyMaker.thumbStep
                if let image = Self.image(of: buffer) { thumbs.append(ClipThumb(seconds: seconds, image: image)) }
            }
            if seconds >= nextBars {
                nextBars = seconds + ClipProxyMaker.barStep
                if let frame = Self.brightness(of: buffer) { bars.append(frame) }
            }
        }

        private static func image(of buffer: CVPixelBuffer) -> CGImage? {
            let picture = CIImage(cvPixelBuffer: buffer)
            let scale = min(1, CGFloat(ClipProxyMaker.thumbHeight) / picture.extent.height)
            let small = picture.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            return ClipPainter.context.createCGImage(small, from: small.extent.integral, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        }

        /// The brightness plane, every other row and every eighth column of it.
        private static func brightness(of buffer: CVPixelBuffer) -> PictureBars.Frame? {
            guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return nil }
            let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
            let (rows, columns) = (CVPixelBufferGetHeightOfPlane(buffer, 0) / 2, CVPixelBufferGetWidthOfPlane(buffer, 0) / 8)
            let bytes = base.assumingMemoryBound(to: UInt8.self)
            var values = [UInt8]()
            values.reserveCapacity(rows * columns)
            for row in 0..<rows {
                for column in 0..<columns { values.append(bytes[row * 2 * stride + column * 8]) }
            }
            return PictureBars.Frame(columns: columns, rows: rows, values: values)
        }
    }
}
