import Foundation
#if canImport(os)
import os
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import MidgarCore

package enum APIError: Error, LocalizedError, Sendable {
    case invalidURL
    case httpError(statusCode: Int, message: String)
    case decodingError(String)
    case noServerConfigured
    case unauthorized
    case rateLimited
    case serverUnavailable
    case timedOut
    case secureConnectionFailed

    package var errorDescription: String? {
        switch self {
        case .invalidURL:
            return String(localized: "Invalid URL")
        case .httpError(let code, let message):
            return String(localized: "HTTP \(code): \(message)")
        case .decodingError(let detail):
            return String(localized: "Decoding error: \(detail)")
        case .noServerConfigured:
            return String(localized: "No server configured")
        case .unauthorized:
            return String(localized: "Authentication expired. Please sign in again.")
        case .rateLimited:
            return String(localized: "The server is rate limiting requests. Please try again shortly.")
        case .serverUnavailable:
            return String(localized: "The server is temporarily unavailable. Please try again shortly.")
        case .timedOut:
            return String(localized: "The request timed out. Please check your connection and try again.")
        case .secureConnectionFailed:
            return String(localized: "Could not connect securely to the server. Crucible will re-check your server's address on the next launch.")
        }
    }
}

package actor APIClient {
    package nonisolated let token: String
    /// The server beside the first one this client is for; nil for the first server, whose client asks for all of them.
    private nonisolated let member: ServerMember?
    private var baseURLStorage: URL
    private let decoder: JSONDecoder

    private struct CacheEntry {
        let container: PlexMediaContainer
        let at: Date
        let generation: UInt64
    }

    /// How long a title's answer is reused: long enough for the screens and the player asking for the same title at once to share
    /// one request, short enough that reopening a screen asks the server again.
    private static let cacheTTL: TimeInterval = 15
    private var containerCache: [String: CacheEntry] = [:]

    /// Moves on whenever anything on the server may have changed, for every client signed in with the same token at once. An
    /// answer kept from an earlier generation is never served, and an answer to a request that was already on its way when the
    /// change happened is never kept.
    private nonisolated static let cacheGenerations = OSAllocatedUnfairLock<[String: UInt64]>(initialState: [:])

    /// Current server base URL. Awaitable from anywhere; follows a route switch made by any client or the route monitor.
    package var baseURL: URL {
        followMovedRoute()
        return baseURLStorage
    }

    /// Where the server keeps what is fetched without this client, by the route in use now.
    package var addresses: ServerAddressBook { book(at: baseURL) }

    private nonisolated func book(at url: URL) -> ServerAddressBook { ServerAddressBook(kind: member?.kind ?? .ofFirst, baseURL: url, token: token) }

    package init(baseURL: URL, token: String) {
        self.init(baseURL: baseURL, token: token, member: nil)
    }

    init(baseURL: URL, token: String, member: ServerMember?) {
        self.baseURLStorage = baseURL
        self.token = token
        self.member = member
        self.decoder = JSONDecoder()
    }

    /// Called (rarely) when the server's route changes; reconfigures the URL-derived singletons so image loads and downloads
    /// follow the new route.
    package nonisolated static let onBaseURLChanged = OSAllocatedUnfairLock<(@Sendable (URL) -> Void)?>(initialState: nil)

    /// The route the connected server moved to last and the routes it replaced, so every client of that server follows a
    /// switch made by one of them, or by the route monitor, on its next request instead of finding the old route dead itself.
    private nonisolated static let movedRoute = OSAllocatedUnfairLock<(from: Set<URL>, to: URL)?>(initialState: nil)

    /// Moves every client of the server reachable at `routes` to `url`, and the image loader and downloads with them.
    package nonisolated static func move(to url: URL, replacing routes: Set<URL>) {
        movedRoute.withLock { $0 = (routes.union([url]), url) }
        ServerFleet.firstMoved(to: url)
        onBaseURLChanged.withLock { $0 }?(url)
    }

    /// A sign-out or another server: no client follows the last server's move any more.
    package nonisolated static func forgetMovedRoute() {
        movedRoute.withLock { $0 = nil }
    }

    private func followMovedRoute() {
        guard let moved = Self.movedRoute.withLock({ $0 }), moved.to != baseURLStorage, moved.from.contains(baseURLStorage) else { return }
        baseURLStorage = moved.to
        containerCache.removeAll()
    }

    /// Forgets every answer every client signed in with `token` keeps, including those still on their way.
    package nonisolated static func invalidateCaches(token: String) {
        cacheGenerations.withLock { $0[token, default: 0] &+= 1 }
    }

    private nonisolated var cacheGeneration: UInt64 {
        Self.cacheGenerations.withLock { $0[token] ?? 0 }
    }

    /// Forgets every answer this client and every other client of the same account keep.
    package func invalidateCache() {
        Self.invalidateCaches(token: token)
        containerCache.removeAll()
    }

    /// Forgets what is known of `ratingKey`. A title's season, show and library listings change with it, so every other kept
    /// answer goes too.
    package func invalidate(ratingKey: String) {
        invalidateCache()
    }

    package func request<T: Decodable & Sendable>(_ endpoint: PlexEndpoint) async throws -> T {
        let (data, httpResponse) = try await requestRaw(endpoint)
        try Self.validateStatus(httpResponse.statusCode, data: data)
        return try decode(T.self, from: data)
    }

    private func requestRaw(_ endpoint: PlexEndpoint) async throws -> (Data, HTTPURLResponse) {
        guard member == nil, !endpoint.isPlexTV, let fleet = ServerFleet.current else { return try await ownAnswer(endpoint) }
        return try await fleet.answer(endpoint) { try await self.ownAnswer($0) }
    }

    /// What this client's own server answers.
    private func ownAnswer(_ endpoint: PlexEndpoint) async throws -> (Data, HTTPURLResponse) {
        if member == nil, let first = ServerFleet.current?.first, !endpoint.isPlexTV { return try await first.ask(ServerQuestion(endpoint)) }
        return try await requestRaw { [token] in try endpoint.urlRequest(baseURL: $0, token: token) }
    }

    /// Sends what `build` makes of the server's address, again at another of its addresses when this one stopped answering.
    private func requestRaw(_ build: @Sendable (URL) throws -> URLRequest) async throws -> (Data, HTTPURLResponse) {
        followMovedRoute()
        let used = baseURLStorage
        let urlRequest = try build(used)
        do {
            return try await Self.performWithRetry { try await Self.send(urlRequest) }
        } catch {
            guard Self.isTransportFailure(error), canAttemptFailover else { throw error }
            followMovedRoute()
            if baseURLStorage != used {
                let moved = try build(baseURLStorage)
                return try await Self.performWithRetry { try await Self.send(moved) }
            }
            try await Self.backoff(attempt: 1)
            return try await failover { try await Self.send(try build($0)) }
        }
    }

    /// The file at `address` as it is stored: a path on the server, or a whole address elsewhere, which never sees the token.
    package func file(at address: String) async throws -> Data {
        let answer: (Data, HTTPURLResponse)
        if address.hasPrefix("/") {
            answer = try await requestRaw { base in
                guard var request = self.book(at: base).request(address) else { throw APIError.invalidURL }
                request.setValue("*/*", forHTTPHeaderField: "Accept")
                return request
            }
        } else {
            guard let url = URL(string: address), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { throw APIError.invalidURL }
            answer = try await Self.performWithRetry { try await Self.send(URLRequest(url: url)) }
        }
        try Self.validateStatus(answer.1.statusCode, data: answer.0)
        return answer.0
    }

    /// The answer of the one server in `seat`, also to what every server is asked otherwise.
    package func requestContainer(_ endpoint: PlexEndpoint, of seat: ServerSeat) async throws -> PlexMediaContainer {
        guard member == nil, let fleet = ServerFleet.current else { return try await requestContainer(endpoint) }
        let (data, response) = try await fleet.answer(endpoint, of: seat) { try await self.ownAnswer($0) }
        try Self.validateStatus(response.statusCode, data: data)
        return try decode(PlexResponse.self, from: data).MediaContainer
    }

    package func requestContainer(_ endpoint: PlexEndpoint) async throws -> PlexMediaContainer {
        let key = Self.cacheKey(for: endpoint)
        if let key, let cached = cachedContainer(forKey: key) {
            return cached
        }
        let generation = cacheGeneration
        let response: PlexResponse = try await request(endpoint)
        let container = response.MediaContainer
        if let key, generation == cacheGeneration {
            containerCache[key] = CacheEntry(container: container, at: Date(), generation: generation)
        }
        return container
    }

    /// Asks once, at the route in use, and not again when that fails: for what a stream about to start does better without than
    /// wait for.
    package func requestOnce(_ endpoint: PlexEndpoint) async throws {
        let fleet = member == nil ? ServerFleet.current : nil
        let once: @Sendable (PlexEndpoint) async throws -> (Data, HTTPURLResponse) = { [token] in
            if let first = fleet?.first { return try await first.ask(ServerQuestion($0)) }
            return try await Self.send(try $0.urlRequest(baseURL: await self.baseURL, token: token))
        }
        let (data, response) = if let fleet { try await fleet.answer(endpoint, first: once) } else { try await once(endpoint) }
        try Self.validateStatus(response.statusCode, data: data)
    }

    package func requestVoid(_ endpoint: PlexEndpoint) async throws {
        _ = try await requestRaw(endpoint)
    }

    /// Like `requestVoid`, but an answer outside 2xx is a failure too: for calls whose outcome the viewer is told about.
    package func requestConfirmed(_ endpoint: PlexEndpoint) async throws {
        let (data, response) = try await requestRaw(endpoint)
        try Self.validateStatus(response.statusCode, data: data)
    }

    private func cachedContainer(forKey key: String) -> PlexMediaContainer? {
        guard let entry = containerCache[key] else { return nil }
        guard entry.generation == cacheGeneration, Date().timeIntervalSince(entry.at) <= Self.cacheTTL else {
            containerCache.removeValue(forKey: key)
            return nil
        }
        return entry.container
    }

    private static func cacheKey(for endpoint: PlexEndpoint) -> String? {
        switch endpoint {
        case .metadata, .children:
            return endpoint.path
        default:
            return nil
        }
    }

    private func decode<T: Decodable & Sendable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            let body = String(data: data.prefix(280), encoding: .utf8) ?? "non-utf8"
            MidgarLog.error("Decode \(T.self) failed: \(String(describing: error)) | body: \(body)", category: .networking)
            throw APIError.decodingError(error.localizedDescription)
        }
    }

    package nonisolated func identityCheck() async -> Bool {
        await Self.probe(baseURL: baseURL, token: token, kind: member?.kind ?? .ofFirst)
    }

    /// Whether a server answers at `baseURL`, which needs no sign-in and no TLS pinning.
    package nonisolated static func probe(baseURL: URL, token: String, kind: ServerKind = .plex) async -> Bool {
        await ConnectionProber.probe(baseURL: baseURL, token: token, kind: kind, timeout: 6) != nil
    }

    package static func plexTVRequest<T: Decodable & Sendable>(_ endpoint: PlexEndpoint, token: String? = nil) async throws -> T {
        let urlRequest = try plexTVURLRequest(endpoint, token)
        let (data, httpResponse) = try await performWithRetry { try await send(urlRequest) }
        try validateStatus(httpResponse.statusCode, data: data)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            MidgarLog.error("Decode \(T.self) failed: \(error.localizedDescription)", category: .networking)
            throw APIError.decodingError(error.localizedDescription)
        }
    }

    /// Nothing is asked of plex.tv in the name of a viewer who has no account there.
    private static func plexTVURLRequest(_ endpoint: PlexEndpoint, _ token: String?) throws -> URLRequest {
        guard token?.isEmpty != true else { throw APIError.noServerConfigured }
        return try endpoint.urlRequest(baseURL: PlexEndpoint.plexTVBaseURL, token: token)
    }

    /// The raw body of a plex.tv answer, for one whose shape varies too much to decode as one type.
    package static func plexTVData(_ endpoint: PlexEndpoint, token: String?) async throws -> Data {
        let urlRequest = try plexTVURLRequest(endpoint, token)
        let (data, httpResponse) = try await performWithRetry { try await send(urlRequest) }
        try validateStatus(httpResponse.statusCode, data: data)
        return data
    }

    static func plexTVRequestVoid(_ endpoint: PlexEndpoint, token: String? = nil) async throws {
        let urlRequest = try plexTVURLRequest(endpoint, token)
        let (data, httpResponse) = try await performWithRetry { try await send(urlRequest) }
        try validateStatus(httpResponse.statusCode, data: data)
    }

    static func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await HTTPSession.current.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else {
                throw APIError.invalidURL
            }
            return (data, httpResponse)
        } catch let error as URLError where error.code == .timedOut {
            throw APIError.timedOut
        }
    }

    static func isTransportFailure(_ error: Error) -> Bool {
        switch error {
        case APIError.timedOut:
            return true
        case let urlError as URLError:
            return transportURLErrorCodes.contains(urlError.code)
        default:
            return false
        }
    }

    private var canAttemptFailover: Bool {
        if let member { return member.addresses.count > 1 }
        return ServerBootstrap.isAuthenticated && ServerBootstrap.machineIdentifier != nil
    }
    private static let transportURLErrorCodes: Set<URLError.Code> = transientURLErrorCodes.union([.secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid])

    /// The pinned route died mid-session. Re-discover the server's advertised connections from
    /// plex.tv (the stored token authorizes this), probe them all in parallel, repin the first
    /// reachable one, and replay the failed request against it. Throws the original error when
    /// nothing is reachable so the UI keeps its normal failure path.
    private func failover(
        _ replay: @Sendable (URL) async throws -> (Data, HTTPURLResponse)
    ) async throws -> (Data, HTTPURLResponse) {
        MidgarLog.error("Transport failure on \(self.baseURLStorage.absoluteString); attempting failover", category: .networking)
        if let member { return try await failover(of: member, replay) }
        let candidates = await Self.discoverCandidates(token: ServerBootstrap.plexTVToken(or: token), pinned: baseURL).filter { $0 != baseURL }
        var reachable = await ServerConnectionResolver.firstReachable(candidates, token: token)
        if reachable == nil, let connection = ServerBootstrap.connection() {
            let tailnet = await ServerConnectionResolver.tailnetRoutes(for: connection).filter { $0 != baseURL }
            reachable = await ServerConnectionResolver.firstReachable(tailnet, token: token)
        }
        guard let candidate = reachable else {
            MidgarLog.error("Failover from \(baseURLStorage.absoluteString) found no reachable route", category: .networking)
            throw APIError.serverUnavailable
        }
        MidgarLog.notice("Failover to \(candidate.absoluteString)", category: .networking)
        MidgarLog.notice("Failover to \(candidate.absoluteString)", category: .networking)
        ServerBootstrap.repin(uri: candidate)
        Self.move(to: candidate, replacing: Set(candidates + [baseURLStorage]))
        followMovedRoute()
        return try await Self.performWithRetry { try await replay(candidate) }
    }

    /// Another server's way in is one of those it was added with; nobody else knows of more.
    private func failover(
        of member: ServerMember, _ replay: @Sendable (URL) async throws -> (Data, HTTPURLResponse)
    ) async throws -> (Data, HTTPURLResponse) {
        guard let candidate = await member.otherAddress(than: baseURLStorage) else { throw APIError.serverUnavailable }
        baseURLStorage = candidate
        ServerRoster().prefer(candidate, for: member.seat)
        ServerFleet.current?.moved(member.seat, to: book(at: candidate))
        return try await Self.performWithRetry { try await replay(candidate) }
    }

    /// Stored candidates first (no network beyond the probe), then plex.tv resources.
    static func discoverCandidates(token: String, pinned: URL) async -> [URL] {
        var seen: [URL] = []
        if let stored = ServerBootstrap.connection()?.candidateURIs {
            seen.append(contentsOf: stored)
        }
        if let resources: [PlexResource] = try? await plexTVRequest(.resources, token: token) {
            for resource in resources where resource.provides.contains("server") {
                for connection in resource.connections {
                    if let url = URL(string: connection.uri), !seen.contains(url) {
                        seen.append(url)
                    }
                }
            }
        }
        return seen.filter { $0 != pinned }
    }

    static func validateStatus(_ statusCode: Int, data: Data) throws {
        if statusCode == 401 {
            throw APIError.unauthorized
        }
        if statusCode == 429 {
            throw APIError.rateLimited
        }
        if (500...599).contains(statusCode) {
            throw APIError.serverUnavailable
        }
        guard (200...299).contains(statusCode) else {
            throw APIError.httpError(statusCode: statusCode, message: Self.reason(for: statusCode))
        }
    }

    private static func reason(for statusCode: Int) -> String {
        HTTPURLResponse.localizedString(forStatusCode: statusCode).capitalized
    }

    private static let maxRetries = 3
    private static let baseBackoff: TimeInterval = 0.5
    private static let maxBackoff: TimeInterval = 4

    static func performWithRetry(
        _ operation: () async throws -> (Data, HTTPURLResponse)
    ) async throws -> (Data, HTTPURLResponse) {
        var attempt = 0
        while true {
            do {
                let (data, httpResponse) = try await operation()
                if attempt < maxRetries, isTransient(statusCode: httpResponse.statusCode) {
                    attempt += 1
                    try await backoff(attempt: attempt)
                    continue
                }
                return (data, httpResponse)
            } catch {
                guard attempt < maxRetries, isTransient(error: error) else { throw error }
                attempt += 1
                try await backoff(attempt: attempt)
            }
        }
    }

    private static func isTransient(statusCode: Int) -> Bool {
        statusCode == 429 || (500...599).contains(statusCode)
    }

    private static func isTransient(error: Error) -> Bool {
        switch error {
        case APIError.rateLimited, APIError.serverUnavailable, APIError.timedOut:
            return true
        case let urlError as URLError:
            return transientURLErrorCodes.contains(urlError.code)
        default:
            return false
        }
    }

    private static let transientURLErrorCodes: Set<URLError.Code> = [
        .timedOut,
        .cannotConnectToHost,
        .networkConnectionLost,
        .notConnectedToInternet,
        .dnsLookupFailed,
        .cannotFindHost,
    ]

    private static func backoff(attempt: Int) async throws {
        let exponential = baseBackoff * pow(2, Double(attempt - 1))
        let capped = min(exponential, maxBackoff)
        let jitter = Double.random(in: 0...(capped / 2))
        let delay = capped + jitter
        try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
    }
}

extension APIClient: FleetServer {
    func ask(_ question: ServerQuestion) async throws -> (Data, HTTPURLResponse) {
        try await requestRaw { base in
            guard let request = question.request(to: self.book(at: base)) else { throw APIError.invalidURL }
            return request
        }
    }

    func listen(connected: @escaping @Sendable () async -> Void, deliver: @escaping @Sendable (ServerEvent) async -> Void) async -> ServerEventStream.Outcome {
        await ServerEventStream.listen(api: self, connected: connected, deliver: deliver)
    }
}
