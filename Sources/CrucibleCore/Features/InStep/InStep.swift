import Foundation
import MidgarCore

/// Keeps what the viewer watched the same on all of their servers, while the app is open and each time it opens.
///
/// The session attaches it to its client, and it does nothing until the viewer turns it on. What they do in the app is carried over at
/// once, what a server announces a little later, and what happened while the app was away when it comes back.
@MainActor
package final class InStep {
    package enum State: Equatable, Sendable {
        case off
        /// Both servers are read whole for the first time, this far.
        case beginning(Double)
        /// Everything was the same at that time; nil before the first look since the app was opened.
        case same(Date?)
        /// A server did not answer. What it has to hear waits.
        case waiting
    }

    package struct Environment: Sendable {
        var pairs: @Sendable () -> [StepPair] = { InStep.pairs }
        package var isUnlocked: @MainActor @Sendable () -> Bool = { ProAccess.shared.hasFullAccess }
        package var defaults: @Sendable () -> UserDefaults = { .standard }
        var shelf = StepShelf()
        /// How long the viewer's own doing is gathered: a player that closes names a title, its season and its show.
        var gathering: Duration = .seconds(1)
        /// How long something a server announced waits. A device of the viewer's that did it says so itself, and sooner.
        var courtesy: @Sendable () -> Duration = { .seconds(Int.random(in: 8...24)) }

        package init() {}
    }

    package static let shared = InStep()

    private static let key = "servers.inStep"
    /// How long after a look at both servers the next one is not worth it.
    private static let rest: TimeInterval = 60
    private static let retries: [Duration] = [.seconds(30), .seconds(120), .seconds(600)]

    package private(set) var state = State.off {
        didSet {
            if state != oldValue { observers.values.forEach { $0() } }
        }
    }

    private var observers: [UUID: @MainActor () -> Void] = [:]
    private let environment: Environment
    private var api: APIClient?
    private var keepers: [StepKeeper] = []
    private var listening: ServerEventListening?
    private var resync: UUID?
    private var work: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var failures = 0
    private var looked: Date?
    private var own = Gathering()
    private var announced = Gathering()

    private struct Gathering {
        var titles: Set<String> = []
        var task: Task<Void, Never>?
    }

    package init(environment: Environment = Environment()) {
        self.environment = environment
    }

    /// Hears of every change of `state` until `stopObserving`.
    func observe(_ change: @escaping @MainActor () -> Void) -> UUID {
        let id = UUID()
        observers[id] = change
        return id
    }

    func stopObserving(_ id: UUID) { observers[id] = nil }

    // MARK: The choice

    /// The server the app opens with and each of the others, with whoever is watching. The demo has nothing to tell anyone.
    nonisolated static var pairs: [StepPair] {
        guard let first = ServerBootstrap.connection(), !UserDefaults.standard.bool(forKey: DemoMode.activeKey) else { return [] }
        func viewer(on member: ServerMember) -> String { member.userID ?? HomeProfiles.active?.id ?? "account" }
        let lead = first.asMember
        return (ServerFleet.current?.members ?? []).map { member in
            let viewers = [lead, member].sorted { $0.id < $1.id }.map(viewer)
            return StepPair(one: Home(lead), other: Home(member), viewer: viewers.joined(separator: "-"))
        }
    }

    /// Whether there is more than one server to keep in step.
    package var isOffered: Bool { !environment.pairs().isEmpty }

    package var isOn: Bool { Self.names(environment.pairs()).contains(where: chosen.contains) }

    /// Kept for these servers and this viewer: another person on the same device chooses for themselves.
    private var chosen: Set<String> { Set(environment.defaults().stringArray(forKey: Self.key) ?? []) }

    private static func names(_ pairs: [StepPair]) -> Set<String> { Set(pairs.map(\.name)) }

    package func setOn(_ isOn: Bool) {
        let names = Self.names(environment.pairs())
        let chosen = isOn ? chosen.union(names) : chosen.subtracting(names)
        environment.defaults().set(chosen.sorted(), forKey: Self.key)
        environment.shelf.clear(except: chosen)
        restart()
    }

    // MARK: The session

    package func attach(api: APIClient) {
        self.api = api
        restart()
    }

    /// Signed out, or about to open with another server.
    package func detach() {
        api = nil
        restart()
    }

    /// The app is back after a while in which anything may have been watched anywhere.
    package func enteredForeground() {
        guard !keepers.isEmpty else { return }
        look()
    }

    /// The app is leaving. What the viewer just did is still said, in the time every app gets for that.
    package func enteredBackground() {
        retry?.cancel()
        guard !own.titles.isEmpty || work != nil, !keepers.isEmpty else { return }
        flushOwn()
        if let work { Self.stayAwake(for: work) }
    }

    private func restart() {
        if isOn { environment.defaults().set(chosen.union(Self.names(environment.pairs())).sorted(), forKey: Self.key) }
        work?.cancel()
        retry?.cancel()
        own.task?.cancel()
        announced.task?.cancel()
        (work, retry, own, announced, looked, failures, keepers) = (nil, nil, Gathering(), Gathering(), nil, 0, [])
        listening?.cancel()
        listening = nil
        if let resync { ServerEventHub.shared.removeResyncHandler(resync) }
        resync = nil
        guard let api, isOn else {
            state = .off
            return
        }
        keepers = environment.pairs().map { StepKeeper($0, api: api, shelf: environment.shelf) }
        state = .same(nil)
        listening = ServerEventHub.shared.follow(api: api) { [weak self] event in
            guard let change = event.stateChange, change.movesWatchState else { return }
            self?.heard(change.ratingKeys)
        }
        resync = ServerEventHub.shared.onResync { [weak self] in self?.look() }
        look()
    }

    // MARK: What happens

    /// The viewer watched, or marked, titles in this app.
    package func did(_ titles: Set<String>) {
        guard !keepers.isEmpty, !titles.isEmpty else { return }
        own.titles.formUnion(titles)
        guard own.task == nil else { return }
        own.task = Task { [weak self, gathering = environment.gathering] in
            try? await Task.sleep(for: gathering)
            guard !Task.isCancelled else { return }
            self?.flushOwn()
        }
    }

    /// The viewer did something in this app that the other servers cannot see from a date.
    func did(_ deed: StepDeed, to titles: [String]) {
        guard !titles.isEmpty else { return }
        enqueue { keeper in
            try await keeper.pass(on: deed, of: titles)
            return []
        }
    }

    private func flushOwn() {
        own.task?.cancel()
        let titles = own.titles
        own = Gathering()
        announced.titles.subtract(titles)
        follow(titles)
    }

    private func heard(_ titles: Set<String>) {
        guard !titles.isEmpty else { return }
        announced.titles.formUnion(titles)
        guard announced.task == nil else { return }
        announced.task = Task { [weak self, wait = environment.courtesy()] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self else { return }
            let titles = announced.titles
            announced = Gathering()
            follow(titles)
        }
    }

    private func follow(_ titles: Set<String>) {
        guard !titles.isEmpty else { return }
        enqueue { try await $0.follow(titles.sorted()) }
    }

    /// Looks at everything that was watched on any of the servers since the last time.
    package func look() {
        if let looked, Date().timeIntervalSince(looked) < Self.rest, state != .waiting { return }
        looked = Date()
        enqueue { [weak self] keeper in
            try await keeper.round { share in
                Task { @MainActor in self?.began(share) }
            }
        }
    }

    private func began(_ share: Double) {
        guard !keepers.isEmpty, share < 1 else { return }
        if case .beginning(let shown) = state, share - shown < 0.01 { return }
        state = .beginning(share)
    }

    /// One thing after another, with every pair of servers.
    private func enqueue(_ step: @escaping @Sendable (StepKeeper) async throws -> Set<String>) {
        guard !keepers.isEmpty, environment.isUnlocked() else { return }
        let (before, keepers) = (work, keepers)
        work = Task(priority: .utility) { [weak self] in
            await before?.value
            var (changed, isHeard): (Set<String>, Bool) = ([], true)
            for keeper in keepers where !Task.isCancelled {
                do {
                    changed.formUnion(try await step(keeper))
                } catch {
                    isHeard = false
                    if !Task.isCancelled { MidgarLog.error("Two servers are out of step: \(error.localizedDescription)", category: .networking) }
                }
            }
            guard !Task.isCancelled else { return }
            self?.finished(changed, isHeard: isHeard)
        }
    }

    private func finished(_ changed: Set<String>, isHeard: Bool) {
        state = isHeard ? .same(Date()) : .waiting
        if !changed.isEmpty {
            MidgarLog.notice("Carried \(changed.count) titles over to another server", category: .networking)
            ServerStateSync.shared.post(.titles(Array(changed)), gathering: ServerStateSync.eventGathering)
        }
        guard !isHeard else { return failures = 0 }
        guard failures < Self.retries.count else { return }
        retry?.cancel()
        retry = Task { [weak self, wait = Self.retries[failures]] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            self?.look()
        }
        failures += 1
    }

    private static func stayAwake(for work: Task<Void, Never>) {
        #if os(iOS) || os(tvOS)
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Servers in step") { isExpired in
            guard !isExpired else { return work.cancel() }
            let done = DispatchSemaphore(value: 0)
            Task.detached {
                await work.value
                done.signal()
            }
            done.wait()
        }
        #endif
    }
}

