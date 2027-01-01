import Foundation
import MidgarCore

/// Keeps `PlexServerStatus` current for the server the app is on, for every sidebar that shows it. It looks once a minute
/// while the app is in front, every fifteen seconds while the server does not answer, at once when the app comes back,
/// and again whenever the server's event stream says a job moved on or a stream started or stopped. A server is called
/// unreachable only after two looks in a row fail, so one dropped request never paints it red.
@MainActor
package final class PlexServerWatch {
    package static let shared = PlexServerWatch()

    /// The outside world, replaceable so the watch can run against canned answers.
    package struct Environment: Sendable {
        /// Whether the server answers, and its version when it does.
        package var reach: @Sendable (APIClient) async -> (answers: Bool, version: String?)
        /// What only the owner may ask; nil when the server would not tell.
        package var ownerFacts: @Sendable (APIClient) async -> PlexServerStatus.OwnerFacts?
        package var isOwner: @MainActor @Sendable () -> Bool
        package var name: @MainActor @Sendable () -> String
        package var now: @Sendable () -> Date
        /// How soon a second look follows one that failed, before the server is called unreachable.
        package var confirmWait: Duration

        package init(
            reach: @escaping @Sendable (APIClient) async -> (answers: Bool, version: String?),
            ownerFacts: @escaping @Sendable (APIClient) async -> PlexServerStatus.OwnerFacts?,
            isOwner: @escaping @MainActor @Sendable () -> Bool,
            name: @escaping @MainActor @Sendable () -> String,
            now: @escaping @Sendable () -> Date = { Date() },
            confirmWait: Duration = .seconds(4)
        ) {
            self.reach = reach
            self.ownerFacts = ownerFacts
            self.isOwner = isOwner
            self.name = name
            self.now = now
            self.confirmWait = confirmWait
        }

        package static let live = Environment(
            reach: { api in
                guard await api.identityCheck() else { return (false, nil) }
                let identity: PlexIdentity? = try? await api.request(.identity)
                return (true, identity?.MediaContainer.version)
            },
            ownerFacts: { api in
                async let activities = try? LibraryManagement.activities(api: api)
                async let sessions = try? ServerActivity.sessions(api: api)
                async let updater = try? LibraryManagement.availableUpdate(api: api)
                let (jobs, everywhere, release) = await (activities, sessions, updater)
                let streams = everywhere?.filter { ServerSeat.of($0.id) == .first }
                guard jobs != nil || streams != nil else { return nil }
                let waiting = release ?? nil
                return PlexServerStatus.OwnerFacts(
                    jobs: (jobs ?? []).compactMap(PlexServerStatus.Job.init),
                    streams: streams?.count ?? 0,
                    transcodes: streams?.filter(ServerActivity.isTranscoding).count ?? 0,
                    update: waiting?.version,
                    isInstalling: waiting?.state == "installing"
                )
            },
            isOwner: { ServerOwnership.allows(.dashboard) },
            name: { ServerBootstrap.connection()?.serverName ?? "" }
        )
    }

    /// The wait between looks while the server answers, and while it does not.
    package static let calmInterval: Duration = .seconds(60)
    package static let troubledInterval: Duration = .seconds(15)
    /// How long the server's events are gathered before the owner's facts are read again.
    package static let eventGathering: Duration = .seconds(2)

    package private(set) var status = PlexServerStatus(name: "")
    private let environment: Environment
    private let hub: ServerEventHub
    private var api: APIClient?
    private var observers: [UUID: @MainActor (PlexServerStatus) -> Void] = [:]
    private var loop: Task<Void, Never>?
    private var gathering: Task<Void, Never>?
    private var listening: ServerEventListening?
    private var isInForeground = true
    /// A status staged for a screenshot, which nothing replaces.
    private var isStaged = false

    package init(environment: Environment = .live, hub: ServerEventHub = .shared) {
        self.environment = environment
        self.hub = hub
    }

    /// Hands `handler` the status each time it changes, until `removeObserver`.
    package func addObserver(_ handler: @escaping @MainActor (PlexServerStatus) -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    package func removeObserver(_ token: UUID) {
        observers[token] = nil
    }

    /// The app is up on the server `api` talks to: watch it until `detach`.
    package func attach(api: APIClient) {
        guard self.api !== api else { return }
        detach()
        self.api = api
        status = PlexServerStatus(name: environment.name())
        #if DEBUG
        if let staged = Self.staged(name: status.name) {
            status = staged
            isStaged = true
            observers.values.forEach { $0(staged) }
            return
        }
        #endif
        observers.values.forEach { $0(status) }
        listening = hub.follow(api: api) { [weak self] event in
            guard event.isActivity || event.isPlayback else { return }
            self?.heard()
        }
        if isInForeground { startLooking() }
    }

    package func detach() {
        loop?.cancel()
        loop = nil
        gathering?.cancel()
        gathering = nil
        listening?.cancel()
        listening = nil
        api = nil
    }

    /// The app left the foreground: nobody sees a sidebar, so nothing is asked.
    package func enteredBackground() {
        isInForeground = false
        loop?.cancel()
        loop = nil
        gathering?.cancel()
        gathering = nil
    }

    /// The app is back: whatever happened meanwhile was never heard, so the server is asked at once.
    package func enteredForeground() {
        isInForeground = true
        guard api != nil else { return }
        startLooking()
    }

    /// Looks now, without waiting out the interval: after the owner checked for or installed an update, say.
    package func lookNow() {
        guard isInForeground, api != nil else { return }
        startLooking()
    }

    private func startLooking() {
        guard !isStaged else { return }
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = await self?.look() else { return }
                try? await Task.sleep(for: wait)
            }
        }
    }

    /// An event moved a job or a stream: read the owner's facts again once the burst has passed. A server that sends events
    /// answers, so one thought unreachable is looked at in full.
    private func heard() {
        guard isInForeground, gathering == nil, let api else { return }
        guard status.reach == .online else {
            startLooking()
            return
        }
        gathering = Task { [weak self] in
            try? await Task.sleep(for: Self.eventGathering)
            guard !Task.isCancelled, let self, environment.isOwner() else {
                self?.gathering = nil
                return
            }
            let facts = await environment.ownerFacts(api)
            gathering = nil
            guard !Task.isCancelled, self.api === api, status.reach == .online, let facts else { return }
            var next = status
            next.owner = facts
            publish(next)
        }
    }

    /// One look at the server, and the wait before the next.
    private func look() async -> Duration? {
        guard let api else { return nil }
        var reach = await environment.reach(api)
        if !reach.answers {
            try? await Task.sleep(for: environment.confirmWait)
            guard !Task.isCancelled else { return nil }
            reach = await environment.reach(api)
        }
        guard !Task.isCancelled, self.api === api else { return nil }
        var next = status
        next.name = environment.name()
        next.reach = reach.answers ? .online : .unreachable
        next.version = reach.version ?? status.version
        if reach.answers, environment.isOwner() {
            let facts = await environment.ownerFacts(api)
            guard !Task.isCancelled, self.api === api else { return nil }
            next.owner = facts ?? status.owner
        } else if reach.answers {
            next.owner = nil
        }
        publish(next)
        return next.reach == .unreachable ? Self.troubledInterval : Self.calmInterval
    }

    #if DEBUG
    /// The status `CRUCIBLE_PLEX_STATUS` stages for a screenshot or a UI test, which the watch then keeps: `offline`,
    /// `update`, `scan` or `back`.
    private static func staged(name: String) -> PlexServerStatus? {
        let busy = PlexServerStatus.OwnerFacts(jobs: [.init(id: "scan", title: "Scanning", subject: "Movies", progress: 42)], streams: 2, transcodes: 1)
        return switch ProcessInfo.processInfo.environment["CRUCIBLE_PLEX_STATUS"] {
        case "offline": PlexServerStatus(name: name, reach: .unreachable, version: "1.41.4")
        case "update": PlexServerStatus(name: name, reach: .online, version: "1.41.4", owner: .init(streams: 1, update: "1.42.1"))
        case "scan": PlexServerStatus(name: name, reach: .online, version: "1.41.4", owner: busy)
        case "back": PlexServerStatus(name: name, reach: .online, version: "1.42.1", change: .updated(to: "1.42.1"), changedAt: Date())
        default: nil
        }
    }
    #endif

    private func publish(_ next: PlexServerStatus) {
        let noted = next.noting(since: status, at: environment.now())
        if noted.reach != status.reach || noted.change != status.change {
            MidgarLog.notice("Plex server \(noted.reach) \(noted.change.map { "\($0)" } ?? "")", category: .networking)
        }
        guard noted != status else { return }
        status = noted
        observers.values.forEach { $0(noted) }
    }
}
