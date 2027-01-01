import Foundation

/// What is wrong with the list of pieces a server gives for a stream it repackages or converts.
package enum PieceFault: String, CaseIterable, Sendable {
    /// Jellyfin lists even pieces where it can only cut at key pictures (`CutPlaylist`).
    case even
    /// Emby never sends the last piece: it waits for the word that the piece is complete, which comes of every piece but that one. The player
    /// would stand still a few seconds before the end, so it is not told of it.
    case last
}

/// The pieces a Jellyfin server cuts a film into when it only repackages it. It can cut where a key picture is and nowhere else, which it
/// knows of a Matroska file; for an MP4 it lists even pieces all the same, so after a jump the player is elsewhere than it believes, and the
/// film ends early or begins again near its end. Asked for each piece by where its key picture is, it cuts them just there.
package enum CutPlaylist {
    /// What the server makes a piece at least as long as, when nobody tells it otherwise.
    private static let usual = 6.0
    private static let mostPieces = 4000
    private static let containers: Set<String> = ["mp4", "m4v", "mov"]
    private static let copied: Set<String> = ["h264", "hevc"]

    /// Whether the server would list `media` wrongly, when it may pass the picture on as it is.
    static func misses(_ media: PlexMedia) -> Bool {
        media.containerName.map(containers.contains) == true && media.videoCodec.map { copied.contains($0.lowercased()) } == true
    }

    /// Where the pieces begin, and the length to ask for so that the server finds the same places from wherever it starts over. It cuts at the
    /// first key picture after each multiple of that length, counted from where it began: below the shortest distance of two key pictures, that
    /// is each of them.
    static func cuts(at keys: [Double], until end: Double) -> (starts: [Double], length: Int) {
        let keys = keys.filter { $0 < end }
        guard let first = keys.first else { return ([0], Int(usual)) }
        let shortest = zip(keys, keys.dropFirst()).map { $1 - $0 }.min() ?? usual
        if shortest >= 1, keys.count <= mostPieces { return ([0] + keys.dropFirst(), Int(min(shortest, usual))) }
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
        let head = lines[..<first].map { $0.hasPrefix(target) ? target + String(Int((lengths.max() ?? usual).rounded(.up))) : $0 }
        let pieces = starts.indices.flatMap { number in
            [extinf + String(format: "%.6f, nodesc", lengths[number]), piece.address(number, at: starts[number], for: lengths[number], cut: length)]
        }
        return (head + pieces + ["#EXT-X-ENDLIST", ""]).joined(separator: "\n")
    }

    /// `playlist` without its last piece, unless that is all there is.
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
