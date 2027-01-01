import Foundation
import MidgarCore

/// State behind the Server & Connection screen: the pinned server, every known route with a live
/// latency probe, and the numbers the rows print. The screen renders `card` and `routeRows`, calls
/// `runTest()` for a fresh round of probes, and redraws whenever `onChange` fires.
@MainActor
package final class ServerConnectionModel {
    package enum ProbeState: Equatable, Sendable {
        case probing
        case reachable(milliseconds: Int)
        case unreachable
    }

    package struct Card: Equatable, Sendable {
        package let name: String
        package let subtitle: String
        package let status: String
        package let tone: ConnectionTone
    }

    package struct RouteRow: Equatable, Sendable {
        package let url: URL
        package let kind: ConnectionKind
        package let kindTitle: String
        package let isInUse: Bool
        package let detail: String
        package let detailIsMonospaced: Bool
        package let latencyText: String
        package let showsWarning: Bool
        package let isDimmed: Bool
    }

    /// The outside world, replaceable so the model can run against canned answers.
    package struct Environment: Sendable {
        package var connection: @Sendable () -> PlexConnection?
        package var probe: @Sendable (_ url: URL, _ token: String) async -> ConnectionProbe?
        /// The signed-in account's plex.tv record for the connected server, if plex.tv is reachable.
        package var serverResource: @Sendable (_ token: String) async -> PlexResource?

        package static let live = Environment(
            connection: { ServerBootstrap.connection() },
            probe: { url, token in await ConnectionProber.probe(baseURL: url, token: token, kind: .ofFirst) },
            serverResource: { token in
                guard ServerKind.ofFirst == .plex, let machineIdentifier = ServerBootstrap.connection()?.machineIdentifier else { return nil }
                let resources: [PlexResource]? = try? await APIClient.plexTVRequest(.resources, token: token)
                return resources?.first { $0.clientIdentifier == machineIdentifier && $0.provides.contains("server") }
            }
        )
    }

    private static let fallbackURL = URL(string: "http://localhost:32400")!

    private var known: [URL]

    /// The routes the screen lists: every known route except the addresses of container networks on the server's own machine,
    /// which plex.tv advertises but no other device can reach, unless one of them does answer or is in use.
    package var routes: [URL] {
        known.filter { url in
            guard ConnectionRoute.isContainerBridge(url) else { return true }
            if case .reachable = probes[url] { return true }
            return url == activeRouteURL
        }
    }
    package private(set) var isTesting = false
    package var onChange: (() -> Void)?
    package var onFinish: (() -> Void)?

    private let environment: Environment
    private let monitor: ServerRouteMonitor
    private var probes: [URL: ProbeState] = [:]
    private var relayRoutes: Set<URL> = []
    private var version: String?
    private var isOwned: Bool?
    private var probeTask: Task<Void, Never>?
    private var moveObservation: UUID?

    /// How the routes section explains itself: the app picks the route on its own, and a route the viewer picks holds until the
    /// network changes.
    package static let routesFooter = String(
        localized: "Crucible moves to the best connection that answers whenever your network changes: home first, then Tailscale, then remote. Choose one to use it until the network changes again.",
        comment: "Footer under the server's connections in Server & Connection"
    )

    package init(environment: Environment = .live, monitor: ServerRouteMonitor = .shared) {
        self.environment = environment
        self.monitor = monitor
        known = Self.knownRoutes(environment)
        moveObservation = monitor.observe { [weak self] _ in self?.routeMoved() }
    }

    deinit {
        probeTask?.cancel()
        if let moveObservation {
            Task { @MainActor [monitor] in monitor.stopObserving(moveObservation) }
        }
    }

    /// Within a tier: the server's own addresses before its container networks, HTTPS before HTTP, then by address.
    private static func listingKey(_ url: URL) -> (Int, Int, String) {
        (ConnectionRoute.isContainerBridge(url) ? 1 : 0, ConnectionRoute.isHTTPS(url) ? 0 : 1, url.absoluteString)
    }

    /// Every known route, best tier first, in an order that does not change when the app moves between them, so a move only
    /// moves the In Use mark.
    private static func knownRoutes(_ environment: Environment) -> [URL] {
        let active = environment.connection()?.serverURI ?? fallbackURL
        let known = [active] + (environment.connection()?.candidateURIs ?? [])
        let stable = known.sorted { Self.listingKey($0) < Self.listingKey($1) }
        return RoutePlan.ordered(stable, kind: ConnectionRoute.kind(of:), allowRelay: true)
    }

    /// Uses `url` until the network changes, when it answers as the server. Returns whether it did.
    package func use(_ url: URL) async -> Bool {
        let used = await monitor.use(url)
        onChange?()
        return used
    }

    private func routeMoved() {
        known = Self.knownRoutes(environment)
        onChange?()
    }

    /// The route the app is pinned to; failover repins update the persisted connection.
    package var activeRouteURL: URL {
        environment.connection()?.serverURI ?? Self.fallbackURL
    }

    package var authToken: String? {
        environment.connection()?.authToken
    }

    /// The token plex.tv takes, which finds a server typed by its address.
    package var plexTVToken: String? {
        environment.connection()?.plexTVToken
    }

    package func probeState(for url: URL) -> ProbeState? {
        probes[url]
    }

    package func startIfNeeded() {
        if probeTask == nil && probes.isEmpty {
            runTest()
        }
    }

    /// Cancels a run in flight and forgets its half-finished probes, so coming back to the screen runs the test again
    /// instead of showing "…" and Testing… for good.
    package func stop() {
        guard let probeTask else { return }
        probeTask.cancel()
        self.probeTask = nil
        probes.removeAll()
        isTesting = false
        onChange?()
    }

    package var card: Card {
        var subtitle = environment.connection().map { $0.kind == .plex ? "Plex Media Server" : $0.kind.name } ?? "Plex Media Server"
        if let version { subtitle += " \(version)" }
        if let isOwned { subtitle += isOwned ? String(localized: " · Owned by you") : String(localized: " · Shared with you") }

        let activeURL = activeRouteURL
        let status: String
        let tone: ConnectionTone
        switch probes[activeURL] {
        case .reachable(let milliseconds):
            let scheme = ConnectionRoute.isHTTPS(activeURL) ? "HTTPS" : "HTTP"
            status = String(localized: "Connected · \(kind(of: activeURL).title) · \(scheme) · \(milliseconds) ms")
            tone = .ok
        case .unreachable:
            status = String(localized: "Unreachable · \(kind(of: activeURL).title)")
            tone = .failure
        case .probing, nil:
            status = String(localized: "Checking connection…")
            tone = .neutral
        }
        return Card(name: environment.connection()?.serverName ?? String(localized: "Media Server"), subtitle: subtitle, status: status, tone: tone)
    }

    package var routeRows: [RouteRow] {
        routes.map(routeRow(for:))
    }

    package func routeRow(for url: URL) -> RouteRow {
        let routeKind = kind(of: url)
        let isRelay = routeKind == .relay
        let state = probes[url]

        let latency: String
        switch state {
        case .reachable(let milliseconds): latency = String(localized: "\(milliseconds) ms")
        case .unreachable: latency = String(localized: "Unreachable")
        case .probing, nil: latency = "…"
        }

        return RouteRow(
            url: url,
            kind: routeKind,
            kindTitle: routeKind.title,
            isInUse: url == activeRouteURL,
            detail: isRelay ? String(localized: "Bandwidth limited, may force transcoding") : url.absoluteString,
            detailIsMonospaced: !isRelay,
            latencyText: latency,
            showsWarning: isRelay,
            isDimmed: isRelay || state == .unreachable
        )
    }

    /// Probes every route at once and looks up the server on plex.tv. Replaces a run in flight.
    package func runTest() {
        probeTask?.cancel()
        known = Self.knownRoutes(environment)
        let urls = known
        let token = authToken ?? ""
        let plexTVToken = plexTVToken ?? token
        let environment = environment
        for url in urls { probes[url] = .probing }
        isTesting = true
        onChange?()

        probeTask = Task { [weak self] in
            async let resource = environment.serverResource(plexTVToken)
            await withTaskGroup(of: (URL, ConnectionProbe?).self) { group in
                for url in urls {
                    group.addTask { (url, await environment.probe(url, token)) }
                }
                for await (url, probe) in group {
                    guard !Task.isCancelled else { return }
                    self?.record(probe, for: url)
                }
            }
            let found = await resource
            guard !Task.isCancelled, let self else { return }
            apply(found)
            finish()
        }
    }

    private func kind(of url: URL) -> ConnectionKind {
        relayRoutes.contains(url) ? .relay : ConnectionRoute.kind(of: url)
    }

    private func record(_ probe: ConnectionProbe?, for url: URL) {
        if let probe {
            probes[url] = .reachable(milliseconds: probe.latencyMs)
            if let found = probe.version, version == nil || url == activeRouteURL { version = found }
        } else {
            probes[url] = .unreachable
        }
        onChange?()
    }

    private func apply(_ resource: PlexResource?) {
        guard let resource else { return }
        isOwned = resource.owned
        relayRoutes = Set(resource.connections.filter { $0.relay == true }.compactMap { URL(string: $0.uri) })
    }

    private func finish() {
        probeTask = nil
        isTesting = false
        onChange?()
        onFinish?()
        MidgarLog.info("Connection test finished: \(probes.count) routes", category: .networking)
    }
}
