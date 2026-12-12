import CrucibleCore
import Foundation
import MidgarCore

/// The redraw pump between Discover's cards and `DiscoveryAvailabilityBook`, which caches but never tells anyone it
/// answered: titles are asked for through one queue, at most `limit` at a time, so a shelf of posters does not open sixty
/// lookups at once, while the answers that arrive redraw the views on screen once per turn.
@MainActor
final class DiscoverAvailabilityLoader {
    private(set) var states: [String: DiscoveryAvailability] = [:]
    /// The views' answer changed: read `state(for:)` again for the titles they show.
    var onChange: (() -> Void)?

    private let api: APIClient
    private let limit: Int
    private var queue: [DiscoveryItem] = []
    private var queued = Set<String>()
    private var running: [String: Task<Void, Never>] = [:]
    /// Bumped when the screen goes away, so answers for the visit before are dropped.
    private var generation = 0
    /// Bumped per title when its answer is forgotten, so an answer already on its way is dropped.
    private var tokens: [String: Int] = [:]
    private var needsRedraw = false
    private var items: [String: DiscoveryItem] = [:]
    nonisolated(unsafe) private var arrivalsObserver: (any NSObjectProtocol)?

    init(api: APIClient, limit: Int = 4) {
        self.api = api
        self.limit = max(limit, 1)
        arrivalsObserver = NotificationCenter.default.addObserver(forName: .seerrArrivalsChanged, object: nil, queue: .main) { [weak self] note in
            let ids = SeerrArrivals.ids(in: note)
            MainActor.assumeIsolated { self?.downloadsMoved(ids) }
        }
    }

    deinit {
        if let arrivalsObserver { NotificationCenter.default.removeObserver(arrivalsObserver) }
    }

    /// Redraws once when a title on screen had its downloads move.
    private func downloadsMoved(_ ids: Set<String>) {
        let moved = items.values.contains { item in
            states[item.id] != nil && item.ids.tmdb.map { ids.contains(SeerrArrivals.id(kind: item.kind.seerrKind, tmdbID: $0)) } == true
        }
        if moved { redraw() }
    }

    /// The first paint: what the book already knows, without asking for anything.
    func seed(_ items: [DiscoveryItem]) {
        for item in items {
            self.items[item.id] = item
            guard let known = DiscoveryAvailabilityBook.shared.cached(for: item) else { continue }
            states[item.id] = known
        }
    }

    /// Queues `items` for a fresh answer, each once, at most `limit` in flight.
    func load(_ items: [DiscoveryItem]) {
        for item in items { self.items[item.id] = item }
        for item in items where !queued.contains(item.id) && running[item.id] == nil {
            queued.insert(item.id)
            queue.append(item)
        }
        pump()
    }

    /// Asks about one title now, ahead of the queue: after a request, with `force` dropping the book's older answer so the
    /// badge shows what Seerr says now.
    func resolve(_ item: DiscoveryItem, force: Bool) {
        forgot(item.id)
        if force { DiscoveryAvailabilityBook.shared.invalidate(item) }
        start(item)
    }

    /// The title's answer, with the torrent client's downloads laid over a title on its way.
    func state(for id: String) -> DiscoveryAvailability {
        guard let state = states[id] else { return .unknown }
        guard let item = items[id] else { return state }
        return SeerrArrivals.shared.fuse(state, for: item)
    }

    /// Forgets one title's answer and stops whatever was asked about it, letting the next title in the queue start.
    func forget(_ item: DiscoveryItem) {
        forgot(item.id)
        pump()
    }

    /// Drops every answer and stops everything, for a refresh after the server or Seerr changed.
    func reset() {
        generation += 1
        queue.removeAll()
        queued.removeAll()
        running.values.forEach { $0.cancel() }
        running.removeAll()
        states.removeAll()
        tokens.removeAll()
    }

    /// Stops every lookup and drops the queue, keeping the answers already shown; a screen does this as it goes away.
    func cancelAll() {
        generation += 1
        queue.removeAll()
        queued.removeAll()
        running.values.forEach { $0.cancel() }
        running.removeAll()
    }

    private func forgot(_ id: String) {
        tokens[id, default: 0] += 1
        states[id] = nil
        queue.removeAll { $0.id == id }
        queued.remove(id)
        running[id]?.cancel()
        running[id] = nil
    }

    private func pump() {
        while running.count < limit, !queue.isEmpty {
            let item = queue.removeFirst()
            queued.remove(item.id)
            start(item)
        }
    }

    private func start(_ item: DiscoveryItem) {
        let id = item.id
        items[id] = item
        guard running[id] == nil else { return }
        let api = api
        let generation = generation
        let token = tokens[id, default: 0]
        running[id] = Task { [weak self] in
            let answer = await DiscoveryAvailabilityBook.shared.availability(for: item, api: api)
            guard let self, !Task.isCancelled, self.generation == generation, self.tokens[id, default: 0] == token else { return }
            self.running[id] = nil
            self.states[id] = answer
            self.redraw()
            self.pump()
        }
    }

    /// One redraw for however many answers land in a turn, so a screen updates its badges once rather than per title.
    private func redraw() {
        guard !needsRedraw else { return }
        needsRedraw = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.needsRedraw = false
            self.onChange?()
        }
    }
}
