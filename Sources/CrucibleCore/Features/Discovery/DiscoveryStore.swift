import Foundation
import MidgarCore

extension Notification.Name {
    /// Posted on the main thread, with the `DiscoveryItem` whose state changed, when the viewer put a title on their Trakt
    /// watchlist or took one off it.
    package static let traktWatchlistChanged = Notification.Name("crucible.traktWatchlistChanged")
    /// Posted on the main thread after Not Interested changed the recommendations, so an open feed reads them again.
    package static let discoveryChanged = Notification.Name("crucible.discoveryChanged")
}

/// The Discover tab's data: the feed of shelves, its charts, search, a title's page, a person's page, the filter choices and
/// the Trakt watchlist. Everything read is kept for five minutes, and a part that Trakt does not answer is left out instead
/// of failing the rest.
@MainActor
package final class DiscoveryStore {
    package static let shared = DiscoveryStore()

    static let feedLifetime: TimeInterval = 5 * 60
    static let detailLifetime: TimeInterval = 5 * 60
    static let watchlistLifetime: TimeInterval = 5 * 60
    static let optionsLifetime: TimeInterval = 24 * 60 * 60

    /// How many titles a shelf keeps, and the fewest it may keep before it is left out.
    package static let shelfLimit = 24
    package static let shelfMinimum = 4

    /// How much of the watchlist is read to answer whether a title is on it.
    static let watchlistPages = 3
    static let watchlistPageSize = 100

    /// How many parts of a title page are read at once: the comments it previews, and the cast it shows.
    static let commentPreviewCount = 3
    static let castCount = 10

    private let client: TraktClient
    private let account: TraktAccount

    private var feeds: [String: (feed: DiscoveryFeed, at: Date)] = [:]
    private var details: [String: (detail: DiscoveryDetail, at: Date)] = [:]
    private var optionsCache: [DiscoveryKind: (options: DiscoveryOptions, at: Date)] = [:]
    private var watchlists: [DiscoveryKind: (ids: Set<Int>, at: Date)] = [:]
    private var watchlistTasks: [DiscoveryKind: Task<Set<Int>?, Never>] = [:]
    /// Bumped whenever what was kept is forgotten, so an answer for the account before is not kept.
    private var generation = 0

    package init(client: TraktClient = .shared, account: TraktAccount = .shared) {
        self.client = client
        self.account = account
    }

    // MARK: - The feed

    /// The feed of `kind`: its shelves in their order, narrowed by `filters`, from the cache while it is fresh unless `force`.
    package func feed(kind: DiscoveryKind, filters: DiscoveryFilters, force: Bool = false) async throws -> DiscoveryFeed {
        guard account.isConnected else { throw TraktError.signedOut }
        let key = Self.feedKey(kind: kind, filters: filters)
        if !force, let cached = feeds[key], Date().timeIntervalSince(cached.at) < Self.feedLifetime { return cached.feed }

        let started = generation
        let failures = FailureBox()
        var tasks: [Task<DiscoveryShelf?, Never>] = []
        for job in Self.shelfJobs(kind: kind) {
            tasks.append(Task { await self.shelf(job, kind: kind, filters: filters, failures: failures) })
        }
        var shelves: [DiscoveryShelf] = []
        for task in tasks {
            if let shelf = await task.value { shelves.append(shelf) }
        }
        guard !shelves.isEmpty || failures.didLoad else { throw failures.first ?? TraktError.unavailable }

        let feed = DiscoveryFeed(kind: kind, shelves: shelves)
        if started == generation { feeds[key] = (feed, feed.generatedAt) }
        return feed
    }

    /// The first failure of one feed build, and whether any part answered, which tells an empty feed from a broken one.
    @MainActor
    private final class FailureBox {
        var first: Error?
        var didLoad = false
    }

    private enum ShelfJob {
        case recommendations
        case related
        case chart(DiscoveryChart)
    }

    private static func shelfJobs(kind: DiscoveryKind) -> [ShelfJob] {
        var jobs: [ShelfJob] = [
            .recommendations, .related, .chart(.trending), .chart(.popular), .chart(.hot), .chart(.anticipated),
            .chart(.streaming), .chart(.watched), .chart(.played),
        ]
        if kind == .movie { jobs.append(.chart(.boxOffice)) }
        jobs.append(contentsOf: [.chart(.collected), .chart(.favorited)])
        return jobs
    }

    private func shelf(_ job: ShelfJob, kind: DiscoveryKind, filters: DiscoveryFilters, failures: FailureBox) async -> DiscoveryShelf? {
        do {
            let loaded: DiscoveryShelf?
            switch job {
            case .recommendations: loaded = try await recommendationShelf(kind)
            case .related: loaded = await relatedShelf(kind)
            case .chart(let chart): loaded = try await chartShelf(chart, kind: kind)
            }
            guard let loaded else { return nil }
            failures.didLoad = true
            return Self.narrowed(loaded, filters: filters)
        } catch {
            if failures.first == nil { failures.first = error }
            if !(error is CancellationError) {
                MidgarLog.notice("Discover shelf not loaded: \(error.localizedDescription)", category: .trakt)
            }
            return nil
        }
    }

    /// One shelf with the titles the filters keep, each once, or nil when too few are left to fill a rail.
    private static func narrowed(_ shelf: DiscoveryShelf, filters: DiscoveryFilters) -> DiscoveryShelf? {
        var seen = Set<String>()
        let entries = shelf.entries.filter { entry in
            guard filters.matches(entry.item), seen.insert(entry.id).inserted else { return false }
            return true
        }
        guard entries.count >= Self.shelfMinimum else { return nil }
        return DiscoveryShelf(kind: shelf.kind, title: shelf.title, subtitle: shelf.subtitle, entries: entries)
    }

    private func recommendationShelf(_ kind: DiscoveryKind) async throws -> DiscoveryShelf {
        let items = try await recommendations(kind, limit: Self.shelfLimit)
        return DiscoveryShelf(
            kind: .recommendations,
            title: DiscoveryCopy.recommendationsTitle,
            subtitle: DiscoveryCopy.recommendationsSubtitle,
            entries: items.map { DiscoveryEntry(item: $0) }
        )
    }

    private func relatedShelf(_ kind: DiscoveryKind) async -> DiscoveryShelf? {
        guard let source = await relatedSource(kind: kind) else { return nil }
        do {
            let items = try await related(to: source, limit: Self.shelfLimit)
            guard !items.isEmpty else { return nil }
            return DiscoveryShelf(
                kind: .related(source: source),
                title: DiscoveryCopy.becauseYouWatched(source.title),
                subtitle: nil,
                entries: items.map { DiscoveryEntry(item: $0) }
            )
        } catch {
            if !(error is CancellationError) {
                MidgarLog.notice("Discover related shelf not loaded: \(error.localizedDescription)", category: .trakt)
            }
            return nil
        }
    }

    /// The newest title of `kind` in the viewer's Trakt history, which the related shelf is built from; an episode names its show.
    private func relatedSource(kind: DiscoveryKind) async -> DiscoveryItem? {
        guard let entries = try? await client.send(.history(page: 1, limit: 1, startAt: nil), as: [TraktHistoryEntry].self),
              let entry = entries.first else { return nil }
        switch kind {
        case .movie:
            guard entry.type == "movie", let movie = entry.movie else { return nil }
            return DiscoveryItem(
                kind: .movie, ids: movie.ids, title: movie.title ?? "", year: movie.year, runtime: movie.runtime,
                genres: movie.genres ?? [], posterURL: movie.images?.posterURL.flatMap(URL.init(string:)),
                thumbURL: movie.images?.stillURL.flatMap(URL.init(string:))
            )
        case .show:
            guard let show = entry.show else { return nil }
            return DiscoveryItem(
                kind: .show, ids: show.ids, title: show.title ?? "", year: show.year, genres: show.genres ?? [],
                posterURL: show.images?.posterURL.flatMap(URL.init(string:)),
                thumbURL: show.images?.stillURL.flatMap(URL.init(string:))
            )
        }
    }

    private func chartShelf(_ chart: DiscoveryChart, kind: DiscoveryKind) async throws -> DiscoveryShelf? {
        guard chart.supports(kind) else { return nil }
        let page = try await self.chart(chart, kind: kind, limit: Self.shelfLimit)
        return DiscoveryShelf(kind: .chart(chart), title: chart.title, subtitle: chart.subtitle, entries: page.items)
    }

    // MARK: - Charts and shelves

    /// One page of `chart`, with the numbers Trakt ranks it by.
    package func chart(_ chart: DiscoveryChart, kind: DiscoveryKind, page: Int = 1, limit: Int = 24) async throws -> TraktPage<DiscoveryEntry> {
        guard account.isConnected else { throw TraktError.signedOut }
        let pageNumber = max(page, 1)
        guard chart.supports(kind) else {
            return TraktPage(items: [], page: pageNumber, pageCount: nil, itemCount: 0)
        }
        return try await client.paged(
            .discovery(.chart(chart, kind: kind, page: pageNumber, limit: Self.clamped(limit))),
            page: pageNumber,
            as: DiscoveryEntry.self
        )
    }

    /// The titles Trakt picks for the viewer, a personal shelf rather than a chart.
    package func recommendations(_ kind: DiscoveryKind, limit: Int = 24) async throws -> [DiscoveryItem] {
        guard account.isConnected else { throw TraktError.signedOut }
        let items = try await client.send(
            .discovery(.recommendations(kind, limit: Self.clamped(limit))),
            as: [DiscoveryItem].self
        )
        return items.map { $0.withKind(kind) }
    }

    /// What Trakt relates to `item`, in its order.
    package func related(to item: DiscoveryItem, limit: Int = 24) async throws -> [DiscoveryItem] {
        guard account.isConnected else { throw TraktError.signedOut }
        let id = item.pathID
        guard !id.isEmpty else { throw TraktError.invalidItem }
        let items = try await client.send(
            .discovery(.related(item.kind, id: id, limit: Self.clamped(limit))),
            as: [DiscoveryItem].self
        )
        return items.map { $0.withKind(item.kind) }
    }

    // MARK: - Search and titles

    /// Trakt's exact matches for `query` first, then the broader ones, each title once. Later pages are the broad search alone.
    package func search(
        _ query: String,
        kind: DiscoveryKind?,
        filters: DiscoveryFilters,
        page: Int = 1,
        limit: Int = 24
    ) async throws -> TraktPage<DiscoveryItem> {
        guard account.isConnected else { throw TraktError.signedOut }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let pageNumber = max(page, 1)
        guard !text.isEmpty else {
            return TraktPage(items: [], page: pageNumber, pageCount: nil, itemCount: 0)
        }
        let kinds = kind.map { [$0] } ?? DiscoveryKind.allCases
        let bounded = Self.clamped(limit)
        guard pageNumber == 1 else {
            let broad = try await client.paged(
                .discovery(.search(query: text, kinds: kinds, filters: filters, page: pageNumber, limit: bounded)),
                page: pageNumber,
                as: DiscoveryEntry.self
            )
            return Self.items(of: broad)
        }
        async let exact = exactEntries(text, kinds: kinds, filters: filters, limit: bounded)
        let broadPage: TraktPage<DiscoveryEntry>
        do {
            broadPage = try await client.paged(
                .discovery(.search(query: text, kinds: kinds, filters: filters, page: 1, limit: bounded)),
                page: 1,
                as: DiscoveryEntry.self
            )
        } catch {
            let exactResults = await exact
            guard !exactResults.isEmpty else { throw error }
            return TraktPage(items: exactResults.map(\.item), page: 1, pageCount: 1, itemCount: exactResults.count)
        }
        let exactResults = await exact
        var seen = Set<String>()
        let items = (exactResults + broadPage.items).compactMap { entry -> DiscoveryItem? in
            seen.insert(entry.id).inserted ? entry.item : nil
        }
        return TraktPage(items: items, page: 1, pageCount: broadPage.pageCount, itemCount: broadPage.itemCount)
    }

    /// Trakt's exact title matches for each kind, which its exact search answers one kind at a time.
    private func exactEntries(
        _ query: String,
        kinds: [DiscoveryKind],
        filters: DiscoveryFilters,
        limit: Int
    ) async -> [DiscoveryEntry] {
        var entries: [DiscoveryEntry] = []
        for kind in kinds {
            guard let page = try? await client.paged(
                .discovery(.exactSearch(query: query, kinds: [kind], filters: filters, page: 1, limit: limit)),
                page: 1,
                as: DiscoveryEntry.self
            ) else { continue }
            entries.append(contentsOf: page.items)
        }
        return entries
    }

    /// The Trakt title a TMDB id names, which a card's Seerr state is looked up by.
    package func item(tmdbID: Int, kind: DiscoveryKind) async throws -> DiscoveryItem {
        guard account.isConnected else { throw TraktError.signedOut }
        let entries = try await client.send(.discovery(.tmdb(id: tmdbID, kind: kind)), as: [DiscoveryEntry].self)
        guard let entry = entries.first(where: { $0.item.kind == kind }) ?? entries.first else { throw TraktError.notFound }
        return entry.item.withKind(kind)
    }

    private static func items(of page: TraktPage<DiscoveryEntry>) -> TraktPage<DiscoveryItem> {
        TraktPage(items: page.items.map(\.item), page: page.page, pageCount: page.pageCount, itemCount: page.itemCount)
    }

    // MARK: - A title's page

    /// Everything a title's page shows, read at once, each part left out when Trakt has nothing for it.
    package func detail(_ item: DiscoveryItem) async throws -> DiscoveryDetail {
        guard account.isConnected else { throw TraktError.signedOut }
        if let cached = details[item.id], Date().timeIntervalSince(cached.at) < Self.detailLifetime { return cached.detail }
        let id = item.pathID
        guard !id.isEmpty else { throw TraktError.invalidItem }
        let started = generation
        let subject = Self.subject(of: item)
        let mediaKind: TraktMediaKind = item.kind == .movie ? .movie : .show
        let region = Self.region
        let language = Self.languageCode

        async let title = optional { try await self.client.send(.discovery(.title(item.kind, id: id)), as: DiscoveryItem.self) }
        async let ratings = optional {
            try await self.client.send(.ratings(kind: mediaKind, ids: item.ids, season: nil, number: nil, showID: nil), as: TraktRatings.self)
        }
        async let stats = community(subject) { try await self.client.send(.community(.stats($0)), as: TraktTitleStats.self) }
        async let sentiments = community(subject) { try await self.client.send(.community(.sentiments($0)), as: TraktSentiments.self) }
        async let watching = community(subject) { try await self.client.send(.community(.watching($0)), as: [TraktUser].self) }
        async let comments = community(subject) {
            try await self.client.paged(
                .community(.comments($0, sort: .likes, page: 1, limit: Self.commentPreviewCount)),
                page: 1,
                as: TraktComment.self
            )
        }
        async let cast = optional { try await self.client.send(.discovery(.people(item.kind, id: id)), as: PeopleResponse.self) }
        async let videos = optional { try await self.client.send(.discovery(.videos(item.kind, id: id)), as: [DiscoveryVideo].self) }
        async let related = optional { try await self.client.send(.discovery(.related(item.kind, id: id, limit: Self.shelfLimit)), as: [DiscoveryItem].self) }
        async let watchingSources = optional { try await self.client.send(.discovery(.watchNow(item.kind, id: id, country: region)), as: [DiscoveryWatch].self) }
        async let translations = optional {
            try await self.client.send(.discovery(.translations(item.kind, id: id, language: language)), as: [DiscoveryTranslation].self)
        }
        async let studios = optional { try await self.client.send(.discovery(.studios(item.kind, id: id)), as: [DiscoveryStudio].self) }
        async let aliases = optional { try await self.client.send(.discovery(.aliases(item.kind, id: id)), as: [DiscoveryAlias].self) }

        let loadedTitle = await title
        let loadedRatings = await ratings
        let loadedStats = await stats
        let loadedSentiments = await sentiments
        let loadedWatching = await watching
        let loadedComments = await comments
        let loadedCast = await cast
        let loadedVideos = await videos
        let loadedRelated = await related
        let loadedSources = await watchingSources
        let loadedTranslations = await translations
        let loadedStudios = await studios
        let loadedAliases = await aliases
        let detail = DiscoveryDetail(
            item: (loadedTitle ?? item).withKind(item.kind),
            scores: loadedRatings?.scores ?? [],
            distribution: loadedRatings?.traktDistribution,
            stats: loadedStats,
            sentiments: loadedSentiments,
            watching: loadedWatching ?? [],
            comments: loadedComments?.items ?? [],
            commentCount: max(loadedStats?.comments ?? 0, loadedComments?.itemCount ?? 0),
            cast: Array((loadedCast?.cast ?? []).prefix(Self.castCount)),
            videos: loadedVideos ?? [],
            related: (loadedRelated ?? []).map { $0.withKind(item.kind) },
            whereToWatch: loadedSources ?? [],
            translation: (loadedTranslations ?? []).first { $0.language == language } ?? loadedTranslations?.first,
            studios: (loadedStudios ?? []).filter { !$0.name.isEmpty },
            aliases: (loadedAliases ?? []).filter { !$0.title.isEmpty },
            subject: subject
        )
        if started == generation { details[item.id] = (detail, Date()) }
        return detail
    }

    private struct PeopleResponse: Decodable, Sendable {
        let cast: [DiscoveryCastMember]
    }

    // MARK: - A person's page

    /// A person, their biography, and the movies and shows Trakt credits them with.
    package func person(id: Int) async throws -> DiscoveryPerson {
        guard account.isConnected else { throw TraktError.signedOut }
        async let profile = client.send(.discovery(.person(id: id)), as: DiscoveryPerson.self)
        async let movies = client.send(.discovery(.personMovies(id: id, limit: 30)), as: [DiscoveryEntry].self)
        async let shows = client.send(.discovery(.personShows(id: id, limit: 30)), as: [DiscoveryEntry].self)
        let person = try await profile
        let credits = ((try? await movies) ?? []).map { $0.item.withKind(.movie) }
        let series = ((try? await shows) ?? []).map { $0.item.withKind(.show) }
        return person.withCredits(movies: credits, shows: series)
    }

    // MARK: - The filter choices

    /// The genres, languages, countries and networks a filter sheet offers for `kind`, read once a day; a list Trakt does not
    /// answer is empty.
    package func options(kind: DiscoveryKind) async throws -> DiscoveryOptions {
        guard account.isConnected else { throw TraktError.signedOut }
        if let cached = optionsCache[kind], Date().timeIntervalSince(cached.at) < Self.optionsLifetime { return cached.options }
        async let genres = options(.genres(kind))
        async let languages = options(.languages(kind))
        async let countries = options(.countries(kind))
        async let networks = options(.networks)
        let loaded = DiscoveryOptions(genres: await genres, languages: await languages, countries: await countries, networks: await networks)
        if !(loaded.genres.isEmpty && loaded.languages.isEmpty && loaded.countries.isEmpty && loaded.networks.isEmpty) {
            optionsCache[kind] = (loaded, Date())
        }
        return loaded
    }

    private func options(_ route: DiscoveryRoute) async -> [DiscoveryOption] {
        do {
            return try await client.send(.discovery(route), as: [DiscoveryOption].self)
        } catch {
            if !(error is CancellationError) {
                MidgarLog.notice("Discover options not loaded: \(error.localizedDescription)", category: .trakt)
            }
            return []
        }
    }

    // MARK: - The Trakt watchlist

    /// Whether `item` is on the viewer's Trakt watchlist, read once in five minutes.
    package func watchlistContains(_ item: DiscoveryItem, refresh: Bool = false) async -> Bool {
        guard account.isConnected, let trakt = item.ids.trakt else { return false }
        return await watchlistIDs(item.kind, refresh: refresh).contains(trakt)
    }

    /// Puts `item` on the viewer's Trakt watchlist or takes it off, and tells the open screens on the main thread.
    package func setWatchlist(_ on: Bool, for item: DiscoveryItem) async throws {
        guard account.isConnected else { throw TraktError.signedOut }
        guard let trakt = item.ids.trakt else { throw TraktError.invalidItem }
        let ids = [TraktIDs(trakt: trakt)]
        try await client.sendVoid(.discovery(on ? .addToWatchlist(item.kind, ids: ids) : .removeFromWatchlist(item.kind, ids: ids)))
        if let cached = watchlists[item.kind] {
            watchlists[item.kind] = (on ? cached.ids.union([trakt]) : cached.ids.subtracting([trakt]), Date())
        }
        MidgarLog.notice("Trakt watchlist \(on ? "adds" : "removes") \(item.kind.rawValue) \(trakt)", category: .trakt)
        NotificationCenter.default.post(name: .traktWatchlistChanged, object: item)
    }

    private func watchlistIDs(_ kind: DiscoveryKind, refresh: Bool = false) async -> Set<Int> {
        if !refresh, let cached = watchlists[kind], Date().timeIntervalSince(cached.at) < Self.watchlistLifetime { return cached.ids }
        if let running = watchlistTasks[kind] { return await running.value ?? watchlists[kind]?.ids ?? [] }
        let started = generation
        let task = Task { await self.loadWatchlist(kind) }
        watchlistTasks[kind] = task
        let loaded = await task.value
        if started == generation {
            watchlistTasks[kind] = nil
            if let loaded { watchlists[kind] = (loaded, Date()) }
        }
        return loaded ?? watchlists[kind]?.ids ?? []
    }

    private func loadWatchlist(_ kind: DiscoveryKind) async -> Set<Int>? {
        do {
            var ids = Set<Int>()
            for page in 1...Self.watchlistPages {
                let result = try await client.paged(
                    .discovery(.watchlist(kind, page: page, limit: Self.watchlistPageSize)),
                    page: page,
                    as: DiscoveryEntry.self
                )
                ids.formUnion(result.items.compactMap(\.item.ids.trakt))
                if result.items.isEmpty { break }
                if let pageCount = result.pageCount {
                    if page >= pageCount { break }
                } else if result.items.count < Self.watchlistPageSize {
                    break
                }
            }
            return ids
        } catch {
            MidgarLog.notice("Trakt watchlist not loaded: \(error.localizedDescription)", category: .trakt)
            return nil
        }
    }

    /// Hides `item` from the viewer's Trakt recommendations, which the next feed reads again.
    package func notInterested(_ item: DiscoveryItem) async throws {
        guard account.isConnected else { throw TraktError.signedOut }
        let id = item.pathID
        guard !id.isEmpty else { throw TraktError.invalidItem }
        try await client.sendVoid(.discovery(.notInterested(item.kind, id: id)))
        MidgarLog.notice("Trakt recommendation dismissed for \(item.id)", category: .trakt)
        generation += 1
        feeds = [:]
        NotificationCenter.default.post(name: .discoveryChanged, object: item)
    }

    // MARK: - Requests

    /// How many of the viewer's Seerr requests are pending, approved or downloading; zero without Seerr.
    package func activeRequestCount() async -> Int {
        guard SeerrAccount.shared.isConnected else { return 0 }
        let entries = (try? await SeerrRequests.shared.load(scope: .mine)) ?? []
        return entries.filter { $0.availability.isOnItsWay }.count
    }

    // MARK: - Bookkeeping

    /// Forgets one title's page, so Ctrl+R reads that page again without dropping every shelf.
    package func invalidate(_ item: DiscoveryItem) {
        details[item.id] = nil
    }

    /// Forgets everything kept for the viewer who was connected.
    package func forgetAll() {
        generation += 1
        feeds = [:]
        details = [:]
        optionsCache = [:]
        watchlists = [:]
        watchlistTasks.values.forEach { $0.cancel() }
        watchlistTasks = [:]
    }

    // MARK: - Helpers

    private static func clamped(_ limit: Int) -> Int {
        min(max(limit, 1), 100)
    }

    private static func feedKey(kind: DiscoveryKind, filters: DiscoveryFilters) -> String {
        [
            kind.rawValue,
            filters.genres.sorted().joined(separator: ","),
            filters.decade.rawValue,
            String(filters.minimumRating),
            filters.runtime.rawValue,
            filters.language ?? "",
            filters.country ?? "",
            filters.network ?? "",
        ].joined(separator: "|")
    }

    private static func subject(of item: DiscoveryItem) -> TraktCommunitySubject? {
        guard let id = item.ids.trakt else { return nil }
        switch item.kind {
        case .movie: return .movie(id: id, slug: item.ids.slug)
        case .show: return .show(id: id, slug: item.ids.slug)
        }
    }

    /// The viewer's country, which where-to-watch is answered for.
    private static var region: String {
        Locale.current.region?.identifier.lowercased() ?? "us"
    }

    /// The viewer's language, which a title's translation is asked for.
    private static var languageCode: String {
        Locale.current.language.languageCode?.identifier.lowercased() ?? "en"
    }

    private func optional<T: Sendable>(_ work: @escaping @MainActor () async throws -> T) async -> T? {
        do {
            return try await work()
        } catch {
            if !(error is CancellationError) {
                MidgarLog.notice("Discover part not loaded: \(error.localizedDescription)", category: .trakt)
            }
            return nil
        }
    }

    private func community<T: Sendable>(
        _ subject: TraktCommunitySubject?,
        _ work: @escaping @MainActor (TraktCommunitySubject) async throws -> T
    ) async -> T? {
        guard let subject else { return nil }
        do {
            return try await work(subject)
        } catch {
            if !(error is CancellationError) {
                MidgarLog.notice("Discover community part not loaded: \(error.localizedDescription)", category: .trakt)
            }
            return nil
        }
    }
}
