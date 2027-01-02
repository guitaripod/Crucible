import Foundation

/// How the player's Info describes a stream when a picture of it is taken on a simulator. A simulator has no hardware decoder, so it can
/// open no file itself (`docs/ORIGINAL_FILES.md`) and shows the server's conversion of one. A debug run with `CRUCIBLE_POSE_ORIGINAL=1`
/// says of it what a device that opened the file says. Anywhere else this changes nothing.
package enum StreamPose {
    package static var isOn: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["CRUCIBLE_POSE_ORIGINAL"] == "1"
        #else
        false
        #endif
    }

    /// `stream` as Info should describe it.
    package static func shown(_ stream: ResolvedStream) -> ResolvedStream {
        isOn ? openedHere(stream) : stream
    }

    /// What the player does with the film this second, with the picture and the bitrate of `file` in place of the conversion's.
    package static func shown(_ lines: [StreamInfoLine], playing file: PlexMedia?) -> [StreamInfoLine] {
        guard isOn, let width = file?.width, let height = file?.height, let bitrate = file?.bitrate else { return lines }
        let picture = String(localized: "Picture")
        let rate = String(localized: "Bitrate", comment: "Stream Info label")
        let speed = String(localized: "Download Speed", comment: "Stream Info label")
        let megabits = (Double(bitrate) / 1000).formatted(.number.precision(.fractionLength(1)).locale(Formatters.interfaceLocale))
        return [
            StreamInfoLine(label: picture, value: "\(width) × \(height)"),
            StreamInfoLine(label: rate, value: String(localized: "\(megabits) Mbps")),
        ] + lines.filter { ![picture, rate, speed].contains($0.label) }
    }

    /// `stream` as it would be had the device opened the file, with its first sound and its first subtitle chosen.
    package static func openedHere(_ stream: ResolvedStream) -> ResolvedStream {
        ResolvedStream(
            url: stream.url, isDirectPlay: true, sessionId: stream.sessionId, subtitles: stream.subtitles, audioTracks: stream.audioTracks,
            markers: stream.markers, media: stream.media, chosenSubtitleId: stream.subtitles.first?.id,
            chosenAudioStreamId: stream.audioTracks.first?.id, subtitleDelivery: .drawn, isOriginal: true
        )
    }
}
