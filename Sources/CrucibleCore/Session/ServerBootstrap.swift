import Foundation

package struct PlexConnection: Sendable {
    package let serverURI: URL
    package let serverName: String
    package let machineIdentifier: String
    /// The token the server takes: the account's, the one a shared server gave it, or the Plex Home profile's while one is watching.
    package let authToken: String
    /// The token plex.tv takes for the same viewer (server list, ownership, watchlist), which for a Home profile and on a shared server is not the server's.
    package let plexTVToken: String
    package let clientIdentifier: String
    /// Every advertised/manual route to this server, best-first. Used to self-heal when the
    /// pinned `serverURI` stops working (stale plex.direct cert, moved network, dead relay).
    package let candidateURIs: [URL]

    package init(
        serverURI: URL,
        serverName: String,
        machineIdentifier: String,
        authToken: String,
        plexTVToken: String? = nil,
        clientIdentifier: String,
        candidateURIs: [URL]? = nil
    ) {
        self.serverURI = serverURI
        self.serverName = serverName
        self.machineIdentifier = machineIdentifier
        self.authToken = authToken
        self.plexTVToken = plexTVToken ?? authToken
        self.clientIdentifier = clientIdentifier
        self.candidateURIs = candidateURIs ?? [serverURI]
    }
}

package enum ServerBootstrap {
    private static let serverURIKey = "plex_server_uri"
    private static let serverNameKey = "plex_server_name"
    private static let machineIdKey = "plex_machine_id"
    private static let authTokenKey = "plex_auth_token"
    private static let sharedTokenKey = "plex_shared_server_token"
    private static let candidateURIsKey = "plex_candidate_uris"

    /// The machine identifier of the saved server, without reading the Keychain.
    package static var savedMachineIdentifier: String? {
        UserDefaults.standard.string(forKey: machineIdKey)
    }

    package static func connection() -> PlexConnection? {
        guard let token = KeychainHelper.load(key: authTokenKey),
              let uriString = UserDefaults.standard.string(forKey: serverURIKey),
              let uri = URL(string: uriString),
              let machineId = UserDefaults.standard.string(forKey: machineIdKey)
        else { return nil }
        let name = UserDefaults.standard.string(forKey: serverNameKey) ?? String(localized: "Plex Server")
        let candidates = UserDefaults.standard.stringArray(forKey: candidateURIsKey)?
            .compactMap(URL.init(string:)) ?? []
        let ordered = orderedRoutes(primary: uri, others: candidates)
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

    /// The signed-in account's own token, whichever Home profile is watching: the one that lists and switches profiles.
    package static var accountToken: String? {
        KeychainHelper.load(key: authTokenKey)
    }

    /// The plex.tv token of whoever is watching: the Home profile's while one is, otherwise the account's.
    package static var plexTVToken: String? {
        HomeProfiles.activePlexTVToken ?? accountToken
    }

    static var isAuthenticated: Bool {
        KeychainHelper.load(key: authTokenKey) != nil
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
        UserDefaults.standard.set(uri.absoluteString, forKey: serverURIKey)
        UserDefaults.standard.set(name, forKey: serverNameKey)
        UserDefaults.standard.set(machineIdentifier, forKey: machineIdKey)
        UserDefaults.standard.set(orderedRoutes(primary: uri, others: candidates).map(\.absoluteString), forKey: candidateURIsKey)
    }

    package static func clear() {
        KeychainHelper.delete(key: authTokenKey)
        saveSharedToken(nil)
        HomeProfiles.forgetAll()
        UserDefaults.standard.removeObject(forKey: serverURIKey)
        UserDefaults.standard.removeObject(forKey: serverNameKey)
        UserDefaults.standard.removeObject(forKey: machineIdKey)
        UserDefaults.standard.removeObject(forKey: candidateURIsKey)
        UserDefaults.standard.removeObject(forKey: PlexAccountName.defaultsKey)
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
            saveServer(uri: uri, name: UserDefaults.standard.string(forKey: serverNameKey) ?? "Plex Server", machineIdentifier: UserDefaults.standard.string(forKey: machineIdKey) ?? "", sharedToken: KeychainHelper.load(key: sharedTokenKey))
            return
        }
        UserDefaults.standard.set(uri.absoluteString, forKey: serverURIKey)
        UserDefaults.standard.set(orderedRoutes(primary: uri, others: candidates).map(\.absoluteString), forKey: candidateURIsKey)
    }
}
