import Foundation
import MidgarCore

/// A library listed in the For You order: it works the order out from the whole library and the viewer's history, keeps it, and
/// hands out its titles page by page the way the server hands out an order of its own.
///
/// The library opens on the order kept from the last visit while a new one is worked out behind it, and only waits when none is
/// kept or the kept one is old. Once on screen an order holds still, so nothing moves under the viewer: titles that came to the
/// server take their places in it and ones that left it go, and the next order is taken up when the library is opened again.
@MainActor
package final class ForYouListing {
    package struct Page: Sendable {
        package let items: [PlexMetadata]
        package let total: Int
    }

    /// What reading the first page does to an order already on screen.
    package enum Settling: Sendable {
        /// Leaves it as it is.
        case hold
        /// Takes up the next one if this one has been up for a while: the viewer opened the library, or came back to its top.
        case reopen
        /// Works a new one out: the viewer asked for the library to be read again.
        case renew
    }

    /// What one reading of the server gave.
    private struct Ranking: Sendable {
        let order: [String]
        let weights: [Double]
        let learnedFrom: String
        let lastPlayedAt: [String: TimeInterval]
        let learning: ForYouLearner.Learning?
    }

    /// A kept order younger than this is opened on at once, unless something was watched here since.
    package static let freshFor: TimeInterval = 6 * 60 * 60
    /// An order on screen is replaced when the viewer comes back to the top of a library after this long.
    package static let settledFor: TimeInterval = 15 * 60
    /// How long an old kept order waits for the new one before the library opens on it anyway.
    private static let patience: Duration = .milliseconds(700)
    /// How long a library that has no order yet waits for the viewer's history before it opens in one that goes by what the
    /// server has marked as watched.
    private nonisolated static let historyPatience: Duration = .seconds(2)
    private static let changeEvery: TimeInterval = 60
    private static let batch = 300
    private nonisolated static let cataloguePage = 2000
    package nonisolated static let historyRows = 1000

    private let api: APIClient
    private let sectionId: String
    private let kind: LibraryGridKind
    private let store: ForYouStore
    private let now: () -> Date
    private let lastWatched: () -> Date?
    /// Called when titles that are new took their places in the order on screen.
    package var onNewTitles: (@MainActor () -> Void)?
    /// The whole library in the order on screen, and what the filters leave of it.
    private var order: [String] = []
    private var shown: [String] = []
    private var orderedAt = Date.distantPast
    private var ranking: Task<Ranking, Error>?
    private var changedAt = Date.distantPast

    package init(api: APIClient, sectionId: String, kind: LibraryGridKind, store: ForYouStore = .shared, now: @escaping () -> Date = Date.init,
                 lastWatched: @escaping () -> Date? = { RecentPlayback.shared.lastLeftAt }) {
        self.api = api
        self.sectionId = sectionId
        self.kind = kind
        self.store = store
        self.now = now
        self.lastWatched = lastWatched
    }

    /// Whether the order on screen has been up long enough to be replaced when the viewer comes back to its top.
    package var isDue: Bool { now().timeIntervalSince(orderedAt) > Self.settledFor }

    /// The titles from `offset`. The first page settles the order and reads anew which titles the filters leave.
    package func page(_ filters: [URLQueryItem], offset: Int, size: Int, settling: Settling = .hold) async throws -> Page {
        if offset == 0 {
            if order.isEmpty || settling == .renew || (settling == .reopen && isDue) { try await settle(renewing: settling == .renew) }
            shown = filters.isEmpty ? order : try await narrowed(by: filters)
        }
        let items = try await titles(Array(shown.dropFirst(offset).prefix(size)))
        return Page(items: items, total: shown.count)
    }

    /// The titles already listed from `offset` as the server has them now.
    package func window(offset: Int, size: Int) async throws -> [PlexMetadata] {
        try await titles(Array(shown.dropFirst(offset).prefix(size)))
    }

    /// The server says the library changed. A scan reports every title it finds, so this looks at most once a minute.
    package func serverChanged() {
        guard !order.isEmpty, now().timeIntervalSince(changedAt) > Self.changeEvery else { return }
        changedAt = now()
        takeInNewTitles()
    }

    /// Works the next order out behind the one on screen, where only titles that are new take their places meanwhile.
    private func takeInNewTitles() {
        Task { [weak self] in
            guard let self, let fresh = try? await rank().order, !order.isEmpty else { return }
            let before = order.count
            order = Self.placing(fresh, in: order)
            if order.count > before { onNewTitles?() }
        }
    }

    /// `order` with the titles only `fresh` has, each where `fresh` puts it.
    nonisolated static func placing(_ fresh: [String], in order: [String]) -> [String] {
        let known = Set(order)
        var placed = order
        for (place, id) in fresh.enumerated() where !known.contains(id) { placed.insert(id, at: min(place, placed.count)) }
        return placed
    }

    private func settle(renewing: Bool) async throws {
        let kept = store.record(sectionId)
        let isFresh = now().timeIntervalSince(kept.rankedAt) < Self.freshFor && kept.rankedAt > lastWatched() ?? .distantPast
        if kept.order.isEmpty || renewing {
            do {
                order = try await rank().order
            } catch {
                guard !kept.order.isEmpty, !Task.isCancelled else { throw error }
                order = kept.order
            }
        } else if isFresh {
            order = kept.order
            takeInNewTitles()
        } else if let next = await patientOrder() {
            order = next
        } else {
            order = kept.order
            takeInNewTitles()
        }
        try Task.checkCancellation()
        orderedAt = now()
        var record = store.record(sectionId)
        record.pass(over: order, on: ForYouRecord.day(now().timeIntervalSince1970))
        store.save(record, for: sectionId)
    }

    /// The new order if it is worked out soon, or nothing; it goes on being worked out for the next visit either way.
    private func patientOrder() async -> [String]? {
        await Self.result(of: Task { try await rank().order }, within: Self.patience)
    }

    /// What `task` gives if it is done in time, or nothing, leaving it to finish by itself.
    private nonisolated static func result<Value: Sendable>(of task: Task<Value, Error>, within patience: Duration) async -> Value? {
        let (stream, answer) = AsyncStream<Value?>.makeStream()
        let work = Task { answer.yield(try? await task.value) }
        let clock = Task {
            try? await Task.sleep(for: patience)
            answer.yield(nil)
        }
        defer {
            work.cancel()
            clock.cancel()
        }
        for await value in stream { return value }
        return nil
    }

    /// Works a new order out and keeps it, or joins the work already under way.
    private func rank() async throws -> Ranking {
        if let ranking { return try await ranking.value }
        let kept = store.record(sectionId)
        let api = api, sectionId = sectionId, kind = kind, at = now()
        let passes = kept.passes.mapValues(\.days)
        let task = Task.detached(priority: .userInitiated) {
            try await Self.ranked(api: api, sectionId: sectionId, kind: kind, passes: passes, kept: kept, at: at)
        }
        ranking = task
        defer { ranking = nil }
        let result = try await task.value
        var record = store.record(sectionId)
        record.order = result.order
        record.rankedAt = at
        record.weights = result.weights
        record.learnedFrom = result.learnedFrom
        if let learning = result.learning { record.learning = learning }
        record.forgive(watched: { result.lastPlayedAt[$0] }, today: ForYouRecord.day(at.timeIntervalSince1970))
        store.save(record, for: sectionId)
        return result
    }

    private nonisolated static func ranked(api: APIClient, sectionId: String, kind: LibraryGridKind, passes: [String: Int], kept: ForYouRecord, at: Date) async throws -> Ranking {
        async let history = kept.order.isEmpty
            ? promptPlays(api: api, sectionId: sectionId, kind: kind)
            : plays(api: api, sectionId: sectionId, kind: kind)
        let titles = try await catalogue(api: api, sectionId: sectionId).compactMap { ForYouTitle($0, kind: kind) }
        let started = ContinuousClock.now
        let plays = await history
        let learnedFrom = "\(plays.count)|\(Int(plays.map(\.at).max() ?? 0))"
        let known = kept.learnedFrom == learnedFrom && kept.weights.count == ForYouSignal.count ? ForYouVector(kept.weights) : nil
        let ranker = ForYouRanker(titles: titles, plays: plays, passes: passes, weights: known)
        let order = ranker.order(at: at.timeIntervalSince1970)
        let learning = known == nil || kept.learning == nil ? ForYouLearner(catalog: ranker.catalog, plays: plays).learning() : nil
        MidgarLog.info(
            "For You section=\(sectionId): \(titles.count) titles, \(plays.count) plays, \(known == nil ? "learned" : "known"), \(ContinuousClock.now - started)",
            category: .ui
        )
        return Ranking(
            order: order,
            weights: ranker.weights.values,
            learnedFrom: learnedFrom,
            lastPlayedAt: Dictionary(titles.compactMap { title in title.lastPlayedAt.map { (title.id, $0) } }, uniquingKeysWith: max),
            learning: learning
        )
    }

    /// The viewer's plays in the library, or none when the server does not say: the order then goes by what it has marked.
    private nonisolated static func plays(api: APIClient, sectionId: String, kind: LibraryGridKind) async -> [ForYouPlay] {
        do {
            let response: PlexHistoryResponse = try await api.request(.sectionHistory(sectionId: sectionId, size: historyRows))
            return RecentlyWatched.ownerScoped(response.MediaContainer.Metadata ?? []).compactMap { ForYouPlay($0, kind: kind) }
        } catch {
            MidgarLog.notice("For You history failed section=\(sectionId): \(error.localizedDescription)", category: .networking)
            return []
        }
    }

    /// The viewer's plays if the server gives them soon, or none. The next order is worked out with all of them.
    private nonisolated static func promptPlays(api: APIClient, sectionId: String, kind: LibraryGridKind) async -> [ForYouPlay] {
        let reading = Task { await plays(api: api, sectionId: sectionId, kind: kind) as [ForYouPlay] }
        defer { reading.cancel() }
        return await result(of: Task { await reading.value }, within: historyPatience) ?? []
    }

    private nonisolated static func catalogue(api: APIClient, sectionId: String, filters: [URLQueryItem] = []) async throws -> [PlexMetadata] {
        var items: [PlexMetadata] = []
        while true {
            let page = try await api.requestContainer(.sectionCatalogue(sectionId: sectionId, filters: filters, start: items.count, size: cataloguePage))
            let titles = page.Metadata ?? []
            items += titles
            if titles.isEmpty || items.count >= page.totalSize ?? 0 { return items }
        }
    }

    /// The order without the titles the filters leave out. A title the order does not know yet goes last.
    private func narrowed(by filters: [URLQueryItem]) async throws -> [String] {
        let left = try await Self.catalogue(api: api, sectionId: sectionId, filters: filters).map(\.id)
        let wanted = Set(left), known = Set(order)
        return order.filter(wanted.contains) + left.filter { !known.contains($0) }
    }

    /// Reads titles by their ids and puts them in the order asked for. Those the server no longer has leave the order.
    private func titles(_ ids: [String]) async throws -> [PlexMetadata] {
        var found: [String: PlexMetadata] = [:]
        for start in stride(from: 0, to: ids.count, by: Self.batch) {
            let batch = Array(ids.dropFirst(start).prefix(Self.batch))
            for item in try await api.requestContainer(.sectionTitles(sectionId: sectionId, ratingKeys: batch)).Metadata ?? [] { found[item.id] = item }
        }
        try Task.checkCancellation()
        let gone = Set(ids.filter { found[$0] == nil })
        if !gone.isEmpty {
            order.removeAll(where: gone.contains)
            shown.removeAll(where: gone.contains)
        }
        return ids.compactMap { found[$0] }
    }
}

extension ForYouVector {
    init(_ values: [Double]) {
        self.init()
        self.values = values
    }
}
