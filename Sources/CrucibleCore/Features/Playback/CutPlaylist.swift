import Foundation

/// What is wrong with the list of pieces a server gives for a stream it repackages or converts.
package enum PieceFault: String, CaseIterable, Sendable {
    /// Jellyfin lists even pieces where it can only cut at key pictures (`CutPlaylist`).
    case even
    /// Jellyfin lists the pieces it cuts from the film's first picture on. After a jump it counts their length from there, so they are no
    /// longer those it listed.
    case drifting
}

/// The pieces a Jellyfin server cuts a film into when it only repackages it. It can cut where a key picture is and nowhere else, which it
/// knows of a Matroska file; for an MP4 it lists even pieces all the same, so after a jump the player is elsewhere than it believes, and the
/// film ends early or begins again near its end. Of a Matroska file it lists the pieces that come of watching it through, which are others
/// once somebody jumped. Asked for each piece by where its key picture is, it cuts them just there.
package enum CutPlaylist {
    /// What the server makes a piece at least as long as, when nobody tells it otherwise.
    private static let usual = 6.0
    private static let mostPieces = 4000
    /// How far apart two readings of the same key picture's time may be, in a file that keeps its times in milliseconds.
    private static let slack = 0.0015
    private static let unread: Set<String> = ["mp4", "m4v", "mov"]
    private static let read: Set<String> = ["mkv", "matroska"]

    /// How the server would list `media` wrongly, when it may pass the picture on as it is.
    static func fault(of media: PlexMedia) -> PieceFault? {
        guard let container = media.containerName, JellyfinFiles.passesOn(media) else { return nil }
        return unread.contains(container) ? .even : read.contains(container) ? .drifting : nil
    }

    /// Where the pieces begin, and the length to ask for so that the server finds the same places from wherever it starts over. It cuts at the
    /// first key picture after each multiple of that length, counted from where it began: below the shortest distance of two key pictures, that
    /// is each of them.
    static func cuts(at keys: [Double], until end: Double) -> (starts: [Double], length: Int) {
        let keys = keys.filter { $0 < end }
        guard let first = keys.first else { return ([0], Int(usual)) }
        let shortest = zip(keys, keys.dropFirst()).map { $1 - $0 }.min() ?? usual
        if shortest >= 1, keys.count <= mostPieces { return ([0] + keys.dropFirst(), max(1, Int(min(shortest - slack, usual)))) }
        var starts = [0.0]
        for key in keys.dropFirst() where key - first >= usual * Double(starts.count) { starts.append(key) }
        return (starts, Int(usual))
    }

    /// `playlist`, the server's own list of even pieces, as a list of those it can cut. One it cannot make sense of stays as it is.
    package static func exact(_ playlist: String, keys: [Double]) -> String {
        let lines = playlist.split(whereSeparator: \.isNewline).map(String.init)
        let end = lines.reduce(0) { $0 + (length(of: $1) ?? 0) }
        guard end > 0, let first = lines.firstIndex(where: { length(of: $0) != nil }), lines.indices.contains(first + 1), let piece = Piece(lines[first + 1]) else { return playlist }
        let (starts, length) = cuts(at: keys, until: end)
        let lengths = zip(starts, starts.dropFirst() + [end]).map { $1 - $0 }
        let head = lines[..<first].map { line in
            line.hasPrefix(target) ? target + String(Int((lengths.max() ?? usual).rounded(.up))) : line.hasPrefix(header) ? cut(line, length) : line
        }
        let pieces = starts.indices.flatMap { number in
            [extinf + String(format: "%.6f, nodesc", lengths[number]), piece.address(number, at: starts[number], for: lengths[number], cut: length)]
        }
        return (head + pieces + ["#EXT-X-ENDLIST", ""]).joined(separator: "\n")
    }

    /// The header's line, so that asking for it makes pieces of `length` too: the server makes the film's first ones along with it, as many as
    /// it can before the next question, and hands those out later for any of the same number.
    private static func cut(_ line: String, _ length: Int) -> String {
        guard let end = line.lastIndex(of: "\""), let address = line[..<end].split(separator: "\"").last, address.contains("?") else { return line }
        return line[..<end] + "&segmentLength=\(length)" + line[end...]
    }

    /// The server's list at `playlist`, asked for in pieces of a second: one for each key picture it knows of.
    package static func finest(_ playlist: URL) -> URL? {
        guard var parts = URLComponents(url: playlist, resolvingAgainstBaseURL: true) else { return nil }
        parts.queryItems = (parts.queryItems ?? []).filter { $0.name != "segmentLength" } + [URLQueryItem(name: "segmentLength", value: "1")]
        return parts.url
    }

    /// Where the pieces of `playlist` begin; nil for one of a second each, which the server makes of a file whose key pictures it does not
    /// know. A film with one in every second needs none of this either.
    package static func starts(of playlist: String) -> [Double]? {
        let lengths = playlist.split(whereSeparator: \.isNewline).compactMap { length(of: String($0)) }
        guard lengths.dropLast().contains(where: { abs($0 - 1) > 0.0005 }) else { return nil }
        return lengths.dropLast().reduce(into: [0]) { $0.append($0[$0.count - 1] + $1) }
    }

    /// `playlist` without its last piece, unless that is all there is. Emby never sends the last of its MP4 pieces: it waits for the word that
    /// the piece is complete, which comes of every piece but that one.
    package static func withoutLast(_ playlist: String) -> String {
        var lines = playlist.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let pieces = lines.indices.filter { length(of: lines[$0]) != nil }
        guard pieces.count > 1, let last = pieces.last, let address = lines[last...].firstIndex(where: { !$0.isEmpty && !$0.hasPrefix("#") }) else { return playlist }
        lines.removeSubrange(last...address)
        return lines.joined(separator: "\n")
    }

    /// The film's own file, for the server's list of its pieces at `playlist`.
    package static func file(behind playlist: URL) -> URL? {
        guard var parts = URLComponents(url: playlist, resolvingAgainstBaseURL: true), parts.path.hasSuffix("/main.m3u8") else { return nil }
        parts.path = String(parts.path.dropLast("main.m3u8".count)) + "stream.mp4"
        parts.queryItems = [URLQueryItem(name: "static", value: "true")] + (parts.queryItems ?? []).filter { Self.named.contains($0.name.lowercased()) }
        return parts.url
    }

    private static let named: Set<String> = ["mediasourceid", "deviceid", "apikey", "api_key"]
    private static let extinf = "#EXTINF:"
    private static let target = "#EXT-X-TARGETDURATION:"
    private static let header = "#EXT-X-MAP:"

    private static func length(of line: String) -> Double? {
        line.hasPrefix(extinf) ? Double(line.dropFirst(extinf.count).prefix { $0 != "," }) : nil
    }

    /// The address of a piece, `…/main/<number>.mp4?…&runtimeTicks=<start>&actualSegmentLengthTicks=<length>`.
    private struct Piece {
        private static let own: Set<Substring> = ["segmentLength", "runtimeTicks", "actualSegmentLengthTicks"]

        private let folder, ending, fields: String

        init?(_ address: String) {
            let parts = address.split(separator: "?", maxSplits: 1)
            guard parts.count == 2, let name = parts[0].lastIndex(of: "/"), let dot = parts[0][name...].lastIndex(of: "."), parts[1].contains("runtimeTicks=") else { return nil }
            folder = String(parts[0][...name])
            ending = String(parts[0][dot...])
            fields = parts[1].split(separator: "&").filter { !Self.own.contains($0.prefix { $0 != "=" }) }.joined(separator: "&")
        }

        func address(_ number: Int, at start: Double, for length: Double, cut: Int) -> String {
            "\(folder)\(number)\(ending)?\(fields)&segmentLength=\(cut)&runtimeTicks=\(ticks(start))&actualSegmentLengthTicks=\(ticks(length))"
        }

        private func ticks(_ seconds: Double) -> Int64 { Int64((seconds * 10_000_000).rounded()) }
    }
}
