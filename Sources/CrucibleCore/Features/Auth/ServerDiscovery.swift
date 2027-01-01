import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The network and storage calls server discovery makes, injectable so the rules around them are
/// testable. `live` is the real thing.
package struct ServerDiscoveryEnvironment: Sendable {
    package var resources: @Sendable (_ token: String) async throws -> [PlexResource]
    package var probe: @Sendable (_ url: URL, _ token: String) async -> Bool
    package var firstReachable: @Sendable (_ urls: [URL], _ token: String) async -> URL?
    package var machineIdentifier: @Sendable (_ url: URL, _ token: String) async -> String?
    package var measure: @Sendable (_ url: URL, _ token: String) async -> Int?
    package var save: @Sendable (_ uri: URL, _ name: String, _ machineIdentifier: String, _ candidates: [URL], _ sharedToken: String?) -> PlexConnection?
    package var isOnTailnet: @Sendable () -> Bool
    package var tailnetRoutes: @Sendable (_ targets: [TailnetTarget]) async -> [String: [URL]]
    /// The Plex servers that answer on the local network (`PlexGDM`).
    package var localServers: @Sendable () async -> [PlexGDM.Server]

    package init(
        resources: @escaping @Sendable (String) async throws -> [PlexResource],
        probe: @escaping @Sendable (URL, String) async -> Bool,
        firstReachable: @escaping @Sendable ([URL], String) async -> URL?,
        machineIdentifier: @escaping @Sendable (URL, String) async -> String?,
        measure: @escaping @Sendable (URL, String) async -> Int?,
        save: @escaping @Sendable (URL, String, String, [URL], String?) -> PlexConnection?,
        isOnTailnet: @escaping @Sendable () -> Bool = { false },
        tailnetRoutes: @escaping @Sendable ([TailnetTarget]) async -> [String: [URL]] = { _ in [:] },
        localServers: @escaping @Sendable () async -> [PlexGDM.Server] = { [] }
    ) {
        self.resources = resources
        self.probe = probe
        self.firstReachable = firstReachable
        self.machineIdentifier = machineIdentifier
        self.measure = measure
        self.save = save
        self.isOnTailnet = isOnTailnet
        self.tailnetRoutes = tailnetRoutes
        self.localServers = localServers
    }

    package static let live = ServerDiscoveryEnvironment(
        resources: { token in try await APIClient.plexTVRequest(.resources, token: token) },
        probe: { url, token in await APIClient.probe(baseURL: url, token: token) },
        firstReachable: { urls, token in await ServerConnectionResolver.firstReachable(urls, token: token) },
        machineIdentifier: { url, token in
            guard let request = try? PlexEndpoint.identity.urlRequest(baseURL: url, token: token),
                  let (data, _) = try? await HTTPSession.current.data(for: request),
                  let identity = try? JSONDecoder().decode(PlexIdentity.self, from: data)
            else { return nil }
            return identity.MediaContainer.machineIdentifier
        },
        measure: { url, token in await ServerRouteProbe.measure(url, token: token) },
        save: { uri, name, machineIdentifier, candidates, sharedToken in
            ServerBootstrap.saveServer(uri: uri, name: name, machineIdentifier: machineIdentifier, candidates: candidates, sharedToken: sharedToken)
            return ServerBootstrap.connection()
        },
        isOnTailnet: { TailnetPresence.isConnected },
        tailnetRoutes: { targets in await TailnetServerFinder.live.routes(for: targets) },
        localServers: { await PlexGDM.find() }
    )
}

/// What signing in to a server is for.
package enum ServerPurpose: Sendable {
    /// The server becomes the one the app opens with.
    case first
    /// The server stands beside the ones already here.
    case beside
    /// The server takes part in a move and in nothing else.
    case moving

    /// What the screen with the ways to sign in is called.
    package var title: String {
        switch self {
        case .first: "Crucible"
        case .beside: ServerListCopy.add
        case .moving: MoveHouseCopy.title
        }
    }

    package var invitation: String {
        switch self {
        case .first: ServerSignInCopy.tagline
        case .beside: ServerListCopy.addBody
        case .moving: MoveHouseCopy.signInBody
        }
    }

    /// Finds the servers of a Plex account for this purpose.
    package func discovery(token: String) -> ServerDiscovery {
        var environment = ServerDiscoveryEnvironment.live
        guard self != .first else { return ServerDiscovery(token: token, environment: environment) }
        let here = Set([ServerBootstrap.savedMachineIdentifier].compactMap(\.self) + ServerRoster().members.map(\.id))
        environment.resources = { [resources = environment.resources] in try await resources($0).filter { !here.contains($0.clientIdentifier) } }
        environment.localServers = { [localServers = environment.localServers] in await localServers().filter { !here.contains($0.id) } }
        environment.save = { uri, name, id, candidates, sharedToken in
            let addresses = ServerBootstrap.orderedRoutes(primary: uri, others: candidates)
            ServerRoster().join(kind: .plex, id: id, name: name, addresses: addresses, userID: nil, token: sharedToken ?? token, asGuest: self == .moving)
            ServerFleet.disband()
            return ServerBootstrap.connection()
        }
        return ServerDiscovery(token: token, environment: environment)
    }

    /// Where the first server answers when it has accounts of its own, for a viewer whose sign-in there ran out.
    package static var knownAddresses: [URL] {
        guard ServerKind.ofFirst != .plex, let home = ServerBootstrap.connection() else { return [] }
        return home.candidateURIs
    }

    /// Lets in the server the viewer signed in to.
    package func admit(_ pass: ServerPass) -> PlexConnection? {
        guard self != .first else { return pass.becomeFirst() }
        return pass.join(asGuest: self == .moving) ? ServerBootstrap.connection() : nil
    }
}

