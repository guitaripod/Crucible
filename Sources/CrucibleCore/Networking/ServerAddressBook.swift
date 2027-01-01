import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where a server's pictures, files and streams are.
///
/// What the app asks of a server goes through `APIClient`. What the system player, an image loader, a background download or
/// the Top Shelf fetches by itself needs a URL instead, and every such URL is made here: a server of another kind is another
/// book, and nothing else has to know where it keeps things.
package struct ServerAddressBook: Sendable, Hashable {
    package let baseURL: URL
    package let token: String

    package init(baseURL: URL, token: String) {
        self.baseURL = baseURL
        self.token = token
    }

    /// The server's picture at `path`, drawn to fill `width` by `height`. `keepsClear` asks for one whose see-through parts
    /// stay so, at the size it fits. `carriesToken` is for a reader that cannot send `headers`; every other picture's URL
    /// says nothing secret, since it ends up in caches and logs.
    package func picture(_ path: String, width: Int, height: Int, keepsClear: Bool = false, carriesToken: Bool = false) -> URL? {
        guard var components = URLComponents(string: root + "/photo/:/transcode") else { return nil }
        components.queryItems = [
            URLQueryItem(name: "url", value: path),
            URLQueryItem(name: "width", value: "\(width)"),
            URLQueryItem(name: "height", value: "\(height)"),
            keepsClear ? URLQueryItem(name: "format", value: "png") : URLQueryItem(name: "minSize", value: "1"),
        ] + (carriesToken ? [URLQueryItem(name: "X-Plex-Token", value: token)] : [])
        return components.url
    }

    /// The file at `key` as it lies on the server, for `device` to play.
    package func file(_ key: String, for device: Device = .current) -> URL? {
        URL(string: root + key + (key.contains("?") ? "&" : "?") + Self.query(identity(of: device)))
    }

    /// The playlist of `order`, which the server packs or converts as it is played.
    package func stream(_ order: StreamOrder) -> URL? {
        URL(string: root + "/video/:/transcode/universal/start.m3u8?" + Self.query(order.fields + identity(of: order.device)))
    }

    /// What lies at `path` on the server, asked with everything that proves who asks.
    package func request(_ path: String) -> URLRequest? {
        guard let url = URL(string: root + path) else { return nil }
        var request = URLRequest(url: url)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        return request
    }

    /// What proves who asks, for a reader that sends headers.
    package var headers: [String: String] { PlexHeaders.allHeaders(token: token) }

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

/// A stream asked of a server: what to play, from where, and what this device takes as it is.
package struct StreamOrder: Sendable, Hashable {
    package typealias Field = (name: String, value: String)

    /// The title or the live channel's session to play.
    package var path: String
    package var mediaIndex = 0
    /// Names the stream, so it can be kept going and ended.
    package var session: String
    /// Whether the server shows `session` as who is playing, which a stream read without the app's own headers needs.
    package var namesPlayer = false
    /// Where to begin, in seconds.
    package var start: Double?
    /// What becomes of the subtitles: Plex's word for it, or nil where there are none.
    package var subtitles: String?
    package var subtitleSize: Int?
    /// What the device takes as it is, in the words of `StreamProfile`.
    package var profile: String?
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
