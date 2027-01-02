import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where a server's pictures, files and streams are.
///
/// What the app asks of a server goes through `APIClient`. What the system player, an image loader, a background download or
/// the Top Shelf fetches by itself needs a URL instead, and every such URL is made here: a server of another kind is another
/// book, and nothing else has to know where it keeps things.
///
/// The first server's book also finds what another server keeps: a path with that server's seat in it is looked up in that
/// server's own book.
package struct ServerAddressBook: Sendable, Hashable {
    package let kind: ServerKind
    package let baseURL: URL
    package let token: String

    /// `kind` is the first server's unless told otherwise.
    package init(kind: ServerKind = .ofFirst, baseURL: URL, token: String) {
        self.kind = kind
        self.baseURL = baseURL
        self.token = token
    }

    /// The book `path` is in, and the path as that book has it; nil when its server left.
    private func entry(_ path: String) -> (book: ServerAddressBook, path: String)? {
        let seat = ServerSeat.of(path)
        guard seat != .first else { return (self, path) }
        return ServerFleet.current?.book(of: seat).map { ($0, ServerSeat.bare(path)) }
    }

    /// Whether what `id` names is on a Plex server.
    package func isPlex(_ id: String) -> Bool { kind(of: id) == .plex }

    /// The kind of server that has what `id` names; nil when it left.
    package func kind(of id: String) -> ServerKind? { entry(id)?.book.kind }

    /// What is wrong with the list of pieces the server of `id` gives for `media`, whose picture it passes on as it is where that `isCopied`.
    package func pieceFault(of media: PlexMedia, in id: String, isCopied: Bool) -> PieceFault? {
        isCopied && kind(of: id) == .jellyfin ? CutPlaylist.fault(of: media) : nil
    }

    /// How `subtitle` comes with the converted picture of `id`. A player that draws every subtitle itself takes the file of it where the
    /// server gives one; Emby keeps a styled one styled by drawing it in.
    func delivery(of subtitle: PlexStream, in id: String, to player: PlaybackCapabilities) -> SubtitleDelivery {
        if subtitle.isBitmap { return .burned }
        let kind = entry(id)?.book.kind
        if player.playsEveryFile, kind != .plex { return .beside }
        return subtitle.isStyled && kind == .emby ? .burned : .track
    }

    /// The server's picture at `path`, drawn to fill `width` by `height`. `keepsClear` asks for one whose see-through parts
    /// stay so, at the size it fits. `carriesToken` is for a reader that cannot send `headers`; every other picture's URL
    /// says nothing secret, since it ends up in caches and logs.
    package func picture(_ path: String, width: Int, height: Int, keepsClear: Bool = false, carriesToken: Bool = false) -> URL? {
        guard let (book, path) = entry(path) else { return nil }
        switch book.kind {
        case .plex: return book.plexPicture(path, width, height, keepsClear: keepsClear, carriesToken: carriesToken)
        case .jellyfin, .emby:
            return JellyfinFiles.picture(path, width: width, height: height).flatMap { URL(string: book.root + $0 + (carriesToken ? book.proof : "")) }
        }
    }

    /// A picture a guide names, by an address on the web or by a path on the server that keeps the guide.
    func guidePicture(_ name: String) -> URL? {
        if name.hasPrefix("http://") || name.hasPrefix("https://") { return URL(string: name) }
        guard let (book, path) = entry(name) else { return nil }
        return book.kind == .plex ? URL(string: book.root + (path.hasPrefix("/") ? path : "/" + path)) : book.picture(path, width: 480, height: 270)
    }

    private func plexPicture(_ path: String, _ width: Int, _ height: Int, keepsClear: Bool, carriesToken: Bool) -> URL? {
        guard var components = URLComponents(string: root + "/photo/:/transcode") else { return nil }
        components.queryItems = [
            URLQueryItem(name: "url", value: path),
            URLQueryItem(name: "width", value: "\(width)"),
            URLQueryItem(name: "height", value: "\(height)"),
            keepsClear ? URLQueryItem(name: "format", value: "png") : URLQueryItem(name: "minSize", value: "1"),
        ] + (carriesToken ? [URLQueryItem(name: "X-Plex-Token", value: token)] : [])
        return components.url
    }

    /// The file at `key` as it lies on the server, a title's own or a subtitle beside it, for `device` to play.
    package func file(_ key: String, for device: Device = .current) -> URL? {
        guard let (book, key) = entry(key) else { return nil }
        guard book.kind == .plex else { return JellyfinFiles.file(key).flatMap { URL(string: book.root + $0 + book.proof) } }
        return URL(string: book.root + key + (key.contains("?") ? "&" : "?") + Self.query(book.identity(of: device)))
    }

    /// The file of `subtitle`: the one that lies beside the title's own file at `key`, or the track in it, which a Plex server keeps to
    /// itself.
    package func subtitle(_ subtitle: PlexStream, of key: String?) -> URL? {
        if let beside = subtitle.key { return file(beside) }
        guard let (book, part) = key.flatMap(entry), book.kind != .plex else { return nil }
        return JellyfinFiles.key(of: subtitle, in: part).flatMap { book.file($0) }
    }

    /// The words of `subtitle` in the file at `key` without their look, whatever kind it is of; nil where the server hands none out.
    package func words(of subtitle: PlexStream, in key: String?) -> URL? {
        guard let (book, part) = key.flatMap(entry), book.kind != .plex, let words = JellyfinFiles.key(of: subtitle, in: part) else { return nil }
        return book.file(words.hasSuffix(JellyfinFiles.styled) ? String(words.dropLast(JellyfinFiles.styled.count)) : words)
    }

    /// The playlist of `order`, which the server packs or converts as it is played.
    package func stream(_ order: StreamOrder) -> URL? {
        guard let (book, path) = entry(order.path) else { return nil }
        var order = order
        order.path = path
        order.session = ServerSeat.bare(order.session)
        order.file = order.file.map(ServerSeat.bare)
        guard book.kind == .plex else { return URL(string: book.root + JellyfinFiles.stream(order, from: book.kind) + book.proof) }
        return URL(string: book.root + "/video/:/transcode/universal/start.m3u8?" + Self.query(order.fields + book.identity(of: order.device)))
    }

    /// What lies at `path` on the server, asked with everything that proves who asks.
    package func request(_ path: String) -> URLRequest? {
        guard let (book, path) = entry(path), let url = URL(string: book.root + (book.kind == .plex ? path : JellyfinFiles.file(path) ?? path)) else { return nil }
        var request = URLRequest(url: url)
        for (key, value) in book.headers { request.setValue(value, forHTTPHeaderField: key) }
        return request
    }

    /// What proves who asks for `url`, for a reader that sends headers: to a server that joined its own proof, to the first one
    /// what goes with `token`. No server ever sees another's.
    package static func headers(for url: URL, token: String) -> [String: String] {
        (ServerFleet.current?.book(at: url) ?? ServerAddressBook(baseURL: url, token: token)).headers
    }

    /// What proves who asks, for a reader that sends headers.
    package var headers: [String: String] {
        kind == .plex ? PlexHeaders.allHeaders(token: token) : ["Authorization": JellyfinServer.authorization(token: token, deviceID: PlexHeaders.clientIdentifier)]
    }

    /// What proves who asks at the end of an address on a Jellyfin or Emby server, for a reader that sends no headers.
    private var proof: String { "&\(kind == .emby ? "api_key" : "ApiKey")=\(token)" }

    private var root: String { baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }

    private func identity(of device: Device) -> [StreamOrder.Field] {
        [("X-Plex-Token", token), ("X-Plex-Client-Identifier", device.identifier)]
            + (device.platform.map { [("X-Plex-Platform", $0), ("X-Plex-Product", "Crucible")] } ?? [])
            + (device.profileName.map { [("X-Plex-Client-Profile-Name", $0)] } ?? [])
    }

    private static let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~/:")

    private static func query(_ fields: [StreamOrder.Field]) -> String {
        fields.map { "\($0.name)=\($0.value.addingPercentEncoding(withAllowedCharacters: plain) ?? "")" }.joined(separator: "&")
    }
}

