import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(os)
import os
#endif
import MidgarCore

/// A server beside the first one, as the fleet talks to it.
protocol FleetServer: Sendable {
    /// Asks in Plex's words, with this server's own names, and answers in them.
    func ask(_ question: ServerQuestion) async throws -> (Data, HTTPURLResponse)
    /// The app found a better way to this server.
    func use(_ address: URL) async
    /// Hears what the server announces until the line ends, in its own names.
    func listen(connected: @escaping @Sendable () async -> Void, deliver: @escaping @Sendable (ServerEvent) async -> Void) async -> ServerEventStream.Outcome
}

extension FleetServer {
    func use(_ address: URL) async {}
    func listen(connected: @escaping @Sendable () async -> Void, deliver: @escaping @Sendable (ServerEvent) async -> Void) async -> ServerEventStream.Outcome { .refused }
}

/// The servers beside the first one, and what makes them one library with it.
///
/// A question about something another server has goes there, with the seat taken off its names and put back on the answer's. A
/// question about everything (Home, the libraries, a search, the playlists) goes to every server at once and comes back as one
/// answer. The first server is never waited for longer than without the others: one that is slow or away is left out, and asked
/// again a little later.
package final class ServerFleet: Sendable {
    struct Post: Sendable {
        let member: ServerMember
        let server: any FleetServer
    }

    private struct State {
        var books: [ServerSeat: ServerAddressBook]
        var awaySince: [ServerSeat: Date] = [:]
    }

    /// How long an answer waits for the other servers once the first has come.
    private static let patience: Duration = .milliseconds(1500)
    /// How long a server that did not answer is left out without being waited for.
    private static let rest: TimeInterval = 60

    enum Standing {
        case unasked
        case mustered(ServerFleet?)
    }

    private nonisolated static let shared = OSAllocatedUnfairLock<Standing>(initialState: .unasked)

    /// The servers a test has to itself, beside others that sign in and out.
    @TaskLocal nonisolated static var own: OSAllocatedUnfairLock<Standing>?

    private nonisolated static var standing: OSAllocatedUnfairLock<Standing> { own ?? shared }

    /// Nil with one Plex server, which then is asked exactly as if there could be no other. The servers come together when one is
    /// first needed, so whatever starts the app finds them: a tap, a background refresh or a notification.
    package nonisolated static var current: ServerFleet? {
        standing.withLock { standing in
            if case .mustered(let fleet) = standing { return fleet }
            let fleet = muster()
            standing = .mustered(fleet)
            return fleet
        }
    }

    package nonisolated static func member(at seat: ServerSeat) -> ServerMember? { current?.everyone.first { $0.seat == seat } }

    /// What the server in `seat` calls itself among all servers.
    nonisolated static func name(of seat: ServerSeat) -> String? { member(at: seat)?.id ?? (seat == .first ? ServerBootstrap.machineIdentifier : nil) }

    /// Where the server is that calls itself `name`, if the viewer has it. One that is here only for a move has nothing to show.
    nonisolated static func seat(named name: String) -> ServerSeat? {
        guard let current else { return ServerBootstrap.machineIdentifier == name ? .first : nil }
        return current.everyone.first { $0.id == name && !$0.isGuest }?.seat
    }

    /// The software of the server that has `name`, a title, a library or a stream.
    package nonisolated static func kind(of name: String) -> ServerKind { member(at: ServerSeat.of(name))?.kind ?? .ofFirst }

    nonisolated static func install(_ fleet: ServerFleet?) {
        standing.withLock { $0 = .mustered(fleet) }
    }

    /// A server joined or left, or another is first: they come together anew when next needed.
    package nonisolated static func disband() {
        standing.withLock { $0 = .unasked }
        Task { @MainActor in ServerEventHub.shared.serversChanged() }
    }

    /// The first server answers at another address now. A Plex server's own client follows by itself.
    nonisolated static func firstMoved(to address: URL) {
        guard case .mustered(let fleet?) = standing.withLock({ $0 }), let first = fleet.first else { return }
        Task { await first.use(address) }
    }

    private let posts: [Post]
    /// The first server when it is not a Plex server, which `APIClient` cannot ask itself.
    let first: (any FleetServer)?
    private let patience: Duration
    private let state: OSAllocatedUnfairLock<State>

    init(_ posts: [Post], books: [ServerSeat: ServerAddressBook], first: (any FleetServer)? = nil, patience: Duration = ServerFleet.patience) {
        self.posts = posts.sorted { $0.member.seat < $1.member.seat }
        self.first = first
        self.patience = patience
        state = OSAllocatedUnfairLock(initialState: State(books: books))
    }

    /// The servers whose titles stand in the app with those of the first one.
    package var members: [ServerMember] { residents.map(\.member) }

    /// Those and the guests, which only a move asks anything.
    var everyone: [ServerMember] { posts.map(\.member) }

    private var residents: [Post] { posts.filter { !$0.member.isGuest } }

    /// The servers in `roster` beside `home`. A server whose proof is gone stays out until the viewer signs in to it again.
    static func muster(_ roster: ServerRoster = ServerRoster(), home: PlexConnection? = ServerBootstrap.connection()) -> ServerFleet? {
        var books: [ServerSeat: ServerAddressBook] = [:]
        let posts = roster.members.compactMap { member -> Post? in
            guard let token = roster.token(of: member), let address = member.addresses.first else { return nil }
            books[member.seat] = ServerAddressBook(kind: member.kind, baseURL: address, token: token)
            return Post(member: member, server: server(for: member, at: address, token: token, roster: roster))
        }
        let first = home.flatMap(first)
        return posts.isEmpty && first == nil ? nil : ServerFleet(posts, books: books, first: first)
    }

    /// What asks the first server when it is not a Plex server.
    private static func first(_ home: PlexConnection) -> (any FleetServer)? {
        guard home.kind != .plex else { return nil }
        return JellyfinPost(member: home.asMember, token: home.authToken) { address in
            ServerBootstrap.repin(uri: address)
            APIClient.move(to: address, replacing: Set(home.candidateURIs))
        }
    }

    private static func server(for member: ServerMember, at address: URL, token: String, roster: ServerRoster) -> any FleetServer {
        switch member.kind {
        case .plex: return APIClient(baseURL: address, token: token, member: member)
        case .jellyfin, .emby:
            return JellyfinPost(member: member, token: token) { address in
                roster.prefer(address, for: member.seat)
                current?.moved(member.seat, to: ServerAddressBook(kind: member.kind, baseURL: address, token: token))
            }
        }
    }

    /// Where the server in `seat` keeps its files; nil for a server that left.
    package func book(of seat: ServerSeat) -> ServerAddressBook? {
        state.withLock { $0.books[seat] }
    }

    /// The book of the server that `url` is on, by any address it is known at; nil for an address of none that joined.
    func book(at url: URL) -> ServerAddressBook? {
        posts.lazy.map(\.member).filter { $0.addresses.contains { url.isOn($0) } }.first.flatMap { book(of: $0.seat) }
            ?? state.withLock { $0.books.values.first { url.isOn($0.baseURL) } }
    }

    func moved(_ seat: ServerSeat, to book: ServerAddressBook) {
        state.withLock { $0.books[seat] = book }
    }

    /// Hears what the server in `seat` announces until the line ends.
    func listen(
        to seat: ServerSeat, connected: @escaping @Sendable () async -> Void, deliver: @escaping @Sendable (ServerEvent) async -> Void
    ) async -> ServerEventStream.Outcome {
        guard let server = seat == .first ? first : posts.first(where: { $0.member.seat == seat })?.server else { return .refused }
        return await server.listen(connected: connected) { await deliver($0.marked(for: seat)) }
    }

    /// What stands on the watchlists that the servers keep themselves: all but a Plex server, whose viewers have theirs at plex.tv.
    /// A server that does not answer has nothing on it.
    func watchlists() async -> [PlexMetadata] {
        let keepers = (first.map { [(ServerSeat.first, $0)] } ?? []) + residents.filter { $0.member.kind != .plex }.map { ($0.member.seat, $0.server) }
        return await withTaskGroup(of: (ServerSeat, [PlexMetadata]).self) { group in
            for (seat, server) in keepers {
                group.addTask {
                    guard let (data, response) = try? await server.ask(ServerQuestion(.watchlist(start: 0, size: Self.watchlistSize))), response.statusCode == 200,
                          let marked = try? SeatMarking.marked(data, for: seat),
                          let answer = try? JSONDecoder().decode(PlexResponse.self, from: marked) else { return (seat, []) }
                    return (seat, answer.MediaContainer.Metadata ?? [])
                }
            }
            return await group.reduce(into: []) { $0.append($1) }.sorted { $0.0 < $1.0 }.flatMap(\.1)
        }
    }

    /// Puts the title `key` on the watchlist its own server keeps, or takes it off.
    func setListed(_ listed: Bool, _ key: String) async throws {
        let question = ServerQuestion(listed ? .addToWatchlist(guid: key) : .removeFromWatchlist(guid: key))
        let answer = if question.seat == .first, let first { try await first.ask(question) } else { try await ask(question.seat, question) }
        try APIClient.validateStatus(answer.1.statusCode, data: answer.0)
    }

    /// What the server that `question` is about says to it, or the one in `seat`. It is for what no Plex server is asked.
    @discardableResult
    static func say(_ question: ServerQuestion, to seat: ServerSeat? = nil) async throws -> Data {
        guard let fleet = current else { throw APIError.noServerConfigured }
        let seat = seat ?? question.seat
        let answer = if seat == .first, let first = fleet.first { try await first.ask(question) } else { try await fleet.ask(seat, question) }
        try APIClient.validateStatus(answer.1.statusCode, data: answer.0)
        return answer.0
    }

    /// What the person's own server knows of `person`, in the words Plex's catalogue uses.
    static func person(_ person: String) async throws -> Data { try await say(ServerQuestion(path: "/library/people/\(person)")) }

    /// Approves `code` on the first server, for an app the viewer lets in under their own name.
    static func approve(code: String) async throws {
        try await say(ServerQuestion(method: "POST", path: "/quickConnect", query: [URLQueryItem(name: "code", value: code)]), to: .first)
    }

    private static let watchlistSize = 500

    /// The answer to `endpoint` from whichever servers it is about. `first` asks the first server.
    func answer(
        _ endpoint: PlexEndpoint, first: @escaping @Sendable (PlexEndpoint) async throws -> (Data, HTTPURLResponse)
    ) async throws -> (Data, HTTPURLResponse) {
        if let gathering = ServerGathering(endpoint) { return try await gather(gathering, endpoint, first) }
        if case .items(let keys) = endpoint, case let groups = ServerSeat.sorted(keys), groups.count > 1 {
            return try await collect(groups.map { ($0.seat, .items(ratingKeys: $0.ids)) }, first)
        }
        let question = ServerQuestion(endpoint)
        return question.seat == .first ? try await first(endpoint) : try await ask(question.seat, question)
    }

    /// The answer of the server in `seat` and no other.
    func answer(
        _ endpoint: PlexEndpoint, of seat: ServerSeat, first: @escaping @Sendable (PlexEndpoint) async throws -> (Data, HTTPURLResponse)
    ) async throws -> (Data, HTTPURLResponse) {
        seat == .first ? try await first(endpoint) : try await ask(seat, ServerQuestion(endpoint))
    }

    private func ask(_ seat: ServerSeat, _ question: ServerQuestion) async throws -> (Data, HTTPURLResponse) {
        guard let post = posts.first(where: { $0.member.seat == seat }) else { throw APIError.noServerConfigured }
        let (data, response) = try await post.server.ask(question.bare)
        guard (200..<300).contains(response.statusCode) else { return (data, Self.refusal(response)) }
        return (try SeatMarking.marked(data, for: seat), response)
    }

    /// A server that no longer takes the viewer's proof refuses, and only that server: a 401 is the first server's alone to say, since
    /// it signs the viewer out.
    private static func refusal(_ response: HTTPURLResponse) -> HTTPURLResponse {
        guard response.statusCode == 401, let url = response.url else { return response }
        return HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil) ?? response
    }

    /// Titles of several servers, each server's asked of it.
    private func collect(
        _ parts: [(seat: ServerSeat, endpoint: PlexEndpoint)], _ first: @escaping @Sendable (PlexEndpoint) async throws -> (Data, HTTPURLResponse)
    ) async throws -> (Data, HTTPURLResponse) {
        let answers = try await withThrowingTaskGroup(of: (Int, Data, HTTPURLResponse).self) { group in
            for (place, part) in parts.enumerated() {
                group.addTask {
                    let (data, response) = part.seat == .first ? try await first(part.endpoint) : try await self.ask(part.seat, ServerQuestion(part.endpoint))
                    return (place, data, response)
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }.sorted { $0.0 < $1.0 }
        }
        if let refused = answers.first(where: { !(200..<300).contains($0.2.statusCode) }) { return (refused.1, refused.2) }
        return (try ServerGathering.lists("Metadata").together(answers.map(\.1)), answers[0].2)
    }

    private enum Word: Sendable {
        case first(Result<(Data, HTTPURLResponse), any Error>)
        case other(ServerSeat, Data?)
        case tired
    }

    /// Asks every server at once. The answer waits for the first server and then only `patience` longer for the others; without the
    /// first, it is made of what the others said.
    private func gather(
        _ gathering: ServerGathering, _ endpoint: PlexEndpoint, _ first: @escaping @Sendable (PlexEndpoint) async throws -> (Data, HTTPURLResponse)
    ) async throws -> (Data, HTTPURLResponse) {
        let asked = gathering.asked(endpoint)
        let awake = residents.filter { !isResting($0.member.seat) }
        return try await withThrowingTaskGroup(of: Word.self) { group in
            group.addTask {
                do { return .first(.success(try await first(asked))) } catch { return .first(.failure(error)) }
            }
            for post in awake {
                group.addTask { .other(post.member.seat, await self.word(of: post.member.seat, on: asked)) }
            }
            defer { group.cancelAll() }
            var answers: [ServerSeat: Data] = [:]
            var heard: Result<(Data, HTTPURLResponse), any Error>?
            var waiting = Set(awake.map(\.member.seat))
            while let word = try await group.next() {
                switch word {
                case .first(let result):
                    heard = result
                    guard !waiting.isEmpty else { break }
                    group.addTask { [patience] in
                        try? await Task.sleep(for: patience)
                        return .tired
                    }
                case .other(let seat, let data):
                    waiting.remove(seat)
                    answers[seat] = data
                case .tired:
                    waiting.forEach(beginRest)
                    waiting = []
                }
                if heard != nil, waiting.isEmpty { break }
            }
            try Task.checkCancellation()
            return try whole(gathering, heard, answers)
        }
    }

    private func whole(
        _ gathering: ServerGathering, _ heard: Result<(Data, HTTPURLResponse), any Error>?, _ others: [ServerSeat: Data]
    ) throws -> (Data, HTTPURLResponse) {
        var answers = others.sorted { $0.key < $1.key }.map(\.value)
        switch heard {
        case .success(let (data, response)) where (200..<300).contains(response.statusCode):
            answers.insert(data, at: 0)
            return (try gathering.together(answers, name: name(of:)), response)
        case .success(let refusal) where answers.isEmpty: return refusal
        case .failure(let error) where answers.isEmpty: throw error
        default:
            guard !answers.isEmpty, let response = HTTPURLResponse(url: PlexTVHost.clients, statusCode: 200, httpVersion: nil, headerFields: nil) else { throw APIError.noServerConfigured }
            return (try gathering.together(answers, name: name(of:)), response)
        }
    }

    private func name(of seat: ServerSeat) -> String? { posts.first { $0.member.seat == seat }?.member.name }

    /// What a server says to a question for everyone, or nil when it says nothing of use; one that cannot be reached rests.
    private func word(of seat: ServerSeat, on endpoint: PlexEndpoint) async -> Data? {
        do {
            let (data, response) = try await ask(seat, ServerQuestion(endpoint))
            state.withLock { $0.awaySince[seat] = nil }
            return (200..<300).contains(response.statusCode) ? data : nil
        } catch {
            if !Task.isCancelled {
                beginRest(seat)
                MidgarLog.error("Server \(seat.rawValue) left out of \(endpoint.path): \(error.localizedDescription)", category: .networking)
            }
            return nil
        }
    }

    private func beginRest(_ seat: ServerSeat) {
        state.withLock { $0.awaySince[seat] = Date() }
    }

    private func isResting(_ seat: ServerSeat) -> Bool {
        state.withLock { $0.awaySince[seat].map { Date().timeIntervalSince($0) < Self.rest } ?? false }
    }

    /// Whether the server in `seat` was left out of the last answers.
    package func isAway(_ seat: ServerSeat) -> Bool { isResting(seat) }
}

private extension URL {
    /// Whether this is an address on the server at `root`.
    func isOn(_ root: URL) -> Bool {
        guard scheme?.lowercased() == root.scheme?.lowercased(), host?.lowercased() == root.host?.lowercased(), port == root.port else { return false }
        let base = root.path.hasSuffix("/") ? String(root.path.dropLast()) : root.path
        return base.isEmpty || path == base || path.hasPrefix(base + "/")
    }
}
