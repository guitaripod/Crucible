import Foundation

/// A video's captions as a list of cues, read from the WebVTT or SRT file its site serves: what the transcript panel
/// shows and where the playhead is in it. The site's own formats repeat rolling lines in WebVTT, so a line already read
/// is not read again.
package struct WebTranscript: Sendable, Equatable {
    package struct Cue: Sendable, Equatable, Identifiable {
        package let id: Int
        package let start: Double
        package let end: Double
        package let text: String

        package init(id: Int, start: Double, end: Double, text: String) {
            self.id = id
            self.start = start
            self.end = end
            self.text = text
        }
    }

    package let cues: [Cue]

    package var isEmpty: Bool { cues.isEmpty }

    package init(cues: [Cue]) {
        self.cues = cues
    }

    /// Reads a WebVTT or SRT file. What is not a cue (a header, a note, a style block) is left out.
    package init(text: String) {
        var read: [Cue] = []
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").split(separator: "\n", omittingEmptySubsequences: false)
        var index = 0
        while index < lines.count {
            let line = String(lines[index]).trimmingCharacters(in: .whitespaces)
            guard line.contains("-->") else {
                index += 1
                continue
            }
            guard let times = Self.times(line) else {
                index += 1
                continue
            }
            index += 1
            var spoken: [String] = []
            while index < lines.count {
                let next = String(lines[index]).trimmingCharacters(in: .whitespaces)
                if next.isEmpty || next.contains("-->") { break }
                spoken.append(Self.cleaned(next))
                index += 1
            }
            let words = spoken.filter { !$0.isEmpty }.joined(separator: " ")
            guard !words.isEmpty, read.last?.text != words else { continue }
            read.append(Cue(id: read.count, start: times.start, end: times.end, text: words))
        }
        cues = read
    }

    /// The cue the playhead is in, if it is in one: captions leave gaps between lines.
    package func index(at time: Double) -> Int? {
        guard !cues.isEmpty else { return nil }
        var low = 0
        var high = cues.count - 1
        var found: Int?
        while low <= high {
            let middle = (low + high) / 2
            if cues[middle].start <= time {
                found = middle
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        guard let found, cues[found].end > time else { return nil }
        return found
    }

    package func cue(at time: Double) -> Cue? {
        index(at: time).map { cues[$0] }
    }

    /// The first cue at or after `time`, for a panel that follows the playhead through the gaps.
    package func index(atOrAfter time: Double) -> Int? {
        cues.firstIndex { $0.end > time }
    }

    private static func times(_ line: String) -> (start: Double, end: Double)? {
        let parts = line.components(separatedBy: "-->")
        guard parts.count == 2, let start = time(parts[0]), let end = time(parts[1]) else { return nil }
        return (start, max(end, start))
    }

    private static func time(_ text: String) -> Double? {
        let token = text.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""
        let fields = token.replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard (2...3).contains(fields.count) else { return nil }
        var seconds: Double = 0
        for field in fields {
            guard let value = Double(field), value >= 0 else { return nil }
            seconds = seconds * 60 + value
        }
        return seconds
    }

    /// One line of a cue without its markup: the tags a site adds for karaoke, position and styling, and the character
    /// references a caption file escapes.
    private static func cleaned(_ line: String) -> String {
        var text = line
        for opener in [Character("<"), Character("{")] where text.contains(opener) {
            let closer: Character = opener == "<" ? ">" : "}"
            var kept = ""
            var inside = false
            for character in text {
                if character == opener {
                    inside = true
                } else if character == closer {
                    inside = false
                } else if !inside {
                    kept.append(character)
                }
            }
            text = kept
        }
        text = WebFeed.unescaped(text)
        return text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
