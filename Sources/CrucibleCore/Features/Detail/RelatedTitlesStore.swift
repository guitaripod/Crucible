import Foundation

/// The merged "More Like This" rail of a movie or show page: what the server relates plus what Trakt relates, woven by
/// `DetailRelated.merged` and kept per server and rating key for five minutes. A Trakt answer that cannot be had leaves the
/// server's own rail in place and is never cached, so the next appearance tries again. Every page makes one related request
/// and shares the resolver's match cache with scores and community.
@MainActor
package final class RelatedTitlesStore {
    package static let shared = RelatedTitlesStore()
    package static let lifetime: TimeInterval = 5 * 60
    package static let fetchLimit = DetailRelated.traktFetchLimit

    private struct Entry {
        let trakt: [DiscoveryItem]
        let at: Date
    }

    private struct Running {
        let token: UUID
        let task: Task<[RelatedTitle], Error>
    }

    private let isConnected: () -> Bool
    private let resolver: TraktResolver
    private let related: (DiscoveryItem, Int) async throws -> [DiscoveryItem]
    private let server: () -> String?
    private let now: () -> Date
    private let availability: (DiscoveryItem) -> DiscoveryAvailability?

    private var entries: [String: Entry] = [:]
    private var tasks: [String: Running] = [:]
    /// Bumped for one page when it is invalidated, so an answer that was already on its way is not kept.
    private var revisions: [String: Int] = [:]
    /// Bumped whenever everything is forgotten, so an answer for the account before is never kept.
    private var generation = 0

    package init(
        isConnected: @escaping () -> Bool = { TraktAccount.shared.isConnected },
        resolver: TraktResolver = .shared,
        related: @escaping (DiscoveryItem, Int) async throws -> [DiscoveryItem] = {
            try await DiscoveryStore.shared.related(to: $0, limit: $1)
        },
        server: @escaping () -> String? = { ServerBootstrap.savedMachineIdentifier },
        now: @escaping () -> Date = Date.init,
        availability: @escaping (DiscoveryItem) -> DiscoveryAvailability? = {
            DiscoveryAvailabilityBook.shared.cached(for: $0)
        }
    ) {
        self.isConnected = isConnected
        self.resolver = resolver
        self.related = related
        self.server = server
        self.now = now
        self.availability = availability
    }

    /// The rail kept for `item` while it is fresh, with the availability answers the book has learned since it was built.
    package func cached(for item: PlexMetadata) -> [RelatedTitle]? {
        guard isConnected(), let kind = DiscoveryKind(rawValue: item.mediaType), let server = server() else { return nil }
        let key = Self.key(server: server, ratingKey: item.id)
        guard let entry = entries[key], now().timeIntervalSince(entry.at) < Self.lifetime else { return nil }
        return merged(item, kind: kind, trakt: entry.trakt)
    }

    /// The rail `item` shows: the server's own related titles woven with Trakt's. The server's rail comes back on its own
    /// when Trakt is off, the page cannot be matched, Trakt has no answer yet, or the page is not a movie or a show. Only an
    /// answer that will not change by asking again is kept; a cancellation or a passing failure is thrown and never cached.
    package func titles(for item: PlexMetadata, api: APIClient, force: Bool = false) async throws -> [RelatedTitle] {
        try Task.checkCancellation()
        guard let kind = DiscoveryKind(rawValue: item.mediaType) else { return plexOnly(item) }
        guard isConnected(), let server = server() else { return plexOnly(item) }
        let key = Self.key(server: server, ratingKey: item.id)
        if !force, let entry = entries[key], now().timeIntervalSince(entry.at) < Self.lifetime {
            return merged(item, kind: kind, trakt: entry.trakt)
        }
        if !force, let running = tasks[key] {
            let titles = try await running.task.value
            return merged(item, kind: kind, trakt: titles.compactMap(\.trakt))
        }

        let started = generation
        let revision = revisions[key, default: 0]
        let token = UUID()
        let task = Task { [self] in
            try await load(item: item, kind: kind, server: server, api: api, key: key, generation: started, revision: revision)
        }
        tasks[key] = Running(token: token, task: task)
        do {
            let titles = try await task.value
            if tasks[key]?.token == token { tasks[key] = nil }
            return merged(item, kind: kind, trakt: titles.compactMap(\.trakt))
        } catch {
            if tasks[key]?.token == token { tasks[key] = nil }
            if Task.isCancelled || error is CancellationError { throw CancellationError() }
            throw error
        }
    }

    /// Forgets one page's rail, so the next appearance asks Trakt again.
    package func invalidate(_ item: PlexMetadata) {
        guard let server = server() else { return }
        let key = Self.key(server: server, ratingKey: item.id)
        entries[key] = nil
        revisions[key, default: 0] += 1
        tasks[key]?.task.cancel()
        tasks[key] = nil
    }

    /// Forgets every rail, for the account or the server that was connected.
    package func forgetAll() {
        generation += 1
        entries = [:]
        revisions = [:]
        tasks.values.forEach { $0.task.cancel() }
        tasks = [:]
    }

    private func load(
        item: PlexMetadata,
        kind: DiscoveryKind,
        server: String,
        api: APIClient,
        key: String,
        generation started: Int,
        revision: Int
    ) async throws -> [RelatedTitle] {
        switch await resolver.resolve(item: item, server: server, api: api, now: now()) {
        case .unknown:
            return plexOnly(item)
        case .unmatched:
            return remember([], item: item, kind: kind, key: key, generation: started, revision: revision)
        case .found(let target):
            let source = DiscoveryItem(kind: kind, ids: target.ids, title: item.title, year: item.year)
            do {
                let items = try await related(source, Self.fetchLimit)
                return remember(items, item: item, kind: kind, key: key, generation: started, revision: revision)
            } catch {
                if Task.isCancelled || error is CancellationError { throw CancellationError() }
                guard Self.isMissing(error) else { throw error }
                return remember([], item: item, kind: kind, key: key, generation: started, revision: revision)
            }
        }
    }

    private func remember(
        _ trakt: [DiscoveryItem],
        item: PlexMetadata,
        kind: DiscoveryKind,
        key: String,
        generation started: Int,
        revision: Int
    ) -> [RelatedTitle] {
        let titles = merged(item, kind: kind, trakt: trakt)
        guard started == generation, revisions[key, default: 0] == revision else { return titles }
        entries[key] = Entry(trakt: trakt, at: now())
        return titles
    }

    private func merged(_ item: PlexMetadata, kind: DiscoveryKind, trakt: [DiscoveryItem]) -> [RelatedTitle] {
        reseeded(DetailRelated.merged(
            server: DetailRelated.items(in: item),
            trakt: trakt,
            page: item,
            kind: kind
        ))
    }

    private func reseeded(_ titles: [RelatedTitle]) -> [RelatedTitle] {
        titles.map { title in
            guard case .trakt(let item) = title.source, let answer = availability(item) else { return title }
            var copy = title
            copy.availability = answer
            return copy
        }
    }

    private func plexOnly(_ item: PlexMetadata) -> [RelatedTitle] {
        DetailRelated.items(in: item).map(RelatedTitle.init(server:))
    }

    /// Whether Trakt will answer the same way forever: it does not know the title, or has nothing to relate it by.
    private static func isMissing(_ error: Error) -> Bool {
        guard let error = error as? TraktError else { return false }
        return error == .notFound || error == .invalidItem
    }

    private static func key(server: String, ratingKey: String) -> String {
        "\(server)/\(ratingKey)"
    }
}
