import AVFoundation
import CrucibleCore
import Foundation

/// A stretch of a title in a file on the device, its picture and sound lined up on one timeline that begins at `origin`.
package struct ClipMaterial: @unchecked Sendable {
    package let composition: AVComposition
    /// Where the timeline begins, in seconds into the title.
    package let origin: Double
    /// What of the title is here, from the first frame to the last.
    package let range: ClosedRange<Double>
    package let frameSize: CGSize
    package let frameRate: Double

    package func time(at titleSeconds: Double) -> CMTime {
        CMTime(seconds: max(titleSeconds - origin, 0), preferredTimescale: 90_000)
    }

    package func titleSeconds(at time: CMTime) -> Double { time.seconds + origin }

    /// Stretches that follow one another, in files of their own because the server started over between them, as one. Where two hold the
    /// same moment the earlier one is shown.
    static func joined(_ stretches: [ClipMaterial]) throws -> ClipMaterial? {
        guard let first = stretches.first, stretches.count > 1, let whole = first.composition.mutableCopy() as? AVMutableComposition else { return stretches.first }
        var end = first.range.upperBound
        for next in stretches.dropFirst() where next.range.upperBound > end {
            let start = max(end, next.range.lowerBound)
            let place = first.time(at: start)
            if whole.duration > place { whole.removeTimeRange(CMTimeRange(start: place, end: whole.duration)) }
            try whole.insertTimeRange(CMTimeRange(start: next.time(at: start), end: next.time(at: next.range.upperBound)), of: next.composition, at: place)
            end = next.range.upperBound
        }
        return ClipMaterial(composition: whole, origin: first.origin, range: first.range.lowerBound...end, frameSize: first.frameSize, frameRate: first.frameRate)
    }
}

/// How the clock of a file made of a stream's pieces maps onto the title.
struct PieceTimes: Sendable {
    let opening: PieceOpening
    let first: PieceStart
    /// What the stream's clock reads at the title's first moment.
    let lead: Double
    /// Where a stream that knows nothing of the title begins on it.
    let shift: Double

    /// When the file's first frame is shown on the title.
    var picture: Double { first.picture - lead + shift + (opening.linesUpItself ? first.reordering : 0) }

    func onTitle(_ streamSeconds: Double) -> Double { streamSeconds - lead + shift }

    /// Opens `file` with each track where it belongs. AVFoundation starts every track of such a file at zero, whenever it really
    /// begins, and skips the first samples of sound as an encoder's run-in, which these never are; both are put right here.
    func open(_ file: URL, withSound: Bool = true) async throws -> ClipMaterial {
        let asset = AVURLAsset(url: file, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        guard let picture = try await asset.loadTracks(withMediaType: .video).first else { throw ClipMaterialError.noPicture }
        let (pictureRange, size, rate, turn) = try await picture.load(.timeRange, .naturalSize, .nominalFrameRate, .preferredTransform)
        let origin = withSound ? min(self.picture, first.sound.map(onTitle) ?? self.picture) : self.picture
        let composition = AVMutableComposition()
        let shown = CMTimeRange(start: firstFrame(of: picture, in: pictureRange), end: pictureRange.end)
        guard shown.duration > .zero, let pictureTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: 1) else { throw ClipMaterialError.noPicture }
        try pictureTrack.insertTimeRange(shown, of: picture, at: CMTime(seconds: self.picture - origin, preferredTimescale: 90_000))
        pictureTrack.preferredTransform = turn
        if withSound, let sound = try await asset.loadTracks(withMediaType: .audio).first,
           let soundTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: 2) {
            let (soundRange, segments) = try await sound.load(.timeRange, .segments)
            let skipped = opening.linesUpItself ? 0 : max(segments.first { !$0.isEmpty }?.timeMapping.source.start.seconds ?? 0, 0)
            let start = onTitle(first.sound ?? first.picture) + skipped - origin
            try soundTrack.insertTimeRange(soundRange, of: sound, at: CMTime(seconds: max(start, 0), preferredTimescale: 90_000))
        }
        let end = self.picture + shown.duration.seconds
        return ClipMaterial(composition: composition, origin: origin, range: self.picture...end, frameSize: size, frameRate: rate > 0 ? Double(rate) : 24)
    }
}

private extension PieceTimes {
    /// When the track shows its first frame, which comes after an empty stretch as long as its frames are reordered. The time is
    /// read from the frame itself: a start a thousandth of a second past it would leave that first frame out and show black.
    func firstFrame(of track: AVAssetTrack, in range: CMTimeRange) -> CMTime {
        if let time = track.makeSampleCursor(presentationTimeStamp: range.start)?.presentationTimeStamp, time.isNumeric {
            return max(time, range.start)
        }
        return range.start + CMTime(seconds: first.reordering, preferredTimescale: 90_000)
    }
}

extension Sequence where Element: AVAssetTrackSegment {
    /// When the first frame is shown. A track may begin with a stretch of nothing, which is drawn as black.
    var firstPicture: CMTime? { first { !$0.isEmpty }?.timeMapping.target.start }
}

enum ClipMaterialError: Error {
    case noPicture
}