extension ServerAddressBook {
    /// The device a file or a stream is for, as the server should know it.
    package struct Device: Sendable, Hashable {
        package var identifier: String
        /// Nil leaves the server to what the reader says of itself.
        package var platform: String?
        package var profileName: String?

        package init(identifier: String, platform: String? = nil, profileName: String? = nil) {
            self.identifier = identifier
            self.platform = platform
            self.profileName = profileName
        }

        /// This device, as a reader that says the rest itself.
        package static var current: Device { Device(identifier: PlexHeaders.clientIdentifier) }

        /// This device with all the server should know of it.
        package static var player: Device {
            Device(identifier: PlexHeaders.clientIdentifier, platform: AppPlatform.plexName, profileName: AppPlatform.plexProfileName)
        }
    }
}

extension StreamOrder {
    /// Who reads the pieces of a stream, which says what an Emby server has to make of them. Its MP4 pieces are counted from zero each time
    /// it starts over, and it starts over whenever a piece is asked for before it is made, so whoever jumps about in them loses the picture,
    /// and so does a download that was interrupted. The pieces of a transport stream say their own time, and it waits with them. Where it passes the picture on as it is, though, the first
    /// one after a jump begins at the key picture before its place in the list, seconds early, and Apple's player goes by the list.
    package enum Reader: Sendable {
        /// Apple's player, now or from a download, which shows HEVC from MP4 pieces alone: a film is encoded for it, a broadcast only where
        /// it has to be.
        case player
        /// mpv, which takes every picture from every kind of piece.
        case everyKind
        /// A clip (`ClipStream`), whose pieces are kept and cut: each has to begin with a key picture, and the sound is the stereo AAC that
        /// plays wherever a clip is sent. It sees to the pieces that are counted anew by itself.
        case cutter
    }
}

