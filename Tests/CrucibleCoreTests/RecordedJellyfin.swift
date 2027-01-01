import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@testable import CrucibleCore

/// A Jellyfin or Emby server of a few recorded answers, which remembers what it was asked.
final class RecordedJellyfin: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [String: String]
    private var log: [URLRequest] = []
    private let kind: ServerKind

    init(_ answers: [String: String], kind: ServerKind = .jellyfin) {
        self.answers = answers
        self.kind = kind
    }

    var asked: [String] {
        lock.withLock { log.map { "\($0.httpMethod ?? "GET") \($0.url?.path ?? "")" } }
    }

    func query(of path: String) -> [String: String] {
        let url = lock.withLock { log.last { $0.url?.path == path }?.url }
        let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }) { $1 }
    }

    func body(of path: String) -> [String: Any] {
        let data = lock.withLock { log.last { $0.url?.path == path }?.httpBody } ?? Data()
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    /// The answer recorded for the request's path, or for its path and the part of its query after the `?`.
    private func answer(_ request: URLRequest) -> (Data, Int) {
        lock.withLock {
            log.append(request)
            let path = request.url?.path ?? "", query = request.url?.query ?? ""
            let found = answers.first { key, _ in
                let halves = key.split(separator: "?", maxSplits: 1).map(String.init)
                return halves[0] == path && halves.count == 2 && query.contains(halves[1])
            }?.value ?? answers[path]
            if let found { return (Data(found.utf8), 200) }
            return (Data(), request.httpMethod == "GET" ? 404 : 204)
        }
    }

    var translator: JellyfinTranslator { JellyfinTranslator(server: server) }

    var server: JellyfinServer {
        JellyfinServer(kind: kind, address: URL(string: "http://jelly.test:8096/base")!, token: "t", userID: "u", deviceID: "d") { [self] in answer($0) }
    }
}
