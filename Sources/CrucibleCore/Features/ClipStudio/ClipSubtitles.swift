import Foundation

/// A line of dialogue and when it is said, in seconds into the title.
package struct ClipCue: Equatable, Sendable {
    package let start: Double
    package let end: Double
    package let text: String

    package init(start: Double, end: Double, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }
}

/// Reads WebVTT as Plex hands subtitles over: a list of short files, a line that spans two of them in both.
package enum ClipSubtitles {
    /// The lines of one file, `shift` added to every time in it.
    package static func cues(in text: String, shift: Double = 0) -> [ClipCue] {
        text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n\n").compactMap { block in
            let lines = block.split(separator: "\n").map(String.init)
            guard let timing = lines.firstIndex(where: { $0.contains("-->") }) else { return nil }
            let ends = lines[timing].components(separatedBy: "-->")
            guard ends.count == 2, let start = seconds(ends[0]), let end = seconds(ends[1]), end > start else { return nil }
            let words = lines[(timing + 1)...].map(plain).filter { !$0.isEmpty }.joined(separator: "\n")
            return words.isEmpty ? nil : ClipCue(start: start + shift, end: end + shift, text: words)
        }
    }

    /// `cues` in order, each once.
    package static func joined(_ cues: [ClipCue]) -> [ClipCue] {
        var seen: [ClipCue] = []
        for cue in cues.sorted(by: { ($0.start, $0.end) < ($1.start, $1.end) }) where !seen.suffix(8).contains(cue) { seen.append(cue) }
        return seen
    }

    /// `1:02:03.456` or `02:03.456`, with whatever a cue says of its place on screen after it.
    private static func seconds(_ text: String) -> Double? {
        guard let clock = text.split(whereSeparator: \.isWhitespace).first else { return nil }
        let parts = clock.replacingOccurrences(of: ",", with: ".").split(separator: ":").map { Double($0) }
        guard (2...3).contains(parts.count), !parts.contains(nil) else { return nil }
        return parts.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
    }

    /// The words alone, without WebVTT's tags, a subtitle file's own braces or the characters HTML spells out.
    private static func plain(_ line: String) -> String {
        line.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "\\{\\\\[^}]*\\}", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespaces)
    }
}
