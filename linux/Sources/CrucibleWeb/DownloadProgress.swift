import Foundation

/// How a web video's download is getting on: its phase, how much of it is here, and how fast the rest is coming.
package struct DownloadProgress: Sendable, Equatable {
    package enum Phase: Sendable, Equatable {
        /// yt-dlp is fetching the picture and the sound.
        case downloading
        /// yt-dlp has both and is muxing, embedding its chapters, its metadata and its subtitles.
        case finishing
        /// ffmpeg is re-encoding the file into the format everything reads.
        case converting
    }

    package var phase: Phase
    /// The share done, 0 to 1, or nil while the work gives no measure.
    package var fraction: Double?
    /// How fast the bytes are arriving, as yt-dlp names it ("12.34MiB/s").
    package var speed: String?
    /// How long the rest will take, as yt-dlp names it ("00:42").
    package var eta: String?

    package init(phase: Phase, fraction: Double? = nil, speed: String? = nil, eta: String? = nil) {
        self.phase = phase
        self.fraction = fraction
        self.speed = speed
        self.eta = eta
    }
}

extension DownloadProgress {
    /// The line yt-dlp prints for a download's progress, read back: `@crucible 42.3%|12.34MiB/s|00:42`. Nil for any
    /// other line, so a command's ordinary output can pass through the same reader.
    package init?(ytDlpLine line: String) {
        guard let rest = Self.payload(of: line, prefix: "@crucible") else { return nil }
        let fields = rest.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = fields.first else { return nil }
        let percent = first.trimmingCharacters(in: CharacterSet(charactersIn: "% "))
        guard let value = Double(percent) else { return nil }
        var progress = DownloadProgress(phase: value >= 99.9 ? .finishing : .downloading, fraction: min(max(value / 100, 0), 1))
        if fields.count > 1, let speed = Self.known(fields[1]) { progress.speed = speed }
        if fields.count > 2, let eta = Self.known(fields[2]) { progress.eta = eta }
        self = progress
    }

    /// The line ffmpeg's progress stream prints after `-progress pipe:1` and how far into the file it is. ffmpeg writes
    /// the same position twice, as `out_time_us` and as `out_time_ms`, and both carry microseconds: `out_time_ms` was
    /// misnamed long ago and kept for the readers that already parse it.
    package init?(ffmpegLine line: String, duration: Double?) {
        let fields = line.split(separator: "=", maxSplits: 1).map(String.init)
        guard fields.count == 2 else { return nil }
        switch fields[0] {
        case "out_time_us", "out_time_ms":
            guard let microseconds = Double(fields[1]), microseconds > 0 else { return nil }
            let seconds = microseconds / 1_000_000
            let fraction = duration.flatMap { $0 > 0 ? min(max(seconds / $0, 0), 1) : nil }
            self = DownloadProgress(phase: .converting, fraction: fraction)
        case "progress" where fields[1] == "end":
            self = DownloadProgress(phase: .converting, fraction: 1)
        default:
            return nil
        }
    }

    /// A field yt-dlp filled in, or nil for the "Unknown" and "N/A" it says before it knows.
    private static func known(_ field: String) -> String? {
        guard !field.isEmpty, !field.contains("Unknown"), field != "N/A", field != "NA" else { return nil }
        return field
    }

    /// What a line says after `prefix` and its separating space, with the terminal's colour codes taken out.
    private static func payload(of line: String, prefix: String) -> String? {
        var text = line.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix(prefix) else { return nil }
        text = String(text.dropFirst(prefix.count))
        text = text.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespaces)
    }
}
