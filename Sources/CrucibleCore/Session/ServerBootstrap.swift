import Foundation

/// The server the app opens with, whatever software it runs.
package struct PlexConnection: Sendable {
    package let kind: ServerKind
    package let serverURI: URL
    package let serverName: String
    package let machineIdentifier: String
    /// The token the server takes: the account's, the one a shared server gave it, or the Plex Home profile's while one is watching.
    package let authToken: String
    /// The token plex.tv takes for the same viewer (server list, ownership, watchlist), which for a Home profile and on a shared server is not the server's. Empty without a Plex account.
    package let plexTVToken: String
    /// The viewer's account on a server that has accounts of its own.
    package let userID: String?
    package let clientIdentifier: String
    /// Every advertised/manual route to this server, best-first. Used to self-heal when the
    /// pinned `serverURI` stops working (stale plex.direct cert, moved network, dead relay).
    package let candidateURIs: [URL]

    package init(
        kind: ServerKind = .plex,
        serverURI: URL,
        serverName: String,
        machineIdentifier: String,
        authToken: String,
        plexTVToken: String? = nil,
        userID: String? = nil,
        clientIdentifier: String,
        candidateURIs: [URL]? = nil
    ) {
        self.kind = kind
        self.serverURI = serverURI
        self.serverName = serverName
        self.machineIdentifier = machineIdentifier
        self.authToken = authToken
        self.plexTVToken = plexTVToken ?? (kind == .plex ? authToken : "")
        self.userID = userID
        self.clientIdentifier = clientIdentifier
        self.candidateURIs = candidateURIs ?? [serverURI]
    }

    /// The same server and viewer, reached at `serverURI`.
    func reached(at serverURI: URL, candidateURIs: [URL], authToken: String? = nil) -> PlexConnection {
        PlexConnection(
            kind: kind, serverURI: serverURI, serverName: serverName, machineIdentifier: machineIdentifier, authToken: authToken ?? self.authToken,
            plexTVToken: plexTVToken, userID: userID, clientIdentifier: clientIdentifier, candidateURIs: candidateURIs
        )
    }
}