/// What the signed-in account offers.
package enum ServerListing: Sendable {
    case none
    case single(ServerChoice)
    case several([ServerChoice])
}

/// What a connect step reports while it works.
package enum ConnectProgress: Equatable, Sendable {
    case searchingTailnet
    case findingRoute(serverName: String)
    case connectingToAddress(host: String)
    case connectingToRoute(URL)
    case connected(serverName: String)

    package var message: String {
        switch self {
        case .searchingTailnet: return String(localized: "Looking for your server on your tailnet…")
        case .findingRoute(let name): return String(localized: "Finding the best route to \(name)…")
        case .connectingToAddress(let host): return String(localized: "Connecting to \(host)…")
        case .connectingToRoute(let url): return String(localized: "Connecting to \(url.absoluteString)...")
        case .connected(let name): return String(localized: "Connected to \(name)")
        }
    }

    package var isSuccess: Bool {
        if case .connected = self { return true }
        return false
    }
}

/// How a connect step ended. `connected` means the server is saved and the connection is ready to
/// hand to the app; `needsAddress` means the account's own routes did not work and the person
/// should type the server's address instead.
package enum ServerConnectOutcome: Sendable {
    case connected(PlexConnection)
    case failed(String)
    case needsAddress(message: String?)
    case cancelled
}

package struct RouteProbeTarget: Sendable {
    package let serverID: String
    package let routeIndex: Int
    package let url: URL
}

package struct RouteMeasurement: Sendable {
    package let serverID: String
    package let routeIndex: Int
    package let milliseconds: Int?
}

