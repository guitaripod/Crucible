import Foundation
import MidgarCore

extension Notification.Name {
    /// Posted when where the choices are kept changed: on this device alone, or with Crucible Server.
    package static let choiceSyncChanged = Notification.Name("crucible.choiceSyncChanged")
}

/// Keeps a person's choices the same on all of their devices through Crucible Server, for as long as the app is in front: hands
/// over what was chosen here, takes what was chosen elsewhere, and then waits at the server for the next change, so a device in
/// the other room follows within a second. Without a server, or while it does not answer, every device goes on with its own copy.
@MainActor
package final class ChoiceSync {
    package enum State: Equatable, Sendable {
        /// No Crucible Server is paired: the choices are on this device alone.
        case onThisDevice
        /// The server has not answered yet, or stopped answering; what was chosen here waits for it.
        case waiting
        /// The server is from before 0.15.0 and keeps no choices.
        case outdated
        case shared
    }

    package static let shared = ChoiceSync()

    /// How long the server holds a request when nothing changes.
    private static let hold = 25
    private static let pauses: [Duration] = [.seconds(3), .seconds(10), .seconds(30), .seconds(120)]

    private let store: ChoiceStore
    private let client: @MainActor (_ plexToken: String) -> CompanionClient?
    private var plexToken: String?
    private var task: Task<Void, Never>?
    private var observers: [any NSObjectProtocol] = []
    /// What the server had when it last answered.
    private var server: CompanionChoices?

    package private(set) var state = State.onThisDevice {
        didSet {
            guard state != oldValue else { return }
            NotificationCenter.default.post(name: .choiceSyncChanged, object: nil)
        }
    }

    package init(
        store: ChoiceStore = .shared,
        client: @escaping @MainActor (_ plexToken: String) -> CompanionClient? = { token in
            CompanionStore.current().map { CompanionClient(server: $0, plexToken: token) }
        }
    ) {
        self.store = store
        self.client = client
    }

    /// The app is in front with a Plex server connected.
    package func start(plexToken: String) {
        self.plexToken = plexToken
        store.reload()
        if observers.isEmpty {
            observers = [
                NotificationCenter.default.addObserver(forName: .choicesChanged, object: store, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.chose() }
                },
                NotificationCenter.default.addObserver(forName: .companionChanged, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.follow() }
                },
            ]
        }
        follow()
    }

    /// The app went to the background, signed out or left its server.
    package func stop() {
        task?.cancel()
        task = nil
        plexToken = nil
        server = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    /// Something was chosen here, or taken from the server, which leaves nothing owed.
    private func chose() {
        guard let server, state == .shared || state == .waiting, !store.later(than: server.choices).isEmpty else { return }
        run(from: server)
    }

    private func follow() {
        server = nil
        run(from: nil)
    }

    private func run(from known: CompanionChoices?) {
        task?.cancel()
        guard let plexToken, let client = client(plexToken) else {
            task = nil
            state = .onThisDevice
            return
        }
        if state != .shared { state = .waiting }
        task = Task { [weak self] in await self?.keepTogether(client, from: known) }
    }

    private func keepTogether(_ client: CompanionClient, from known: CompanionChoices?) async {
        var known = known
        var failures = 0
        while !Task.isCancelled {
            do throws(CompanionError) {
                if known == nil, try await client.hello().choices != true {
                    guard !Task.isCancelled else { return }
                    state = .outdated
                    return
                }
                known = try await exchange(with: client, known: known)
                failures = 0
            } catch {
                guard !Task.isCancelled else { return }
                if failures == 0 { MidgarLog.notice("Choices not synced: \(error)", category: .networking) }
                state = .waiting
                try? await Task.sleep(for: Self.pauses[min(failures, Self.pauses.count - 1)])
                failures += 1
            }
        }
    }

    /// One round: what this device owes the server goes there, otherwise the next change is waited for. Either way the answer is
    /// everything the server keeps. A choice the server would not take is not sent again until it changes.
    private func exchange(with client: CompanionClient, known: CompanionChoices?) async throws(CompanionError) -> CompanionChoices {
        let owed = known.map { store.later(than: $0.choices) } ?? [:]
        let answer = owed.isEmpty
            ? try await client.choices(since: known?.revision, wait: known == nil ? 0 : Self.hold)
            : try await client.keep(owed)
        guard !Task.isCancelled else { return answer }
        server = answer
        store.adopt(answer.choices)
        state = .shared
        return answer
    }
}

/// Everything Crucible Server keeps of a person's choices, and how often they have changed.
package struct CompanionChoices: Decodable, Equatable, Sendable {
    package let revision: Int
    package let choices: [String: Choice]
}

extension CompanionClient {
    /// The person's choices: at once, or with `since` and `wait` as soon as there is something later than that revision, at the
    /// latest after `wait` seconds.
    package func choices(since revision: Int?, wait: Int) async throws(CompanionError) -> CompanionChoices {
        let query = revision.map { "?since=\($0)&wait=\(wait)" } ?? ""
        return try await ask("GET", "choices\(query)", body: String?.none, timeout: TimeInterval(wait + 15))
    }

    /// Hands over choices made here; the answer is everything kept, the later of each.
    package func keep(_ choices: [String: Choice]) async throws(CompanionError) -> CompanionChoices {
        try await ask("PUT", "choices", body: ["choices": choices], timeout: 15)
    }
}
