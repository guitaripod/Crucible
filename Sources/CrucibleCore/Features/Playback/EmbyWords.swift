import Foundation

/// The text of a subtitle from an Emby server, asked for by its time instead of out of the stream (`SubtitledPlaylist`).
enum EmbyWords {
    private static let length = 30.0
    private static let extinf = "#EXTINF:"
    /// What tells Emby to read the text along with the picture. Its own lists carry it on, which tells them from Jellyfin's.
    private static let along: Set<String> = ["manifestSubtitles", "subtitleMethod", "subtitleStreamIndex", "subtitleStreamIndexes"]

    /// The address of the picture's list without the text, so that the server makes the picture alone.
    static func picture(_ address: String) -> String {
        let parts = address.split(separator: "?", maxSplits: 1)
        guard parts.count == 2, parts[1].contains("manifestSubtitles=") else { return address }
        return parts[0] + "?" + parts[1].split(separator: "&").filter { !along.contains(String($0.prefix { $0 != "=" })) }.joined(separator: "&")
    }

    /// The server's list of a subtitle's pieces at `url` as one of spans, each asked for by its time; nil for any other list.
    static func spans(of lines: [String], at url: URL) -> [String]? {
        guard url.path.hasSuffix("/subtitles.m3u8"), let parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return nil }
        let fields = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { $1 }
        guard fields["manifestSubtitles"] != nil, let track = fields["subtitleStreamIndex"], let version = fields["mediaSourceId"], let token = fields["api_key"] else { return nil }
        let end = lines.reduce(0) { $0 + ($1.hasPrefix(extinf) ? Double($1.dropFirst(extinf.count).prefix { $0 != "," }) ?? 0 : 0) }
        let pieces = stride(from: 0, to: end, by: length).flatMap { start in
            let stop = min(start + length, end)
            let place = "\(version)/Subtitles/\(track)/\(ticks(start))/Stream.vtt?CopyTimestamps=true&EndPositionTicks=\(ticks(stop))&api_key=\(token)"
            let address = URL(string: place, relativeTo: url).flatMap { SubtitledPlaylist.address(of: $0.absoluteURL) }
            return [extinf + String(format: "%.3f,", stop - start), address?.absoluteString ?? ""]
        }
        return ["#EXTM3U", "#EXT-X-VERSION:3", "#EXT-X-TARGETDURATION:\(Int(length))", "#EXT-X-MEDIA-SEQUENCE:0", "#EXT-X-PLAYLIST-TYPE:VOD"] + pieces + ["#EXT-X-ENDLIST", ""]
    }

    /// `text`, a span of the subtitle at `url`, with the stamp of Emby's transport stream, whose clock reads ten seconds when the film
    /// begins. Other text without one stays as it is.
    static func stamped(_ text: String, from url: URL) -> String {
        guard url.query?.contains("EndPositionTicks=") == true, let head = text.range(of: "WEBVTT") else { return text }
        return text[..<head.upperBound] + "\nX-TIMESTAMP-MAP=MPEGTS:900000,LOCAL:00:00:00.000" + text[head.upperBound...]
    }

    private static func ticks(_ seconds: Double) -> Int64 { Int64((seconds * 10_000_000).rounded()) }
}