/// The words of In Step, the same on every platform.
package enum InStepCopy {
    package static let title = String(localized: "Keep in Step", comment: "Switch: what was watched is kept the same on all of the viewer's media servers")
    package static let footer = String(localized: "What you watch on one server counts on the others too, and so does where you stopped. Turning it on tells each server what the others know.", comment: "Under Keep in Step")
    package static let symbol = "arrow.triangle.2.circlepath"
    package static let afterMove = String(localized: "Keep Both in Step", comment: "Switch after Move House: what is watched on either server counts on both from now on")
    package static let afterMoveDetail = String(localized: "What you watch on either counts on both", comment: "Under Keep Both in Step")

    package static func detail(_ state: InStep.State) -> String? {
        switch state {
        case .off: nil
        case .beginning(let share): String(localized: "Comparing your servers, \(share.formatted(.percent.precision(.fractionLength(0))))", comment: "Keep in Step: under way; the placeholder is a percentage")
        case .same(nil): String(localized: "On", comment: "Keep in Step is on")
        case .same(let time?): String(localized: "The same everywhere at \(time.formatted(date: .omitted, time: .shortened))", comment: "Keep in Step: the placeholder is a time of day")
        case .waiting: String(localized: "A server didn’t answer. It hears of everything later.", comment: "Keep in Step: a server is away")
        }
    }
}
