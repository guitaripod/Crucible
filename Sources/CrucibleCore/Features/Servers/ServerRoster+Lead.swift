import Foundation

/// Another server became the one the app opens with: what was called `2~42` is `42` from then on, and `42` is what its own server is
/// seated as now. Whatever is kept on the device by the names of titles is renamed by it.
package struct SeatChange: Equatable, Sendable {
    /// Where the server sat that is the first now.
    let risen: ServerSeat
    /// Where the server sits that was the first.
    let fallen: ServerSeat

    /// What the title `id` is called now.
    package func id(_ id: String) -> String { seat(of: id).map { $0.marked(id: ServerSeat.bare(id)) } ?? id }

    package func path(_ path: String) -> String { seat(of: path).map { $0.marked(path: ServerSeat.bare(path)) } ?? path }

    private func seat(of name: String) -> ServerSeat? {
        switch ServerSeat.of(name) {
        case .first: fallen
        case risen: .first
        default: nil
        }
    }
}

extension ServerRoster {
    /// Makes the server in `seat` the one the app opens with. The one that was takes the place beside it that this one had, a guest's
    /// if it was one. Nil when nothing came of it.
    package func lead(_ seat: ServerSeat) -> SeatChange? {
        guard let first = ServerBootstrap.connection(), let member = members.first(where: { $0.seat == seat }), let token = token(of: member),
              let address = member.addresses.first, member.kind == .plex || member.userID != nil else { return nil }
        let viewer = PlexAccountName.stored
        if member.kind == .plex {
            leadPlex(member, at: address, token: token)
        } else {
            ServerBootstrap.saveServer(
                member.kind, uri: address, name: member.name, id: member.id, candidates: member.addresses, userID: member.userID ?? "", token: token
            )
            UserDefaults.standard.set(member.userName, forKey: PlexAccountName.defaultsKey)
        }
        leave(seat)
        let fallen = join(
            kind: first.kind, id: first.machineIdentifier, name: first.serverName, addresses: first.candidateURIs, userID: first.userID,
            userName: first.kind == .plex ? nil : viewer, token: first.authToken, asGuest: member.isGuest
        )
        ServerFleet.disband()
        return fallen.map { SeatChange(risen: seat, fallen: $0.seat) }
    }

    /// A Plex server takes the account's own token, or the one it gave to whoever it was shared with. The Home profile that was
    /// watching had a token for the other server only.
    private func leadPlex(_ member: ServerMember, at address: URL, token: String) {
        let account = ServerBootstrap.accountToken ?? token
        HomeProfiles.forgetProfile()
        ServerBootstrap.saveToken(account)
        ServerBootstrap.saveServer(
            uri: address, name: member.name, machineIdentifier: member.id, candidates: member.addresses, sharedToken: token == account ? nil : token
        )
        UserDefaults.standard.removeObject(forKey: PlexAccountName.defaultsKey)
        Task { await PlexAccountName.refresh(token: account) }
    }
}
