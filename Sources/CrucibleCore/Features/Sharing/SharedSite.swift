import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The few things Crucible asks of crucible.midgarcorp.cc: a list's short link, a list by its id, and the names of a title
/// someone shared. Each goes out only when the viewer shares a list or opens a link, and carries nothing about them or
/// their server.
package struct SharedSite: Sendable {
    /// What a title is called and known by elsewhere, since a link carries only a number and a shortened name.
    package struct Facts: Codable, Equatable, Sendable {
        package let title: String
        package let originalTitle: String?
        package let year: Int?
        package let imdb: String?
        package let trakt: Int?
        package let slug: String?

        package init(title: String, originalTitle: String? = nil, year: Int? = nil, imdb: String? = nil, trakt: Int? = nil, slug: String? = nil) {
            self.title = title
            self.originalTitle = originalTitle
            self.year = year
            self.imdb = imdb
            self.trakt = trakt
            self.slug = slug
        }
    }

    private struct Shortened: Decodable { let url: URL }
    private struct Kept: Decodable { let code: String }

    private static let patience: TimeInterval = 8

    package var send: @Sendable (URLRequest) async throws -> (Data, Int)

    package init(send: @escaping @Sendable (URLRequest) async throws -> (Data, Int)) {
        self.send = send
    }

    package static let live = SharedSite { request in
        let (data, response) = try await session.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = patience
        configuration.timeoutIntervalForResource = patience * 2
        return URLSession(configuration: configuration)
    }()

    /// The names of a title, or nil when the site has none or does not answer.
    func facts(kind: DiscoveryKind, tmdb: Int) async -> Facts? {
        await answer(URLRequest(url: address("api", kind.rawValue, String(tmdb))), as: Facts.self)
    }

    /// The short link of `list`, or its long one, which needs nothing kept anywhere, when the site cannot be asked.
    package func link(to list: SharedList) async -> URL {
        let code = list.code
        var request = URLRequest(url: address("api", "list"))
        request.httpMethod = "POST"
        request.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(code.utf8)
        if let url = await answer(request, as: Shortened.self)?.url, case .list = SharedLink(url: url) { return url }
        return SharedLink.list(code).url
    }

    /// The list a link names: read from the link itself when it is written out there, asked for by its id otherwise.
    package func list(at address: String) async -> SharedList? {
        guard SharedList.isShortID(address) else { return SharedList(code: address) }
        return await answer(URLRequest(url: self.address("api", "list", address)), as: Kept.self).flatMap { SharedList(code: $0.code) }
    }

    private func address(_ parts: String...) -> URL {
        parts.reduce(SharedLink.site) { $0.appendingPathComponent($1) }
    }

    private func answer<Value: Decodable>(_ request: URLRequest, as type: Value.Type) async -> Value? {
        guard let (data, status) = try? await send(request), status == 200 else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