/// Everything between "signed in to plex.tv" and "a saved server connection": listing the
/// account's servers, probing their routes, connecting to one (the only one, a chosen one, or one
/// typed by address) and saving it through `ServerBootstrap`.
///
/// ```swift
/// let discovery = ServerDiscovery(token: token)
/// switch try await discovery.listing() {
/// case .none: showNoServers()
/// case .single(let server): handle(await discovery.connect(toOnly: server) { show($0.message) })
/// case .several(let servers): showPicker(ServerPickerState(choices: servers))
/// }
/// ```
package struct ServerDiscovery: Sendable {
    private let token: String
    private let environment: ServerDiscoveryEnvironment

    package init(token: String, environment: ServerDiscoveryEnvironment = .live) {
        self.token = token
        self.environment = environment
    }

    /// The account's servers, each with the routes plex.tv lists plus, when this device is on a
    /// tailnet, the ones found there.
    package func listing(progress: (@MainActor @Sendable (ConnectProgress) -> Void)? = nil) async throws -> ServerListing {
        async let heard = environment.localServers()
        let resources: [PlexResource]
        do {
            resources = try await environment.resources(token)
        } catch {
            let local = await heard
            guard Self.isUnreachable(error), !local.isEmpty else { throw error }
            resources = []
        }
        var servers = resources.filter { $0.provides.contains("server") }.map(ServerChoice.init(resource:))
        Self.merge(await heard, into: &servers)
        if environment.isOnTailnet(), servers.contains(where: \.isOnline) {
            await progress?(.searchingTailnet)
            let found = await environment.tailnetRoutes(servers.filter(\.isOnline).map(TailnetTarget.init(choice:)))
            for index in servers.indices {
                servers[index].addTailnetRoutes(found[servers[index].id] ?? [])
            }
        }
        switch servers.count {
        case 0: return .none
        case 1: return .single(servers[0])
        default: return .several(servers)
        }
    }

    /// Whether plex.tv could not be reached at all, as opposed to refusing the sign-in; servers heard on the local network
    /// are listed then on their own.
    static func isUnreachable(_ error: any Error) -> Bool {
        if case APIError.unauthorized = error { return false }
        if error is URLError { return true }
        if case APIError.serverUnavailable = error { return true }
        return false
    }

    /// Adds the address each server answered at on the local network to its routes, and lists a server only the local
    /// network knows of (one plex.tv does not list for this account) as a choice of its own.
    static func merge(_ local: [PlexGDM.Server], into servers: inout [ServerChoice]) {
        for server in local {
            if let index = servers.firstIndex(where: { $0.id == server.id }) {
                servers[index].addLocalRoutes([server.url])
            } else if !servers.contains(where: { $0.id == server.id }) {
                servers.append(ServerChoice(local: server))
            }
        }
    }

    /// Single-server accounts skip the picker: probe every route, pin the best one, and ask for an
    /// address when nothing answers.
    package func connect(toOnly server: ServerChoice, progress: @MainActor @Sendable (ConnectProgress) -> Void) async -> ServerConnectOutcome {
        let advertised = server.routes.compactMap { URL(string: $0.uri) }
        guard !advertised.isEmpty else { return .needsAddress(message: nil) }

        await progress(.findingRoute(serverName: server.name))
        let best = await environment.firstReachable(advertised, token)
        guard !Task.isCancelled else { return .cancelled }
        guard let best else {
            return .needsAddress(message: String(localized: "Could not reach \(server.name). Enter its address instead."))
        }
        return await finish(url: best, name: server.name, machineIdentifier: server.id, candidates: advertised, sharedToken: server.sharedToken, progress: progress)
    }

    /// Connects to the route the person picked on a server card.
    package func connect(to choice: ServerChoice, route: ServerRoute, progress: @MainActor @Sendable (ConnectProgress) -> Void) async -> ServerConnectOutcome {
        guard let url = URL(string: route.uri) else { return .failed(String(localized: "Invalid server address")) }
        let advertised = choice.routes.compactMap { URL(string: $0.uri) }.filter { $0 != url }
        return await finish(url: url, name: choice.name, machineIdentifier: choice.id, candidates: advertised, sharedToken: choice.sharedToken, progress: progress)
    }

    /// Connects to a typed address, https first. When the address belongs to a server the person
    /// already chose (`known`), that server's name, id and routes are kept; otherwise they are
    /// looked up from the server and plex.tv, falling back to the host.
    package func connect(toAddress address: ServerAddress, known: ServerChoice?, progress: @MainActor @Sendable (ConnectProgress) -> Void) async -> ServerConnectOutcome {
        await progress(.connectingToAddress(host: address.host))
        guard let url = await environment.firstReachable(address.candidateURLs, token) else {
            return .failed(String(localized: "Couldn't reach \(address.host). Check the address and that the server is online."))
        }
        let machineIdentifier: String
        let name: String
        let sharedToken: String?
        if let known {
            machineIdentifier = known.id
            name = known.name
            sharedToken = known.sharedToken
        } else {
            let identified = await environment.machineIdentifier(url, token)
            machineIdentifier = identified ?? address.host
            let resource = await resource(machineIdentifier: machineIdentifier)
            name = resource?.name ?? address.host
            sharedToken = resource?.sharedToken
        }
        let advertised = (known?.routes.compactMap { URL(string: $0.uri) } ?? []).filter { $0 != url }
        return await finish(url: url, name: name, machineIdentifier: machineIdentifier, candidates: advertised, sharedToken: sharedToken, progress: progress)
    }

    /// Measures every route in parallel and reports each result as it lands. The stream ends once
    /// all probes settled; cancelling the consumer cancels the probes.
    package func measureRoutes(_ targets: [RouteProbeTarget]) -> AsyncStream<RouteMeasurement> {
        let environment = environment
        let token = token
        return AsyncStream { continuation in
            let task = Task {
                await withTaskGroup(of: RouteMeasurement.self) { group in
                    for target in targets {
                        group.addTask {
                            RouteMeasurement(serverID: target.serverID, routeIndex: target.routeIndex, milliseconds: await environment.measure(target.url, token))
                        }
                    }
                    for await measurement in group {
                        continuation.yield(measurement)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func resource(machineIdentifier: String) async -> PlexResource? {
        let resources = try? await environment.resources(token)
        return resources?.first { $0.clientIdentifier == machineIdentifier }
    }

    /// Re-checks the route, persists the server and returns the connection for the app. The save
    /// happens right after the last cancellation check and with nothing awaited in between, so a
    /// person who backed out never ends up with a server they did not choose.
    private func finish(
        url: URL,
        name: String,
        machineIdentifier: String,
        candidates: [URL],
        sharedToken: String?,
        progress: @MainActor @Sendable (ConnectProgress) -> Void
    ) async -> ServerConnectOutcome {
        await progress(.connectingToRoute(url))
        guard await environment.probe(url, token) else {
            return .failed(String(localized: "Could not reach server at \(url.absoluteString)"))
        }
        await progress(.connected(serverName: name))
        guard !Task.isCancelled else { return .cancelled }
        guard let connection = environment.save(url, name, machineIdentifier, candidates.filter { $0 != url }, sharedToken) else {
            return .failed(String(localized: "Failed to save connection"))
        }
        return .connected(connection)
    }
}
