import Foundation

/// One media playlist of a live broadcast's captions: the segments it lists, in the order the site serves them.
package struct WebLiveCaptionPlaylist: Sendable, Equatable {
    /// One caption segment and where it sits in the broadcast's running count.
    package struct Segment: Sendable, Equatable {
        package let sequence: Int
        package let address: String
        package let duration: Double
    }

    package let segments: [Segment]

    /// Reads an HLS media playlist. Every line that is not a tag or a blank line is one segment's whole address, since
    /// a caption address carries commas the rest of a playlist line might split. The playlist's own clock is left out:
    /// a segment's captions supply the timestamps that matter.
    package init?(_ text: String) {
        let lines = WebLiveCaptionText.lines(text)
        guard lines.contains("#EXTM3U") else { return nil }
        var mediaSequence = 0
        var target = 5.0
        var pending: Double?
        var read: [Segment] = []
        for line in lines {
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                if let value = WebLiveCaptionText.value(of: line, after: "#EXT-X-MEDIA-SEQUENCE:") {
                    mediaSequence = Int(value) ?? 0
                } else if let value = WebLiveCaptionText.value(of: line, after: "#EXT-X-TARGETDURATION:") {
                    if let duration = Double(value), duration > 0 { target = duration }
                } else if let value = WebLiveCaptionText.value(of: line, after: "#EXTINF:") {
                    if let duration = Double(value.split(separator: ",").first ?? ""), duration > 0 {
                        pending = duration
                    }
                }
                continue
            }
            read.append(Segment(sequence: mediaSequence + read.count, address: line, duration: pending ?? target))
            pending = nil
        }
        guard !read.isEmpty else { return nil }
        segments = read
    }
}

/// One segment of a live broadcast's captions: WebVTT cues timed against the timestamp map at its top, which places
/// them on the broadcast's absolute presentation clock rather than on a wall clock.
package struct WebLiveCaptionSegment: Sendable, Equatable {
    package struct Cue: Sendable, Equatable {
        package let start: Double
        package let end: Double
        package let text: String
    }

    package let cues: [Cue]

    /// Reads the segment's cues, each moved to absolute presentation time by its `X-TIMESTAMP-MAP`. A segment without
    /// the map cannot be placed and is nil; one with only whitespace is a segment that has not been written yet.
    package init?(_ text: String) {
        let lines = WebLiveCaptionText.lines(text)
        guard lines.contains(where: { !$0.isEmpty }) else {
            cues = []
            return
        }
        guard let origin = WebLiveCaptionText.origin(in: lines) else { return nil }
        var read: [Cue] = []
        var index = 0
        while index < lines.count {
            guard let times = WebLiveCaptionText.times(lines[index]) else {
                index += 1
                continue
            }
            index += 1
            var spoken: [String] = []
            while index < lines.count {
                let line = lines[index]
                if line.isEmpty { break }
                spoken.append(line)
                index += 1
            }
            let words = spoken.filter { !$0.isEmpty }.joined(separator: "\n")
            guard !words.isEmpty else { continue }
            read.append(Cue(start: origin + times.start, end: origin + times.end, text: words))
        }
        cues = read
    }
}

