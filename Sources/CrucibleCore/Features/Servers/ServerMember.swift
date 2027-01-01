import Foundation

/// A server beside the first one, which stays where `ServerBootstrap` keeps it.
package struct ServerMember: Codable, Hashable, Identifiable, Sendable {
    package let seat: ServerSeat
    package let kind: ServerKind
    /// What the server calls itself among all servers.
    package let id: String
    package var name: String
    /// Every way to reach the server, the one that worked last first.
    package var addresses: [URL]
    /// The viewer's account on the server, where the server has accounts of its own.
    package var userID: String?

    package init(seat: ServerSeat, kind: ServerKind, id: String, name: String, addresses: [URL], userID: String? = nil) {
        self.seat = seat
        self.kind = kind
        self.id = id
        self.name = name
        self.addresses = addresses
        self.userID = userID
    }

    /// The likeliest other address where this very server answers, for when the one in use went silent.
    func otherAddress(than used: URL) async -> URL? { await answering(at: addresses.filter { $0 != used }) }

    /// Where this very server answers now, the likeliest first. Whoever else answers there is never shown what it takes as proof.
    package func answering() async -> URL? { await answering(at: addresses) }

    private func answering(at addresses: [URL]) async -> URL? {
        let (id, kind) = (id, kind)
        return await withTaskGroup(of: (Int, Bool).self) { group in
            for (place, address) in addresses.enumerated() {
                group.addTask { (place, await ServerGreeting.from(address, as: [kind], timeout: 5)?.id == id) }
            }
            return await group.reduce(into: [Int]()) { if $1.1 { $0.append($1.0) } }.min().map { addresses[$0] }
        }
    }
}

extension PlexConnection {
    /// The first server as one among the others.
    var asMember: ServerMember {
        ServerMember(seat: .first, kind: kind, id: machineIdentifier, name: serverName, addresses: candidateURIs.isEmpty ? [serverURI] : candidateURIs, userID: userID)
    }
}

/// Keeps the servers beside the first one: what they are in the settings, what they take as proof in the Keychain.
package struct ServerRoster: Sendable {
    private struct Saved: Codable {
        var members: [ServerMember] = []
        var lastSeat = ServerSeat.first
    }

    private static let key = "joinedServers"
    private let defaults: @Sendable () -> UserDefaults

    package init(defaults: @escaping @Sendable () -> UserDefaults = { .standard }) {
        self.defaults = defaults
    }

    package var members: [ServerMember] { saved.members }

    package func token(of member: ServerMember) -> String? { KeychainHelper.load(key: Self.tokenKey(member.seat)) }

    /// Seats a server. One already here keeps its seat and takes the new name, ways and proof; a new one gets a seat nobody had, so
    /// nothing kept of a server that left is ever taken for its own. Nil when every seat was given.
    @discardableResult
    package func join(kind: ServerKind, id: String, name: String, addresses: [URL], userID: String?, token: String) -> ServerMember? {
        var saved = saved
        let known = saved.members.firstIndex { $0.kind == kind && $0.id == id }
        let seat = known.map { saved.members[$0].seat } ?? ServerSeat(rawValue: saved.lastSeat.rawValue + 1)
        guard seat <= .last, !addresses.isEmpty else { return nil }
        let member = ServerMember(seat: seat, kind: kind, id: id, name: name, addresses: addresses, userID: userID)
        if let known { saved.members[known] = member } else { saved.members.append(member) }
        saved.lastSeat = max(saved.lastSeat, seat)
        KeychainHelper.save(key: Self.tokenKey(seat), value: token)
        save(saved)
        return member
    }

    /// Puts the address that answered first.
    package func prefer(_ address: URL, for seat: ServerSeat) {
        var saved = saved
        guard let place = saved.members.firstIndex(where: { $0.seat == seat }), saved.members[place].addresses.first != address else { return }
        saved.members[place].addresses = ServerBootstrap.orderedRoutes(primary: address, others: saved.members[place].addresses)
        save(saved)
    }

    package func leave(_ seat: ServerSeat) {
        var saved = saved
        saved.members.removeAll { $0.seat == seat }
        KeychainHelper.delete(key: Self.tokenKey(seat))
        save(saved)
    }

    /// A sign-out: every server leaves, and their seats stay given.
    package func clear() {
        members.forEach { leave($0.seat) }
    }

    private static func tokenKey(_ seat: ServerSeat) -> String { "joined_server_token_\(seat.rawValue)" }

    private var saved: Saved {
        defaults().data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
    }

    private func save(_ saved: Saved) {
        defaults().set(try? JSONEncoder().encode(saved), forKey: Self.key)
    }
}
