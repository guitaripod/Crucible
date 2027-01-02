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
    /// The viewer turned out to run a server, or not to. A page opened before plex.tv had answered draws its rows again.
    package static let changed = Notification.Name("crucible.serverOwnershipChanged")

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
        if !connection.plexTVToken.isEmpty { await refresh(token: connection.plexTVToken, machineIdentifier: connection.machineIdentifier) }
        for account in await accounts(beside: connection, api: api) { await ask(about: account) }
    }

    /// Whether the server is the viewer's now. One with accounts of its own is asked again, since the viewer may have signed in to it as
    /// somebody else; plex.tv only when it has not said so yet.
    static func learn(_ machineIdentifier: String, api: APIClient) async -> Bool {
        guard let connection = ServerBootstrap.connection() else { return isOwner(machineIdentifier: machineIdentifier) }
        if let account = await accounts(beside: connection, api: api).first(where: { $0.server == machineIdentifier }) {
            await ask(about: account)
        } else if stored()[machineIdentifier] == nil {
            await refresh(connection, api: api)
        }
        return isOwner(machineIdentifier: machineIdentifier)
    }

    private struct Account {
        let server: String
        let user: String
        let book: ServerAddressBook
    }

    /// The viewer's accounts on the servers that have accounts of their own.
    private static func accounts(beside connection: PlexConnection, api: APIClient) async -> [Account] {
        var accounts = (ServerFleet.current?.everyone ?? []).compactMap { member in
            ServerFleet.current?.book(of: member.seat).flatMap { book in member.userID.map { Account(server: member.id, user: $0, book: book) } }
        }
        if connection.kind != .plex, let user = connection.userID {
            accounts.append(Account(server: connection.machineIdentifier, user: user, book: await api.addresses))
        }
        return accounts
    }

    private static func ask(about account: Account) async {
        guard let there = try? await JellyfinAccount.read(account.user, at: account.book) else { return }
        remember([account.server: there.isOwner])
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
        let before = stored()
        let now = before.merging(owned) { $1 }
        UserDefaults.standard.set(now, forKey: storageKey)
        if now != before { NotificationCenter.default.post(name: changed, object: nil) }
    }

    #if DEBUG
    package static func setForTesting(_ owned: Bool, machineIdentifier: String) { remember([machineIdentifier: owned]) }
    #endif

    private static func stored() -> [String: Bool] {
        UserDefaults.standard.dictionary(forKey: storageKey) as? [String: Bool] ?? [:]
    }
}
