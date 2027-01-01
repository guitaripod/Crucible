import Foundation

/// Something only a server's owner may do from Crucible. `crucibleServer` is all that a Crucible Server beside the media server does.
package enum OwnerTool: CaseIterable, Sendable {
    case scan, refresh, match, edit, artwork, versions, cleanUp, delete, stopStream
    case analyze, unmatch, showSettings, emptyTrash, forget, dashboard, crucibleServer

    /// What a server of each kind can be asked for. What Jellyfin and Emby have nothing like stays off their menus.
    package static func offered(by kind: ServerKind) -> Set<OwnerTool> {
        switch kind {
        case .plex: Set(allCases)
        case .jellyfin, .emby: [.scan, .refresh, .match, .edit, .artwork, .versions, .cleanUp, .delete, .stopStream]
        }
    }
}

/// Whether the signed-in account owns a server. Only the owner may scan, match, edit, delete or stop someone's stream, so those
/// tools stay hidden for everyone else. Remembered per server and refreshed after each launch.
@MainActor
package enum ServerOwnership {
    private static let storageKey = "serverOwnership.v1"

    /// What the viewer may do to `name`, a title, a library or a stream, on the server it is on: what that server can be asked for when
    /// it is theirs, else nothing.
    package static func tools(on name: String = "") -> Set<OwnerTool> {
        let seat = ServerSeat.of(name)
        guard seat != .first else { return isOwner() ? OwnerTool.offered(by: .ofFirst) : [] }
        guard let member = ServerFleet.member(at: seat), isOwner(machineIdentifier: member.id) else { return [] }
        return OwnerTool.offered(by: member.kind).subtracting([.crucibleServer, .dashboard])
    }

    package static func allows(_ tool: OwnerTool, on name: String = "") -> Bool { tools(on: name).contains(tool) }

    /// Whether the first server is the viewer's. A Home profile other than the owner's never gets the owner's tools, whatever the
    /// server says about the account.
    package static func isOwner(machineIdentifier: String? = ServerBootstrap.savedMachineIdentifier) -> Bool {
        guard let machineIdentifier, HomeProfiles.active?.isAdmin ?? true else { return false }
        return stored()[machineIdentifier] ?? false
    }

    /// Asks who may say, and remembers which servers the viewer runs: plex.tv for the account's Plex servers, any other server about
    /// the viewer's account on it.
    package static func refresh(_ connection: PlexConnection, api: APIClient) async {
        let members = ServerFleet.current?.everyone ?? []
        var accounts = members.compactMap { member in
            ServerFleet.current?.book(of: member.seat).flatMap { book in member.userID.map { (server: member.id, user: $0, book: book) } }
        }
        if connection.kind != .plex, let user = connection.userID {
            accounts.append((server: connection.machineIdentifier, user: user, book: await api.addresses))
        }
        if !connection.plexTVToken.isEmpty { await refresh(token: connection.plexTVToken, machineIdentifier: connection.machineIdentifier) }
        for account in accounts {
            guard let there = try? await JellyfinAccount.read(account.user, at: account.book) else { continue }
            remember([account.server: there.isOwner])
        }
    }

    /// Whether the server is the viewer's, asked now if nobody has said so yet, as of a server that only just joined.
    static func learn(_ machineIdentifier: String, api: APIClient) async -> Bool {
        if stored()[machineIdentifier] == nil, let connection = ServerBootstrap.connection() { await refresh(connection, api: api) }
        return isOwner(machineIdentifier: machineIdentifier)
    }

    /// Asks plex.tv which servers the account owns, remembers all of them and answers for `machineIdentifier`.
    @discardableResult
    package static func refresh(token: String, machineIdentifier: String) async -> Bool {
        if let resources: [PlexResource] = try? await APIClient.plexTVRequest(.resources, token: token) {
            remember(Dictionary(resources.map { ($0.clientIdentifier, $0.owned ?? false) }) { $0 || $1 })
        }
        return isOwner(machineIdentifier: machineIdentifier)
    }

    private static func remember(_ owned: [String: Bool]) {
        UserDefaults.standard.set(stored().merging(owned) { $1 }, forKey: storageKey)
    }

    #if DEBUG
    package static func setForTesting(_ owned: Bool, machineIdentifier: String) { remember([machineIdentifier: owned]) }
    #endif

    private static func stored() -> [String: Bool] {
        UserDefaults.standard.dictionary(forKey: storageKey) as? [String: Bool] ?? [:]
    }
}
