import AVFoundation
import CrucibleCore
import Foundation

/// Stream Info's live half on Apple's player, the lines `PlayerScreen` reads from mpv on Linux: the picture it shows, the
/// bitrate arriving, how fast it downloads, how far ahead it has the title and the frames it dropped.
@MainActor
package enum LiveStreamInfo {
    package static func lines(of item: AVPlayerItem?) -> [StreamInfoLine] {
        guard let item else { return [] }
        let events = item.accessLog()?.events ?? []
        var lines: [StreamInfoLine] = []
        if let picture = picture(of: item) { lines.append(StreamInfoLine(label: String(localized: "Picture"), value: picture)) }
        if let bits = arrivingBitrate(events) ?? fileBitrate(item) {
            lines.append(StreamInfoLine(label: String(localized: "Bitrate", comment: "Stream Info label"), value: String(localized: "\(megabits(bits)) Mbps")))
        }
        if let speed = events.last?.observedBitrate, speed > 0, speed.isFinite {
            lines.append(StreamInfoLine(label: String(localized: "Download Speed", comment: "Stream Info label"), value: String(localized: "\(megabits(speed)) Mbps")))
        }
        if let ahead = secondsAhead(of: item) {
            lines.append(StreamInfoLine(
                label: String(localized: "Buffered", comment: "Stream Info label: how far ahead the player has the title"),
                value: String(format: "%.0f s", locale: Formatters.interfaceLocale, ahead)
            ))
        }
        if !events.isEmpty {
            let dropped = events.reduce(0) { $0 + max(0, $1.numberOfDroppedVideoFrames) }
            lines.append(StreamInfoLine(label: String(localized: "Dropped Frames", comment: "Stream Info label"), value: dropped.formatted(.number.locale(Formatters.interfaceLocale))))
        }
        return lines
    }

    /// How many seconds past the playhead are loaded without a gap, nil before anything is.
    package static func secondsAhead(of item: AVPlayerItem) -> Double? {
        let now = item.currentTime()
        guard now.isNumeric, let range = item.loadedTimeRanges.map(\.timeRangeValue).first(where: { $0.containsTime(now) }) else { return nil }
        let ahead = (range.end - now).seconds
        return ahead.isFinite && ahead >= 0 ? ahead : nil
    }

    private static func picture(of item: AVPlayerItem) -> String? {
        let size = item.presentationSize
        guard size.width > 0, size.height > 0 else { return nil }
        let rate = item.tracks.first { $0.assetTrack?.mediaType == .video }.map { Double($0.currentVideoFrameRate) }
        return ["\(Int(size.width)) × \(Int(size.height))", rate.map { $0.rounded() }.flatMap(StreamInfo.frameRate)].compactMap { $0 }.joined(separator: " · ")
    }

    /// The bits a second of title that the last stretch of the stream brought.
    private static func arrivingBitrate(_ events: [AVPlayerItemAccessLogEvent]) -> Double? {
        guard let last = events.last, last.segmentsDownloadedDuration > 1, last.numberOfBytesTransferred > 0 else { return nil }
        return Double(last.numberOfBytesTransferred) * 8 / last.segmentsDownloadedDuration
    }

    private static func fileBitrate(_ item: AVPlayerItem) -> Double? {
        let bits = item.tracks.compactMap(\.assetTrack).reduce(0) { $0 + Double($1.estimatedDataRate) }
        return bits > 0 ? bits : nil
    }

    /// "18.4" for 18,400,000 bits a second.
    private static func megabits(_ bits: Double) -> String {
        String(format: "%.1f", locale: Formatters.interfaceLocale, bits / 1_000_000)
    }
}
