import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import MidgarCore

/// The way into a server with accounts of its own: who lives there, and the two ways to sign in, a password and a code approved on
/// a device that is signed in already.
///
/// ```swift
/// guard case .open(let door) = await ServerDoor.find("jellyfin.example.com") else { return }
/// let pass = try await door.enter(name: "Ada", password: "…")
/// let connection = pass.becomeFirst()
/// ```
package struct ServerDoor: Sendable {
    package enum Finding: Sendable {
        case open(ServerDoor)
        /// A Plex server, whose way in is plex.tv's.
        case plex(URL)
        case nobody
        case notAnAddress
    }

    package enum Refusal: Error, Equatable, Sendable {
        case wrongPassword, notAllowed, unreachable
    }

    package enum Code: Equatable, Sendable {
        case waiting(String)
        case approved(ServerPass)
        case expired
    }

    typealias Transport = JellyfinServer.Transport

    private static let codeInterval: Duration = .seconds(2)

    package let server: ServerGreeting
    package let address: URL
    private let transport: Transport

    init(server: ServerGreeting, address: URL, transport: @escaping Transport = ServerDoor.live) {
        self.server = server
        self.address = address
        self.transport = transport
    }

    package var name: String { server.name ?? address.host ?? server.kind.name }

    private static let live: Transport = { request in
        let (data, response) = try await APIClient.send(request)
        return (data, response.statusCode)
    }

    /// Whoever answers at what the viewer typed. Every way it can be read is tried at once and the likeliest that answers is taken.
    package static func find(_ text: String) async -> Finding {
        let ways = ServerWays.of(text)
        guard !ways.isEmpty else { return .notAnAddress }
        let answers = await withTaskGroup(of: (Int, ServerGreeting?).self) { group in
            for (place, way) in ways.enumerated() {
                group.addTask { (place, await ServerGreeting.from(way.url, as: way.kinds, timeout: 6)) }
            }
            return await group.reduce(into: [Int: ServerGreeting]()) { $0[$1.0] = $1.1 }
        }
        guard let first = answers.min(by: { $0.key < $1.key }) else { return .nobody }
        let url = ways[first.key].url
        return first.value.kind == .plex ? .plex(url) : .open(ServerDoor(server: first.value, address: url))
    }

    /// The accounts the server shows to everyone, for a viewer to pick theirs; none where its owner hides them.
    package func accounts() async -> [JellyfinAccount] {
        (try? await ask([JellyfinAccount].self, "GET", "/Users/Public")) ?? []
    }

    package func enter(name: String, password: String) async throws -> ServerPass {
        try await pass("/Users/AuthenticateByName", ["Username": name, "Pw": password])
    }

    /// A code to approve where the viewer is signed in already, and what becomes of it. Ends at once, without a word, on a server that
    /// takes none.
    package func code() -> AsyncStream<Code> {
        AsyncStream { continuation in
            let task = Task {
                await wait(continuation)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private struct Asked: Decodable {
        let secret: String
        let code: String
        let authenticated: Bool
    }

    private func wait(_ continuation: AsyncStream<Code>.Continuation) async {
        guard server.kind == .jellyfin, (try? await ask(Bool.self, "GET", "/QuickConnect/Enabled")) == true,
              let asked = try? await ask(Asked.self, "POST", "/QuickConnect/Initiate") else { return }
        continuation.yield(.waiting(asked.code))
        while true {
            guard (try? await Task.sleep(for: Self.codeInterval)) != nil else { return }
            do {
                guard try await ask(Asked.self, "GET", "/QuickConnect/Connect", ["secret": asked.secret]).authenticated else { continue }
                continuation.yield(.approved(try await pass("/Users/AuthenticateWithQuickConnect", ["Secret": asked.secret])))
                return
            } catch Refusal.unreachable {
                continue
            } catch {
                guard !Task.isCancelled else { return }
                continuation.yield(.expired)
                return
            }
        }
    }

    private struct Entry: Decodable {
        let user: JellyfinAccount
        let accessToken: String
    }

    private func pass(_ path: String, _ body: [String: String]) async throws -> ServerPass {
        let entry = try await ask(Entry.self, "POST", path, body: body)
        return ServerPass(server: server, name: name, address: address, account: entry.user, token: entry.accessToken)
    }

    private func ask<T: Decodable>(_ type: T.Type, _ method: String, _ path: String, _ query: [String: String] = [:], body: [String: String]? = nil) async throws -> T {
        let server = JellyfinServer(kind: server.kind, address: address, token: nil, userID: "", deviceID: PlexHeaders.clientIdentifier, transport: transport)
        do {
            return try JellyfinServer.read(type, from: try await server.send(method, path, query, body: body))
        } catch JellyfinServer.Failure.status(let status) {
            throw status == 401 ? Refusal.wrongPassword : (500...599).contains(status) ? .unreachable : .notAllowed
        } catch {
            MidgarLog.error("\(path) at \(address.host ?? "") failed: \(error.localizedDescription)", category: .networking)
            throw Refusal.unreachable
        }
    }
}

/// What a viewer holds after signing in: the server, their account on it and the proof.
package struct ServerPass: Sendable, Equatable {
    package let server: ServerGreeting
    package let name: String
    package let address: URL
    package let account: JellyfinAccount
    let token: String

    /// Makes the server the one the app opens with.
    package func becomeFirst() -> PlexConnection? {
        ServerBootstrap.saveServer(server.kind, uri: address, name: name, id: server.id, userID: account.id, token: token)
        UserDefaults.standard.set(account.name, forKey: PlexAccountName.defaultsKey)
        return ServerBootstrap.connection()
    }

    /// Seats the server beside the ones already here. The server the app opens with only takes the new proof.
    @discardableResult
    package func join(_ roster: ServerRoster = ServerRoster(), asGuest: Bool = false) -> Bool {
        defer { ServerFleet.disband() }
        if let first = ServerBootstrap.connection(), first.kind != .plex, first.machineIdentifier == server.id { return becomeFirst() != nil }
        return roster.join(kind: server.kind, id: server.id, name: name, addresses: [address], userID: account.id, userName: account.name, token: token, asGuest: asGuest) != nil
    }
}

#if DEBUG
extension ServerPass {
    /// What a launch brings in `CRUCIBLE_SERVER` to open with a real Jellyfin or Emby server and nobody there to type a password: the
    /// kind, the server's id, its address, the viewer's id and name and the proof, with `|` between.
    package static func staged(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> ServerPass? {
        let parts = environment["CRUCIBLE_SERVER"]?.split(separator: "|", omittingEmptySubsequences: false).map(String.init) ?? []
        guard parts.count == 6, let kind = ServerKind(rawValue: parts[0]), kind != .plex, let address = URL(string: parts[2]) else { return nil }
        let server = ServerGreeting(kind: kind, id: parts[1], name: kind.name, version: nil)
        return ServerPass(server: server, name: kind.name, address: address, account: JellyfinAccount(id: parts[3], name: parts[4]), token: parts[5])
    }
}
#endif
