import Foundation

/// The playlists and the subtitle text of a stream a Jellyfin or Emby server converts, put right for Apple's player. Both servers stamp
/// the text as if the picture began ten seconds in, which holds for a transport stream and not for the fragmented MP4 asked of them, so
/// every line would show ten seconds late; and Jellyfin lists each subtitle of the title, where a Plex server sends only the chosen one.
/// The picture and the sound are still read from the server itself.
package enum SubtitledPlaylist {
    package enum Answer: Equatable, Sendable {
        case playlist(String)
        case text(String)
    }

    private static let ours = "crucible-"
    private static let stamp = "X-TIMESTAMP-MAP=MPEGTS:"

    /// The address that leads what lies at `url` through here on its way to the player; nil for one the player has to open itself.
    package static func address(of url: URL) -> URL? {
        url.scheme == "http" || url.scheme == "https" ? URL(string: ours + url.absoluteString) : nil
    }

    /// Where on the server the thing at `address` lies.
    package static func server(of address: URL) -> URL? {
        address.scheme?.hasPrefix(ours) == true ? URL(string: String(address.absoluteString.dropFirst(ours.count))) : nil
    }

    /// What the player gets for what the server had at `url`.
    package static func answer(_ data: Data, from url: URL) -> Answer {
        let text = String(decoding: data, as: UTF8.self)
        guard text.hasPrefix("#EXTM3U") else { return .text(fromTheStart(text)) }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let isMaster = lines.contains { $0.hasPrefix("#EXT-X-STREAM-INF") }
        return .playlist((isMaster ? master(lines, url) : lines.map { piece($0, url) }).joined(separator: "\n"))
    }

    /// The subtitle chosen is the one the server marks as the default, or the only one it lists.
    private static func master(_ lines: [String], _ url: URL) -> [String] {
        let subtitles = lines.filter(isSubtitle)
        let chosen = subtitles.first { $0.contains("DEFAULT=YES") } ?? subtitles.first
        return lines.filter { !isSubtitle($0) || $0 == chosen }.map { line in
            if line == chosen { return readdressed(line) { absolute($0, url).flatMap(address) } }
            return line.hasPrefix("#") ? readdressed(line) { absolute($0, url) } : piece(line, url, throughHere: false)
        }
    }

    private static func isSubtitle(_ line: String) -> Bool { line.hasPrefix("#EXT-X-MEDIA:") && line.contains("TYPE=SUBTITLES") }

    private static func piece(_ line: String, _ url: URL, throughHere: Bool = true) -> String {
        guard !line.isEmpty, !line.hasPrefix("#"), let place = absolute(line, url) else { return line }
        return (throughHere ? address(of: place) ?? place : place).absoluteString
    }

    private static func readdressed(_ line: String, _ place: (String) -> URL?) -> String {
        guard let start = line.range(of: "URI=\"")?.upperBound, let end = line[start...].firstIndex(of: "\""),
              let url = place(String(line[start..<end])) else { return line }
        return line[..<start] + url.absoluteString + line[end...]
    }

    private static func absolute(_ path: String, _ url: URL) -> URL? { URL(string: path, relativeTo: url)?.absoluteURL }

    private static func fromTheStart(_ text: String) -> String {
        guard let start = text.range(of: stamp)?.upperBound else { return text }
        let end = text[start...].firstIndex { !$0.isNumber } ?? text.endIndex
        return text.replacingCharacters(in: start..<end, with: "0")
    }
}
