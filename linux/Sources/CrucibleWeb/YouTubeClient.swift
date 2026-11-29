import Crypto
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why a request to the signed-in account's pages on YouTube failed.
package enum YouTubeError: Error, Equatable, Sendable {
    /// The cookies are not a signed-in account's, or the account has been signed out.
    case signedOut
    case http(Int)
    case unreadable
    /// The site gave the video no way to count a watch: it is private, removed, live or behind an age check.
    case unavailable
}

package typealias YouTubeInboxError = YouTubeError

/// The signed-in viewer's own calls to YouTube: the web client's `youtubei/v1` endpoints, signed with the browser's cookies
/// as the site's own pages sign them, and the plain requests its player sends to count a watch.
package struct YouTubeClient: Sendable {
    package static let userAgent = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36"
    private static let version = VersionBox()

    private let cookies: YouTubeCookies

    package init(cookies: YouTubeCookies) {
        self.cookies = cookies
    }

    /// The site's answer to `endpoint` (`player`, `notification/get_notification_menu`) with `fields` beside the web
    /// client's context.
    package func call(_ endpoint: String, _ fields: [String: Any] = [:]) async throws -> Data {
        let version = try await clientVersion()
        var request = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/\(endpoint)?prettyPrint=false")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        var body = fields
        body["context"] = ["client": ["clientName": "WEB", "clientVersion": version, "hl": "en", "gl": "US"]]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(cookies.header, forHTTPHeaderField: "Cookie")
        request.setValue(sapisidHash(cookies.sapisid), forHTTPHeaderField: "Authorization")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "X-Origin")
        request.setValue("0", forHTTPHeaderField: "X-Goog-AuthUser")
        request.setValue("1", forHTTPHeaderField: "X-Youtube-Client-Name")
        request.setValue(version, forHTTPHeaderField: "X-Youtube-Client-Version")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw YouTubeError.unreadable }
        guard http.statusCode == 200 else { throw YouTubeError.http(http.statusCode) }
        return data
    }

    /// Sends a request of the site's player to count a watch, with the account's cookies as the browser sends them.
    package func ping(_ url: URL) async throws {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(cookies.header, forHTTPHeaderField: "Cookie")
        request.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw YouTubeError.unreadable }
        guard (200..<300).contains(http.statusCode) else { throw YouTubeError.http(http.statusCode) }
    }

    private func clientVersion() async throws -> String {
        if let cached = Self.version.value { return cached }
        var request = URLRequest(url: URL(string: "https://www.youtube.com/")!)
        request.timeoutInterval = 20
        request.setValue(cookies.header, forHTTPHeaderField: "Cookie")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: request)
        let html = String(decoding: data, as: UTF8.self)
        let pattern = #""INNERTUBE_CLIENT_VERSION":"([^"]+)""#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 1), in: html) else {
            throw YouTubeError.unreadable
        }
        let version = String(html[range])
        Self.version.value = version
        return version
    }

    private func sapisidHash(_ sapisid: String) -> String {
        let timestamp = Int(Date().timeIntervalSince1970)
        let origin = "https://www.youtube.com"
        let digest = Insecure.SHA1.hash(data: Data("\(timestamp) \(sapisid) \(origin)".utf8))
        let hash = digest.map { String(format: "%02x", $0) }.joined()
        return "SAPISIDHASH \(timestamp)_\(hash)"
    }
}

/// The client version read once a launch, shared by every request.
private final class VersionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?

    var value: String? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
