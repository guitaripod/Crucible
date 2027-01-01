import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import CrucibleCore

/// Answers `URLSession.shared` requests for one fake host, so loaders run against canned Plex responses and every request is recorded in order.
final class DetailStubServer: @unchecked Sendable {
    struct Reply {
        var status = 200
        var body: [String: Any] = [:]
        var failsAtTransport = false
        /// A file sent as it is, a request for a range of it getting the range.
        var file: Data?
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var servers: [String: DetailStubServer] = [:]
    nonisolated(unsafe) private static var registered = false

    let host = "detail-\(UUID().uuidString.lowercased()).test"
    private let state = NSLock()
    private var replies: [String: Reply] = [:]
    private var queryReplies: [(path: String, query: String, reply: Reply)] = []
    private var log: [String] = []
    private var urlLog: [String] = []

    init() {
        TestHTTP.install()
        Self.lock.lock()
        defer { Self.lock.unlock() }
        if !Self.registered {
            URLProtocol.registerClass(StubProtocol.self)
            Self.registered = true
        }
        Self.servers[host] = self
    }

    deinit {
        Self.lock.lock()
        Self.servers[host] = nil
        Self.lock.unlock()
    }

    var client: APIClient {
        APIClient(baseURL: URL(string: "http://\(host)")!, token: "token-\(host)")
    }

    var requests: [String] {
        state.lock()
        defer { state.unlock() }
        return log
    }

    var requestedURLs: [String] {
        state.lock()
        defer { state.unlock() }
        return urlLog
    }

    func reply(path: String, status: Int = 200, items: [PlexMetadata] = []) {
        let metadata = items.map(DetailFixtures.json)
        let body: [String: Any] = metadata.isEmpty ? ["MediaContainer": ["size": 0]] : ["MediaContainer": ["size": metadata.count, "Metadata": metadata]]
        state.lock()
        replies[path] = Reply(status: status, body: body)
        state.unlock()
    }

    func reply(path: String, status: Int = 200, body: [String: Any]) {
        state.lock()
        replies[path] = Reply(status: status, body: body)
        state.unlock()
    }

    /// Answers requests for `path` whose query holds `query` with `items`, before what the path alone is answered with.
    func reply(path: String, query: String, items: [[String: Any]]) {
        state.lock()
        queryReplies.append((path, query, Reply(body: ["MediaContainer": ["size": items.count, "totalSize": items.count, "Metadata": items]])))
        state.unlock()
    }

    func reply(path: String, file: Data) {
        state.lock()
        replies[path] = Reply(file: file)
        state.unlock()
    }

    func failTransport(path: String) {
        state.lock()
        replies[path] = Reply(failsAtTransport: true)
        state.unlock()
    }

    func note(_ event: String) {
        state.lock()
        log.append(event)
        state.unlock()
    }

    fileprivate func answer(_ request: URLRequest) -> Reply {
        let path = request.url?.path ?? ""
        state.lock()
        log.append(path)
        urlLog.append(request.url?.absoluteString ?? path)
        let query = request.url?.query ?? ""
        let reply = queryReplies.first { $0.path == path && query.contains($0.query) }?.reply ?? replies[path]
        state.unlock()
        return reply ?? Reply(status: 404)
    }

    fileprivate static func server(for request: URLRequest) -> DetailStubServer? {
        lock.lock()
        defer { lock.unlock() }
        return request.url?.host.flatMap { servers[$0] }
    }
}

final class StubProtocol: StubURLProtocol {
    override class func canInit(with request: URLRequest) -> Bool {
        DetailStubServer.server(for: request) != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let server = DetailStubServer.server(for: request), let url = request.url else {
            answerOnce { $0.urlProtocol(self, didFailWithError: URLError(.cannotFindHost)) }
            return
        }
        let reply = server.answer(request)
        if reply.failsAtTransport {
            answerOnce { $0.urlProtocol(self, didFailWithError: URLError(.badURL)) }
            return
        }
        let part = reply.file.flatMap { Self.part(of: $0, asked: request.value(forHTTPHeaderField: "Range")) }
        let data = part ?? reply.file ?? (try? JSONSerialization.data(withJSONObject: reply.body)) ?? Data()
        let response = HTTPURLResponse(url: url, statusCode: part == nil ? reply.status : 206, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        answerOnce { client in
            client.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client.urlProtocol(self, didLoad: data)
            client.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}

    private static func part(of file: Data, asked range: String?) -> Data? {
        guard let ends = range?.dropFirst("bytes=".count).split(separator: "-").compactMap({ Int($0) }), ends.count == 2, ends[0] < file.count else { return nil }
        return Data(file[ends[0]..<min(ends[1] + 1, file.count)])
    }
}

/// One session for every stubbed request in the test run, with both stub protocols. Installed before the first stub
/// answers, because swift-corelibs-foundation's shared session never sees protocol classes registered after its first use.
enum TestHTTP {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self, LibraryStubProtocol.self] + (configuration.protocolClasses ?? [])
        return URLSession(configuration: configuration)
    }()

    static func install() {
        HTTPSession.install(session)
    }
}