package enum ServerBootstrap {
    private static let serverURIKey = "plex_server_uri"
    private static let serverNameKey = "plex_server_name"
    private static let machineIdKey = "plex_machine_id"
    private static let authTokenKey = "plex_auth_token"
    private static let sharedTokenKey = "plex_shared_server_token"
    private static let candidateURIsKey = "plex_candidate_uris"
    private static let kindKey = "first_server_kind"
    private static let userKey = "first_server_user"
    private static let ownTokenKey = "first_server_token"

    /// The software of the saved server, without reading the Keychain.
    package static var kind: ServerKind {
        UserDefaults.standard.string(forKey: kindKey).flatMap(ServerKind.init) ?? .plex
    }

    /// The machine identifier of the saved server, without reading the Keychain.
    package static var savedMachineIdentifier: String? {
        UserDefaults.standard.string(forKey: machineIdKey)
    }

    package static func connection() -> PlexConnection? {
        let kind = kind
        guard let token = KeychainHelper.load(key: kind == .plex ? authTokenKey : ownTokenKey),
              let uriString = UserDefaults.standard.string(forKey: serverURIKey),
              let uri = URL(string: uriString),
              let machineId = UserDefaults.standard.string(forKey: machineIdKey)
        else { return nil }
        let name = UserDefaults.standard.string(forKey: serverNameKey) ?? String(localized: "Media Server")
        let candidates = UserDefaults.standard.stringArray(forKey: candidateURIsKey)?
            .compactMap(URL.init(string:)) ?? []
        let ordered = orderedRoutes(primary: uri, others: candidates)
        guard kind == .plex else {
            return PlexConnection(
                kind: kind, serverURI: uri, serverName: name, machineIdentifier: machineId, authToken: token, plexTVToken: plexTVToken,
                userID: UserDefaults.standard.string(forKey: userKey), clientIdentifier: PlexHeaders.clientIdentifier, candidateURIs: ordered
            )
        }
        return PlexConnection(
            serverURI: uri,
            serverName: name,
            machineIdentifier: machineId,
            authToken: HomeProfiles.activeServerToken ?? KeychainHelper.load(key: sharedTokenKey) ?? token,
            plexTVToken: HomeProfiles.activePlexTVToken ?? token,
            clientIdentifier: PlexHeaders.clientIdentifier,
            candidateURIs: ordered
        )
    }

    /// The first server when it is a Plex server, for what works only beside one.
    static var plexConnection: PlexConnection? { kind == .plex ? connection() : nil }

    /// The signed-in account's own token, whichever Home profile is watching: the one that lists and switches profiles.
    package static var accountToken: String? {
        KeychainHelper.load(key: authTokenKey)
    }

    /// The plex.tv token of whoever is watching: the Home profile's while one is, otherwise the account's.
    package static var plexTVToken: String? {
        HomeProfiles.activePlexTVToken ?? accountToken
    }

    /// What to show plex.tv for whoever is watching: `serverToken` while a Plex server takes the account's own, and nothing at all for
    /// a server of another kind, whose token is no business of plex.tv's.
    package static func plexTVToken(or serverToken: String) -> String {
        plexTVToken ?? (kind == .plex ? serverToken : "")
    }

    static var isAuthenticated: Bool {
        KeychainHelper.load(key: kind == .plex ? authTokenKey : ownTokenKey) != nil
    }

    static var machineIdentifier: String? {
        UserDefaults.standard.string(forKey: machineIdKey)
    }

    /// Keeps the account's token. What a shared server gave another sign-in is of no use to this one.
    package static func saveToken(_ token: String) {
        if token != accountToken { saveSharedToken(nil) }
        KeychainHelper.save(key: authTokenKey, value: token)
    }

    /// Keeps the token a shared server takes from this account, or forgets it for a server that takes the account's own.
    static func saveSharedToken(_ token: String?) {
        if let token {
            KeychainHelper.save(key: sharedTokenKey, value: token)
        } else {
            KeychainHelper.delete(key: sharedTokenKey)
        }
    }

    /// Makes this the server to connect to. `sharedToken` is the token a server somebody shared takes.
    package static func saveServer(uri: URL, name: String, machineIdentifier: String, candidates: [URL] = [], sharedToken: String? = nil) {
        saveSharedToken(sharedToken)
        forgetKind()
        saveAddress(uri, name, machineIdentifier, candidates)
    }

    /// Makes a server with accounts of its own the one to open with.
    package static func saveServer(_ kind: ServerKind, uri: URL, name: String, id: String, candidates: [URL] = [], userID: String, token: String) {
        saveSharedToken(nil)
        HomeProfiles.forgetProfile()
        KeychainHelper.save(key: ownTokenKey, value: token)
        UserDefaults.standard.set(kind.rawValue, forKey: kindKey)
        UserDefaults.standard.set(userID, forKey: userKey)
        saveAddress(uri, name, id, candidates)
    }

    private static func forgetKind() {
        KeychainHelper.delete(key: ownTokenKey)
        UserDefaults.standard.removeObject(forKey: kindKey)
        UserDefaults.standard.removeObject(forKey: userKey)
    }

    /// A server that stood beside the first one leaves its seat when it becomes the first itself.
    private static func saveAddress(_ uri: URL, _ name: String, _ machineIdentifier: String, _ candidates: [URL]) {
        defer { ServerFleet.disband() }
        ServerRoster().members.filter { $0.id == machineIdentifier }.forEach { ServerRoster().leave($0.seat) }
        UserDefaults.standard.set(uri.absoluteString, forKey: serverURIKey)
        UserDefaults.standard.set(name, forKey: serverNameKey)
        UserDefaults.standard.set(machineIdentifier, forKey: machineIdKey)
        UserDefaults.standard.set(orderedRoutes(primary: uri, others: candidates).map(\.absoluteString), forKey: candidateURIsKey)
    }

    package static func clear() {
        KeychainHelper.delete(key: authTokenKey)
        saveSharedToken(nil)
        forgetKind()
        ServerRoster().clear()
        HomeProfiles.forgetAll()
        UserDefaults.standard.removeObject(forKey: serverURIKey)
        UserDefaults.standard.removeObject(forKey: serverNameKey)
        UserDefaults.standard.removeObject(forKey: machineIdKey)
        UserDefaults.standard.removeObject(forKey: candidateURIsKey)
        UserDefaults.standard.removeObject(forKey: PlexAccountName.defaultsKey)
        ServerFleet.disband()
    }

    /// The pinned route first, then every other route once, in the order given.
    static func orderedRoutes(primary: URL, others: [URL]) -> [URL] {
        var seen: Set<URL> = [primary]
        return [primary] + others.filter { seen.insert($0).inserted }
    }

    /// Keeps `routes` as the server's known routes, best-first after the pinned one, as found again on plex.tv and the tailnet.
    static func updateCandidates(_ routes: [URL]) {
        guard let pinned = UserDefaults.standard.string(forKey: serverURIKey).flatMap(URL.init(string:)) else { return }
        UserDefaults.standard.set(orderedRoutes(primary: pinned, others: routes).map(\.absoluteString), forKey: candidateURIsKey)
    }

    /// Rewrites the pinned URI after a successful failover, keeping the full candidate list.
    static func repin(uri: URL) {
        guard var candidates = UserDefaults.standard.stringArray(forKey: candidateURIsKey)?.compactMap(URL.init(string:)) else {
            saveServer(uri: uri, name: UserDefaults.standard.string(forKey: serverNameKey) ?? "Media Server", machineIdentifier: UserDefaults.standard.string(forKey: machineIdKey) ?? "", sharedToken: KeychainHelper.load(key: sharedTokenKey))
            return
        }
        UserDefaults.standard.set(uri.absoluteString, forKey: serverURIKey)
        UserDefaults.standard.set(orderedRoutes(primary: uri, others: candidates).map(\.absoluteString), forKey: candidateURIsKey)
    }
}
