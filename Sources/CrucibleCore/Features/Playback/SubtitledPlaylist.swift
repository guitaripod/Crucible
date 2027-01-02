import Foundation

/// The playlists and the subtitle text of a stream a Jellyfin or Emby server converts, put right for Apple's player.
///
/// Jellyfin stamps the text as if the picture began ten seconds in, which holds for a transport stream and not for the fragmented MP4 asked
/// of it, so every line would show ten seconds late; and it lists each subtitle of the title, where a Plex server sends only the chosen one.
///
/// Emby reads the text along with the picture it makes, and after a jump has the player wait six seconds for a piece with nothing in it.
/// Asked for the same lines by their time it has them at once, so its list becomes one of such spans, stamped for its transport stream.
///
/// The picture and the sound are still read from the server itself. The list of their pieces comes through here too where the server would
/// have it wrong (`PieceFault`), which the address says of such a stream.
package enum SubtitledPlaylist {
    package enum Answer: Equatable, Sendable {
        case playlist(String)
        case text(String)
    }

    private static let ours = "crucible-"
    private static let stamp = "X-TIMESTAMP-MAP=MPEGTS:"

    /// The address that leads what lies at `url` through here on its way to the player; nil for one the player has to open itself.
    package static func address(of url: URL, fault: PieceFault? = nil) -> URL? {
        url.scheme == "http" || url.scheme == "https" ? URL(string: ours(fault) + url.absoluteString) : nil
    }

    private static func ours(_ fault: PieceFault?) -> String { ours + (fault.map { $0.rawValue + "-" } ?? "") }

    /// What is put right in the list of pieces of the stream at `address`.
    package static func fault(of address: URL) -> PieceFault? { PieceFault.allCases.first { address.scheme?.hasPrefix(ours($0)) == true } }

    /// Where on the server the thing at `address` lies.
    package static func server(of address: URL) -> URL? {
        guard address.scheme?.hasPrefix(ours) == true else { return nil }
        return URL(string: String(address.absoluteString.dropFirst(ours(fault(of: address)).count)))
    }

    /// What the player gets for what the server had at `url`. The pieces of a picture are the server's own to send.
    package static func answer(_ data: Data, from url: URL, fault: PieceFault? = nil) -> Answer {
        let text = String(decoding: data, as: UTF8.self)
        guard text.hasPrefix("#EXTM3U") else { return .text(text.contains(stamp) ? fromTheStart(text) : EmbyWords.stamped(text, from: url)) }
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        if let spans = EmbyWords.spans(of: lines, at: url) { return .playlist(spans.joined(separator: "\n")) }
        let isMaster = lines.contains { $0.hasPrefix("#EXT-X-STREAM-INF") }
        let answer = isMaster ? master(lines, url, fault) : lines.map { line in
            line.hasPrefix("#EXT-X-MAP:") ? readdressed(line) { absolute($0, url) } : piece(line, url, throughHere: fault == nil)
        }
        return .playlist(answer.joined(separator: "\n"))
    }

    /// The subtitle chosen is the one the server marks as the default, or the only one it lists.
    private static func master(_ lines: [String], _ url: URL, _ fault: PieceFault?) -> [String] {
        let subtitles = lines.filter(isSubtitle)
        let chosen = subtitles.first { $0.contains("DEFAULT=YES") } ?? subtitles.first
        return lines.filter { !isSubtitle($0) || $0 == chosen }.map { line in
            if line == chosen { return readdressed(line) { absolute($0, url).flatMap { address(of: $0) } } }
            return line.hasPrefix("#") ? readdressed(line) { absolute($0, url) } : piece(EmbyWords.picture(line), url, throughHere: fault != nil, fault: fault)
        }
    }

    private static func isSubtitle(_ line: String) -> Bool { line.hasPrefix("#EXT-X-MEDIA:") && line.contains("TYPE=SUBTITLES") }

    private static func piece(_ line: String, _ url: URL, throughHere: Bool, fault: PieceFault? = nil) -> String {
        guard !line.isEmpty, !line.hasPrefix("#"), let place = absolute(line, url) else { return line }
        return (throughHere ? address(of: place, fault: fault) ?? place : place).absoluteString
    }

    private static func readdressed(_ line: String, _ place: (String) -> URL?) -> String {
        guard let start = line.range(of: "URI=\"")?.upperBound, let end = line[start...].firstIndex(of: "\""),
              let url = place(String(line[start..<end])) else { return line }
        return line[..<start] + url.absoluteString + line[end...]
    }

    private static func absolute(_ path: String, _ url: URL) -> URL? { URL(string: path, relativeTo: url)?.absoluteURL }

    /// What the player gets for text that is long in coming, so that the picture does not wait for it.
    package static let silence = Answer.text("WEBVTT\n\n")

    private static func fromTheStart(_ text: String) -> String {
        guard let start = text.range(of: stamp)?.upperBound else { return text }
        let end = text[start...].firstIndex { !$0.isNumber } ?? text.endIndex
        return text.replacingCharacters(in: start..<end, with: "0")
    }
}
