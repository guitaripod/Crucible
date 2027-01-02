import Foundation
import MidgarCore

/// Loads and arranges the content of Home: `/hubs` bucketed and filtered into a `HomeArrangement`,
/// with the cold-launch snapshot as the instant first paint and as the fallback when a refresh
/// fails. The screen owns presentation (skeletons, error and empty states) and asks the feed for
/// content; a failed `refresh()` leaves whatever content the feed already holds.
@MainActor
package final class HomeFeed {
    package struct Environment {
        package var fetchHubs: @Sendable () async throws -> PlexMediaContainer
        package var fetchRecentlyAdded: @Sendable () async throws -> PlexMediaContainer
        package var loadSnapshot: () -> HomeSnapshot?
        package var saveSnapshot: (HomeSnapshot) -> Void
        package var machineIdentifier: () -> String?
        package var excludedLibraries: () -> Set<Int>
        package var now: () -> Date
        package var budget: () -> TonightBudget

        package init(
            fetchHubs: @escaping @Sendable () async throws -> PlexMediaContainer,
            fetchRecentlyAdded: @escaping @Sendable () async throws -> PlexMediaContainer,
            loadSnapshot: @escaping () -> HomeSnapshot?,
            saveSnapshot: @escaping (HomeSnapshot) -> Void,
            machineIdentifier: @escaping () -> String?,
            excludedLibraries: @escaping () -> Set<Int>,
            now: @escaping () -> Date,
            budget: @escaping () -> TonightBudget = { .any }
        ) {
            self.fetchHubs = fetchHubs
            self.fetchRecentlyAdded = fetchRecentlyAdded
            self.loadSnapshot = loadSnapshot
            self.saveSnapshot = saveSnapshot
            self.machineIdentifier = machineIdentifier
            self.excludedLibraries = excludedLibraries
            self.now = now
            self.budget = budget
        }

        package static func live(api: APIClient) -> Environment {
            Environment(
                fetchHubs: { try await EssentialsCenter.hubs(api: api) },
                fetchRecentlyAdded: { try await api.requestContainer(.recentlyAdded(start: 0, size: SurpriseMe.recentlyAddedPoolSize)) },
                loadSnapshot: { HomeSnapshotStore.loadSync() },
                saveSnapshot: { HomeSnapshotStore.save($0) },
                machineIdentifier: { ServerBootstrap.connection()?.machineIdentifier },
                excludedLibraries: { LibraryVisibility.excluded },
                now: { Date() },
                budget: { TonightBudgetStore.current() }
            )
        }
    }

    package private(set) var arrangement = HomeArrangement()
    /// The titles that take turns at the top of Home on iPhone and iPad.
    package private(set) var stage = HomeStage()
    package private(set) var cachedArt: [String: String] = [:]
    private var fetched = HomeBuckets()
    private var mediaByID: [String: PlexMetadata] = [:]
    private let environment: Environment
    /// Hears the rows as the viewer sees them each time they come from the server or move on here, for what shows them outside
    /// the app. What a cold launch paints from its snapshot is not told.
    package var onRows: ((HomeBuckets) -> Void)?

    package init(environment: Environment) {
        self.environment = environment
    }

    package convenience init(api: APIClient) {
        self.init(environment: .live(api: api))
    }

    /// Nothing to offer at all. A budget that sets every title aside leaves Home with content, which `arrangement.nothingFits` reports.
    package var isEmpty: Bool { !arrangement.hasContent }

    /// Every title the last load listed, in rows the viewer hides too.
    package var fetchedItems: [PlexMetadata] { fetched.continueWatching + fetched.onDeck + fetched.recent }

    /// What the server says to watch next, in rows the viewer hides too: what is in progress and each show's next episode.
    package var nextUpItems: [PlexMetadata] { fetched.continueWatching + fetched.onDeck }

    package func item(id: String) -> PlexMetadata? {
        mediaByID[id]
    }

    package func heroModel(for item: PlexMetadata, bucket: HomeBucket = .hero, continuing: Bool = false) -> HomeHeroModel {
        HomeHeroModel(item: item, eyebrow: arrangement.title(for: bucket), cachedArt: cachedArt, continuing: continuing)
    }

    /// Fills the feed from the last saved snapshot when it belongs to the connected server and has
    /// cards. Returns whether anything was loaded.
    @discardableResult
    package func hydrateFromSnapshot() -> Bool {
        guard let machineID = environment.machineIdentifier(),
              let snapshot = environment.loadSnapshot(),
              snapshot.machineIdentifier == machineID,
              !snapshot.cards.isEmpty else { return false }
        cachedArt = HomeBuckets.cachedArt(in: snapshot)
        arrange(HomeBuckets(snapshot: snapshot))
        return true
    }

    /// Fetches `/hubs` and applies it, with what the viewer just watched here laid over an answer from before the server heard
    /// of it; throws, leaving the current content untouched, when the request fails or the calling task was cancelled meanwhile.
    package func refresh() async throws {
        let overlay = await PlaybackOverlay.begin()
        let container = try await environment.fetchHubs()
        let left = await overlay.titles()
        try Task.checkCancellation()
        apply(container: container, left: left)
    }

    /// Moves Continue Watching and Up Next on past what the viewer just watched, for a Home that comes back from the player.
    package func apply(left: [LeftTitle]) {
        guard !left.isEmpty else { return }
        setContent(fetched.applying(left))
    }

    /// The card that stands for a title the viewer left, where a Home with a cursor puts it: the title itself, or its show's
    /// next episode.
    package func place(of left: LeftTitle) -> (id: String, bucket: HomeBucket)? {
        for bucket in [HomeBucket.continueWatching, .upNext] {
            if let card = arrangement.shelf(for: bucket).first(where: { HomeBuckets.stands($0, for: left) }) { return (card.id, bucket) }
        }
        return nil
    }

    /// Applies an already fetched `/hubs` response and saves it as the cold-launch snapshot.
    package func apply(container: PlexMediaContainer, left: [LeftTitle] = []) {
        let visible = setContent(HomeBuckets(hubs: container.Hub).applying(left))
        let kits = (visible.continueWatching + visible.onDeck + visible.recent).map(\.artKit)
        MidgarLog.info(
            "Home loaded: cw=\(visible.continueWatching.count) od=\(visible.onDeck.count) ra=\(visible.recent.count) "
                + "logos=\(kits.count { $0?.logo != nil }) colours=\(kits.count { $0?.light != nil })",
            category: .networking
        )
        environment.saveSnapshot(HomeSnapshot(
            schema: HomeSnapshotStore.schemaVersion,
            machineIdentifier: environment.machineIdentifier() ?? "",
            savedAt: Int(environment.now().timeIntervalSince1970),
            cards: visible.snapshotCards()
        ))
    }

    /// Re-derives the arrangement from the last fetched content after the library choice, the Home rows or tonight's
    /// budget changed.
    package func reapplyLibraryVisibility() {
        setContent(fetched)
    }

    /// Picks a title for Surprise Me from a fresh recently-added fetch plus the recent items on
    /// screen, keeping to tonight's budget. A failed fetch falls back to the on-screen items alone; when they hold nothing either,
    /// the failure is thrown as `SurpriseMe.LookupFailure` instead of reporting an empty library.
    /// Throws `CancellationError` if cancelled.
    package func surprise(_ kind: SurpriseMe.Kind) async throws -> SurpriseMe.Target? {
        var pool = arrangement.recent
        var lookupError: Error?
        do {
            let container = try await environment.fetchRecentlyAdded()
            pool = HomeBuckets.visible(container.Metadata ?? [], excluding: environment.excludedLibraries()) + pool
        } catch {
            lookupError = error
            MidgarLog.error("Surprise Me fetch failed, using cached Home items: \(error.localizedDescription)", category: .networking)
        }
        try Task.checkCancellation()
        let budget = arrangement.budget
        let pick = SurpriseMe.pick(from: pool.filter { budget.fits($0, position: $0.resumeSecs) }, kind: kind)
        if pick == nil, let lookupError {
            throw SurpriseMe.LookupFailure(message: ConnectionError.message(for: lookupError))
        }
        return pick
    }

    /// The Clips feed for what Home holds now, with a fresh look at what was added to the server for titles not seen yet,
    /// inside tonight's budget. A failed fetch leaves the titles already on Home.
    package func clips() async -> [LibraryClip] {
        let arrangement = arrangement
        var started = arrangement.continueRail
        var next = arrangement.upNext
        if let hero = arrangement.hero {
            if arrangement.heroIsContinue { started.insert(hero, at: 0) } else { next.insert(hero, at: 0) }
        }
        var unwatched = arrangement.recent
        do {
            let container = try await environment.fetchRecentlyAdded()
            unwatched = HomeBuckets.visible(container.Metadata ?? [], excluding: environment.excludedLibraries()) + unwatched
        } catch {
            MidgarLog.error("Clips fetch failed, using Home's titles: \(error.localizedDescription)", category: .networking)
        }
        return LibraryClips.feed(
            continueWatching: started,
            upNext: next,
            unwatched: unwatched,
            budget: arrangement.budget,
            day: LibraryClips.day(of: environment.now())
        )
    }

    @discardableResult
    private func setContent(_ buckets: HomeBuckets) -> HomeBuckets {
        let visible = arrange(buckets)
        onRows?(visible)
        return visible
    }

    @discardableResult
    private func arrange(_ buckets: HomeBuckets) -> HomeBuckets {
        fetched = buckets
        let visible = buckets.visible(excluding: environment.excludedLibraries())
        mediaByID = Dictionary(
            (visible.continueWatching + visible.onDeck + visible.recent).map { ($0.id, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        arrangement = HomeArrangement(buckets: visible, rows: Set(HomeLayout.visibleRows()), budget: environment.budget())
        stage = HomeStage(arrangement: arrangement)
        return visible
    }
}
