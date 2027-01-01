import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A request as it goes to one of the viewer's servers, in Plex's words.
package struct ServerQuestion: Sendable {
    package let method: String
    package let path: String
    package let query: [URLQueryItem]
    package let timeout: TimeInterval

    package init(method: String = "GET", path: String, query: [URLQueryItem] = [], timeout: TimeInterval = 15) {
        self.method = method
        self.path = path
        self.query = query
        self.timeout = timeout
    }

    init(_ endpoint: PlexEndpoint) {
        self.init(method: endpoint.method, path: endpoint.path, query: endpoint.queryItems ?? [], timeout: endpoint.timeout)
    }

    /// The server this is about: the one whose name is in the path, or else in the query.
    var seat: ServerSeat {
        let named = ServerSeat.of(path)
        guard named == .first else { return named }
        return query.lazy.compactMap(\.value).map(ServerSeat.of).first { $0 != .first } ?? .first
    }

    /// The question with the server's own names.
    var bare: ServerQuestion {
        ServerQuestion(
            method: method, path: ServerSeat.bare(path), query: query.map { URLQueryItem(name: $0.name, value: $0.value.map(ServerSeat.bare)) }, timeout: timeout
        )
    }

    func request(to book: ServerAddressBook) -> URLRequest? {
        guard var request = book.request(path), let url = request.url, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        if !query.isEmpty {
            components.queryItems = (components.queryItems ?? []) + query
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        request.url = components.url
        request.httpMethod = method
        request.timeoutInterval = timeout
        return request
    }
}