/// A stream asked of a server: what to play, from where, and what this device takes as it is.
package struct StreamOrder: Sendable, Hashable {
    package typealias Field = (name: String, value: String)

    /// The title or the live channel's session to play.
    package var path: String
    /// Which of the title's versions to play: its place among them, and the key of its file for a server that knows versions by name.
    package var mediaIndex = 0
    package var file: String?
    /// Names the stream, so it can be kept going and ended.
    package var session: String
    /// Whether the server shows `session` as who is playing, which a stream read without the app's own headers needs.
    package var namesPlayer = false
    /// Where to begin, in seconds.
    package var start: Double?
    /// Whether the stream itself has to begin at `start`, for a reader nobody can send there; a server that makes a playlist of the
    /// whole title otherwise leaves the way there to the player.
    package var beginsAtStart = false
    /// What becomes of the subtitles: Plex's word for it, or nil where there are none.
    package var subtitles: String?
    package var subtitleSize: Int?
    /// The sound and the subtitle by their numbers, for a server that keeps no choice of its own; Plex reads them off the part.
    package var audioStream: Int?
    package var subtitleStream: Int?
    /// What the device takes as it is, in the words of `StreamProfile`.
    package var profile: String?
    /// Who reads the pieces. Plex reads the rest of it off `profile`.
    package var reader = Reader.player
    /// The most the stream may take, in kbps; nil keeps the title's own quality.
    package var maxBitrate: Int?
    package var device: ServerAddressBook.Device

    package init(path: String, session: String, device: ServerAddressBook.Device = .player) {
        self.path = path
        self.session = session
        self.device = device
    }

    /// The stream of a title in the library.
    package init(title ratingKey: String, session: String, device: ServerAddressBook.Device = .player) {
        self.init(path: "/library/metadata/\(ratingKey)", session: session, device: device)
    }

    /// Picture and sound are copied where the device takes them, and the server keeps to the quality asked for.
    fileprivate var fields: [Field] {
        var fields: [Field] = [
            ("path", path), ("mediaIndex", "\(mediaIndex)"), ("partIndex", "0"), ("protocol", "hls"),
            ("fastSeek", "1"), ("directPlay", "0"), ("directStream", "1"), ("directStreamAudio", "1"), ("session", session),
        ]
        if namesPlayer { fields.append(("X-Plex-Session-Identifier", session)) }
        if let subtitleSize { fields += [("subtitleSize", "\(subtitleSize)"), ("audioBoost", "100")] }
        if let subtitles { fields.append(("subtitles", subtitles)) }
        fields += [("location", "lan"), ("autoAdjustQuality", "0")]
        if let profile { fields.append(("X-Plex-Client-Profile-Extra", profile)) }
        if let start { fields.append(("offset", "\(Int(StreamPosition.transcodeStart(start)))")) }
        if let maxBitrate { fields += [("maxVideoBitrate", "\(maxBitrate)"), ("videoQuality", "100")] }
        return fields
    }
}