/// The live captions of one broadcast: the playlist's segments are fetched, each segment's cues are kept by sequence,
/// and a WebVTT document is written around the playhead for the player to show.
package struct WebLiveCaptionFeed: Sendable {
    private var highest: Int?
    private var cues: [Int: [WebLiveCaptionSegment.Cue]] = [:]

    package init() {}

    /// The segments to fetch now. The first read takes the live edge's last three; afterwards every segment from the
    /// highest one recorded is read again, newest last, since the edge segment may still be written. The oldest are
    /// dropped so a fetch stays within the last twelve segments.
    package mutating func playlist(_ text: String) -> [WebLiveCaptionPlaylist.Segment] {
        guard let playlist = WebLiveCaptionPlaylist(text), let newest = playlist.segments.last else { return [] }
        let wanted = highest.map { highest in
            playlist.segments.filter { $0.sequence >= highest }
        } ?? Array(playlist.segments.suffix(3))
        var unique: [WebLiveCaptionPlaylist.Segment] = []
        var seen: Set<Int> = []
        for segment in wanted where seen.insert(segment.sequence).inserted {
            unique.append(segment)
        }
        if seen.insert(newest.sequence).inserted {
            unique.append(newest)
        }
        return Array(unique.suffix(12))
    }

    /// Keeps a fetched segment's cues in place of whatever this sequence held before, so reading the still-writing
    /// edge again replaces it instead of repeating it. Text that cannot be read clears the sequence, and the sequence
    /// counts as recorded either way.
    package mutating func segment(_ text: String, sequence: Int) {
        cues[sequence] = WebLiveCaptionSegment(text)?.cues ?? []
        highest = highest.map { max($0, sequence) } ?? sequence
    }

    /// A WebVTT document of the cues around `around`, moved onto the player's timeline by `base`. Segments that have
    /// outlived the window by a minute are dropped from the feed.
    package mutating func document(base: Double, around: Double, window: Double = 180) -> String? {
        let lower = around - window
        let upper = around + window
        cues = cues.filter { _, segment in
            guard let latest = segment.map(\.end).max() else { return false }
            return latest >= lower - 60
        }
        var rows: [(start: Double, end: Double, text: String)] = []
        for segment in cues.values {
            for cue in segment {
                guard cue.end >= lower, cue.start <= upper else { continue }
                let shifted = cue.start - base
                let start = shifted < 0 ? 0.001 : shifted
                let end = cue.end - base
                guard cue.end > cue.start, end > 0, end > start else { continue }
                rows.append((start, end, cue.text))
            }
        }
        guard !rows.isEmpty else { return nil }
        rows.sort { left, right in
            if left.start != right.start { return left.start < right.start }
            if left.end != right.end { return left.end < right.end }
            return left.text < right.text
        }
        var written: [String] = []
        var seen: Set<String> = []
        for row in rows {
            let cue = "\(WebLiveCaptionText.stamp(row.start)) --> \(WebLiveCaptionText.stamp(row.end))\n\(row.text)"
            guard seen.insert(cue).inserted else { continue }
            written.append(cue)
        }
        guard !written.isEmpty else { return nil }
        return (["WEBVTT"] + written).joined(separator: "\n\n") + "\n"
    }
}

/// The text both a caption playlist and a caption segment are read from.
private enum WebLiveCaptionText {
    /// A text's lines, without a byte order mark and with every kind of line ending made one.
    static func lines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// What follows a playlist tag's name, when the line starts with it.
    static func value(of line: String, after prefix: String) -> String? {
        guard line.hasPrefix(prefix) else { return nil }
        return line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
    }

    /// Where a segment's local cue times sit on the presentation clock: its MPEGTS ticks, which run at 90 kHz,
    /// less the local time the map pairs them with.
    static func origin(in lines: [String]) -> Double? {
        for line in lines where line.hasPrefix("X-TIMESTAMP-MAP") {
            guard let equals = line.firstIndex(of: "=") else { return nil }
            var local: Double?
            var mpegts: Double?
            for raw in line[line.index(after: equals)...].split(separator: ",") {
                let field = raw.trimmingCharacters(in: .whitespaces)
                if let value = value(of: field, after: "LOCAL:") {
                    local = time(value)
                } else if let value = value(of: field, after: "MPEGTS:") {
                    mpegts = Double(value)
                }
            }
            guard let local, let mpegts else { return nil }
            return mpegts / 90_000 - local
        }
        return nil
    }

    /// The cue's two times when the line is a cue's timing line.
    static func times(_ line: String) -> (start: Double, end: Double)? {
        let parts = line.components(separatedBy: "-->")
        guard parts.count == 2, let start = time(parts[0]), let end = time(parts[1]) else { return nil }
        return (start, max(end, start))
    }

    /// Seconds in a WebVTT timestamp, either `HH:MM:SS.mmm` or `MM:SS.mmm`; timing settings after it are left out.
    static func time(_ text: String) -> Double? {
        guard let token = text.split(whereSeparator: \.isWhitespace).first else { return nil }
        let fields = token.replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard (2...3).contains(fields.count) else { return nil }
        var seconds = 0.0
        for field in fields {
            guard let value = Double(field), value >= 0, value.isFinite else { return nil }
            seconds = seconds * 60 + value
        }
        return seconds
    }

    /// A WebVTT timestamp, with hours past a hundred written whole.
    static func stamp(_ seconds: Double) -> String {
        let rounded = (seconds * 1000).rounded()
        let total = rounded > 0 ? Int(exactly: rounded) ?? 0 : 0
        let milliseconds = total % 1000
        let whole = total / 1000
        return String(format: "%02d:%02d:%02d.%03d", whole / 3600, (whole % 3600) / 60, whole % 60, milliseconds)
    }
}
