import Foundation
import MidgarCore

/// Everything one library grid does apart from drawing: it reads the section page by page, tracks
/// the filter and sort options, the Continue item, Recently Watched, genres and the A–Z index, and
/// reports each change through `onUpdate` so the screen can redraw. Both the iPhone and the Apple TV
/// grids drive their UI from it.
@MainActor
package final class LibraryGridModel {
    package typealias PageCompletion = @MainActor @Sendable () -> Void
    package typealias PageIndexAction = @MainActor @Sendable (Int) -> Void

    package enum ContentState: Equatable, Sendable {
        case content
        case loading
        case failed(message: String)
        case noMatches
        case empty
    }

    package enum Update: Sendable {
        case optionsChanged
        case contentState
        case pageLoaded
        case pageFailed
        case continueItem
        case recents
        case genres
        case facets
        case alphabet
    }

    package let kind: LibraryGridKind
    package let sectionId: String
    package let offersContinueBanner: Bool
    package var onUpdate: (@MainActor (Update) -> Void)?

    package private(set) var options = LibraryGridOptions()
    package private(set) var genres: [LibraryGenre] = []
    package private(set) var facetChoices: [LibraryFacet: [LibraryFacetChoice]] = [:]
    package private(set) var pager = LibraryGridPager()
    package private(set) var contentState = ContentState.content
    package private(set) var continueItem: PlexMetadata?
    package private(set) var recentItems: [PlexMetadata] = []
    package private(set) var hasLoadedRecents = false
    package private(set) var alphabet: LibraryAlphabetIndex?

    private let api: APIClient
    private let store: (any LibraryOptionsStoring)?
    private let forYou: ForYouListing
    private var loadTask: Task<Void, Never>?
    private var hubsTask: Task<Void, Never>?
    private var recentTask: Task<Void, Never>?
    private var alphabetTask: Task<Void, Never>?
    private var genresTask: Task<Void, Never>?
    private var facetsTask: Task<Void, Never>?
    private var isLoadingGenres = false

    /// `offersContinueBanner` is false for a screen that draws no Continue banner, so Recently Watched
    /// keeps the in-progress title instead of leaving it out.
    /// A `store` makes the grid come back with the sort and filters the viewer last chose for this section.
    package init(api: APIClient, sectionId: String, kind: LibraryGridKind, offersContinueBanner: Bool = true, store: (any LibraryOptionsStoring)? = nil, forYou: ForYouStore? = nil) {
        self.api = api
        self.forYou = ForYouListing(api: api, sectionId: sectionId, kind: kind, store: forYou ?? .shared)
        self.store = store
        if let saved = store?.options(forSection: sectionId) { options = saved }
        self.sectionId = sectionId
        self.kind = kind
        self.offersContinueBanner = offersContinueBanner
        self.forYou.onNewTitles = { [weak self] in self?.showNewTitles() }
    }

    deinit {
        loadTask?.cancel()
        hubsTask?.cancel()
        recentTask?.cancel()
        alphabetTask?.cancel()
        genresTask?.cancel()
        facetsTask?.cancel()
    }

    package var gridIds: [String] { pager.ids }

    package func item(withId id: String) -> PlexMetadata? {
        pager.item(withId: id)
    }

    /// See `LibraryGridPager.takeChangedIds`.
    package func takeChangedIds() -> Set<String> { pager.takeChangedIds() }

    package func recentItem(withId id: String) -> PlexMetadata? {
        recentItems.first { $0.id == id }
    }

    /// Hidden while a filter narrows the grid, and without whatever the Continue banner already offers.
    package var visibleRecents: [PlexMetadata] {
        RecentlyWatched.visible(
            recentItems,
            continueItem: offersContinueBanner ? continueItem : nil,
            kind: kind,
            isFiltering: options.isFiltering
        )
    }

    /// Whether the A–Z index lines up with what is loaded: title-ascending, unfiltered, and the
    /// server's letter counts are usable.
    package var offersAlphabetJump: Bool {
        options.allowsAlphabetJump && alphabet?.isUsable == true && !pager.ids.isEmpty
    }

    package func letter(atGridIndex index: Int) -> String? {
        alphabet?.letter(atOffset: index)
    }

    /// `visibleGridIndex` is where the user is in the grid; a deeply scrolled grid refreshes around it. One in the For You order
    /// takes up a new order only here, when it is back on screen at its top after a while.
    package func appear(visibleGridIndex: Int = 0) {
        if genres.isEmpty { loadGenres() }
        if facetChoices.isEmpty { loadFacets() }
        loadHubs()
        loadRecentlyWatched()
        if alphabet == nil { loadAlphabet() }
        if pager.hasLoaded, options.isForYou, visibleGridIndex == 0, forYou.isDue {
            fetchPage(offset: 0, size: LibraryGridPager.pageSize, settling: .reopen, then: nil)
        } else if pager.hasLoaded {
            reloadLoadedPages(anchor: visibleGridIndex)
        } else {
            loadPage(offset: 0)
        }
    }

    /// Cancels the page fetch in flight. A first page that never arrived leaves nothing to show, so
    /// the loading state is dropped rather than left spinning until the next `appear()`.
    package func disappear() {
        loadTask?.cancel()
        pager.endFetch()
        if contentState == .loading { contentState = .content }
    }

    /// Reads again what the server changed while the grid is on screen, around `anchor`, without collapsing the pages loaded.
    /// A page already on its way is left to arrive, since it brings the server's current titles and may be the one a jump
    /// to a letter scrolls to.
    package func serverChanged(anchor: Int) {
        loadHubs()
        loadRecentlyWatched()
        guard pager.hasLoaded, !pager.isLoading else { return }
        reloadLoadedPages(anchor: anchor)
        if options.isForYou { forYou.serverChanged() }
    }

    /// Titles that came to the server took their places in the For You order. They are drawn while the grid is at its first
    /// pages; further down they would push what is on screen, so they wait for the next visit.
    private func showNewTitles() {
        guard options.isForYou, pager.hasLoaded, !pager.isLoading, case .refetchLoaded(let size) = pager.reloadPlan(anchor: 0) else { return }
        fetchPage(offset: 0, size: size, then: nil)
    }

    package func refreshAll() {
        loadHubs()
        loadRecentlyWatched()
        loadAlphabet()
        fetchPage(offset: 0, size: LibraryGridPager.pageSize, settling: .renew, then: nil)
    }

    /// Where this library's ratings come from, as far as its loaded titles tell.
    package var ratingSources: LibraryRatingSources.Sources {
        LibraryRatingSources.shared.sources(for: sectionId)
    }

    package func loadPage(offset: Int) {
        fetchPage(offset: offset, size: LibraryGridPager.pageSize, then: nil)
    }

    /// The titles from `offset` in the order chosen, from the server's own listing or the For You order's.
    private func titles(offset: Int, size: Int, settling: ForYouListing.Settling = .hold) async throws -> ForYouListing.Page {
        if options.isForYou { return try await forYou.page(options.filterItems, offset: offset, size: size, settling: settling) }
        let container = try await api.requestContainer(options.endpoint(sectionId: sectionId, start: offset, size: size))
        return .init(items: container.Metadata ?? [], total: container.totalSize ?? 0)
    }

    /// `settling` is what a first page does to a For You order already on screen.
    package func fetchPage(offset: Int, size: Int, settling: ForYouListing.Settling = .hold, then completion: PageCompletion?) {
        loadTask?.cancel()
        pager.beginFetch()
        if offset == 0 { showLoadingState() }
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let page = try await titles(offset: offset, size: size, settling: settling)
                guard !Task.isCancelled else { return }
                pager.apply(items: page.items, offset: offset, totalSize: page.total)
                LibraryRatingSources.shared.note(page.items, section: sectionId)
                contentState = settledContentState
                onUpdate?(.pageLoaded)
                completion?()
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.error("\(kind.logName) page fetch failed section=\(sectionId) offset=\(offset): \(error.localizedDescription)", category: .networking)
                pager.endFetch()
                if pager.ids.isEmpty { contentState = .failed(message: ConnectionError.message(for: error)) }
                onUpdate?(.pageFailed)
            }
        }
    }

    /// Brings watched and progress state up to date on return without collapsing pagination or the
    /// scroll position: see `LibraryGridPager.reloadPlan(anchor:)`.
    package func reloadLoadedPages(anchor: Int = 0) {
        switch pager.reloadPlan(anchor: anchor) {
        case .refetchLoaded(let size):
            fetchPage(offset: 0, size: size, then: nil)
        case .refreshWindow(let offset, let size):
            refreshWindow(offset: offset, size: size)
        }
    }

    private func refreshWindow(offset: Int, size: Int) {
        loadTask?.cancel()
        pager.beginFetch()
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let items = options.isForYou
                    ? try await forYou.window(offset: offset, size: size)
                    : try await titles(offset: offset, size: size).items
                guard !Task.isCancelled else { return }
                pager.merge(items: items)
                onUpdate?(.pageLoaded)
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.error("\(kind.logName) window refresh failed section=\(sectionId) offset=\(offset): \(error.localizedDescription)", category: .networking)
                pager.endFetch()
                onUpdate?(.pageFailed)
            }
        }
    }

    package func loadNextPageIfNeeded(near index: Int) {
        guard pager.shouldLoadNextPage(near: index) else { return }
        fetchPage(offset: pager.serverOffset, size: LibraryGridPager.laterPageSize, then: nil)
    }

    /// Reads the section's genres unless a read is already in flight; `appear()` retries it while the list is empty.
    package func loadGenres() {
        guard !isLoadingGenres else { return }
        isLoadingGenres = true
        genresTask = Task { [weak self] in
            guard let self else { return }
            defer { isLoadingGenres = false }
            do {
                let container = try await api.requestContainer(.sectionGenres(sectionId: sectionId))
                guard !Task.isCancelled else { return }
                genres = (container.Directory ?? []).compactMap { directory in
                    guard let key = directory.key, let title = directory.title else { return nil }
                    return LibraryGenre(key: key, title: title)
                }
                onUpdate?(.genres)
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.error("\(kind.logName) genres fetch failed section=\(sectionId): \(error.localizedDescription)", category: .networking)
            }
        }
    }

    /// The facets worth filtering by: those the library holds more than one value for.
    package var availableFacets: [LibraryFacet] {
        LibraryFacet.allCases.filter { (facetChoices[$0]?.count ?? 0) > 1 }
    }

    /// Reads the values the section holds for each facet. A facet the server cannot list is left out; `appear()` tries again while none has loaded.
    package func loadFacets() {
        facetsTask?.cancel()
        facetsTask = Task { [weak self] in
            guard let self else { return }
            var loaded: [LibraryFacet: [LibraryFacetChoice]] = [:]
            for facet in LibraryFacet.allCases {
                do {
                    let container = try await api.requestContainer(.sectionFacet(sectionId: sectionId, facet: facet.queryName))
                    guard !Task.isCancelled else { return }
                    loaded[facet] = (container.Directory ?? []).compactMap { directory in
                        guard let key = directory.key, let title = directory.title else { return nil }
                        return LibraryFacetChoice(key: key, title: title)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    MidgarLog.error("\(kind.logName) \(facet.queryName) values fetch failed section=\(sectionId): \(error.localizedDescription)", category: .networking)
                }
            }
            facetChoices = loaded
            onUpdate?(.facets)
        }
    }

    package func setFacet(_ facet: LibraryFacet, _ key: String?) {
        update { $0.facets[facet] = key }
    }

    package func selectChip(_ filter: LibraryWatchFilter) {
        update { $0 = $0.selectingChip(filter) }
    }

    package func setWatch(_ filter: LibraryWatchFilter) {
        update { $0.watch = filter }
    }

    package func setSort(_ key: String) {
        update { $0.sort = key }
    }

    package func setGenre(_ key: String?) {
        update { $0.genre = key }
    }

    package func clearFilters() {
        update { $0 = $0.clearingFilters() }
    }

    /// Brings the item at `letter`'s offset into reach. `scrollTo` receives the grid index to show;
    /// when that part of the section is not loaded yet it is called once the pages up to it have arrived.
    package func jump(to letter: String, scrollTo: @escaping PageIndexAction) {
        guard let alphabet, let offset = alphabet.offset(for: letter) else { return }
        switch pager.jumpPlan(toOffset: offset) {
        case .scroll(let index):
            scrollTo(index)
        case .loadThenScroll(let size):
            MidgarLog.info("\(kind.logName) A–Z jump letter=\(letter) offset=\(offset) loading \(size)", category: .ui)
            fetchPage(offset: pager.serverOffset, size: size) { [weak self] in
                scrollTo(self?.pager.index(ofOffset: offset) ?? offset)
            }
        }
    }

    package func setWatched(ratingKey: String, watched: Bool) {
        let anchor = pager.ids.firstIndex(of: ratingKey) ?? 0
        Task { [weak self] in
            guard let self else { return }
            do {
                try await WatchedService.setWatched(watched, ratingKey: ratingKey, api: api)
            } catch {
                await api.invalidateCache()
            }
            reloadLoadedPages(anchor: anchor)
            loadHubs()
            loadRecentlyWatched()
        }
    }

    private var settledContentState: ContentState {
        guard pager.ids.isEmpty else { return .content }
        return options.isFiltering ? .noMatches : .empty
    }

    private func showLoadingState() {
        guard pager.ids.isEmpty else { return }
        contentState = .loading
        onUpdate?(.contentState)
    }

    private func update(_ change: (inout LibraryGridOptions) -> Void) {
        var next = options
        change(&next)
        guard next != options else { return }
        options = next
        store?.save(next, forSection: sectionId)
        MidgarLog.info("\(kind.logName) options sort=\(next.sort) genre=\(next.genre ?? "-") filter=\(next.watch.rawValue)", category: .ui)
        onUpdate?(.optionsChanged)
        fetchPage(offset: 0, size: LibraryGridPager.pageSize, settling: .reopen, then: nil)
    }

    private func loadHubs() {
        hubsTask?.cancel()
        hubsTask = Task { [weak self] in
            guard let self else { return }
            do {
                let container = try await api.requestContainer(.sectionHubs(sectionId: sectionId))
                guard !Task.isCancelled else { return }
                let next = LibraryContinue.select(from: container.Hub ?? [])
                guard LibraryContinue.differs(next, from: continueItem) else { return }
                continueItem = next
                onUpdate?(.continueItem)
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.error("\(kind.logName) hubs fetch failed section=\(sectionId): \(error.localizedDescription)", category: .networking)
            }
        }
    }

    private func loadRecentlyWatched() {
        recentTask?.cancel()
        recentTask = Task { [weak self] in
            guard let self else { return }
            let items = await RecentlyWatched.load(api: api, sectionId: sectionId, groupingByShow: kind.groupsHistoryByShow)
            guard !Task.isCancelled else { return }
            let isFirstLoad = !hasLoadedRecents
            hasLoadedRecents = true
            guard isFirstLoad || RecentlyWatched.differs(items, from: recentItems) else { return }
            recentItems = items
            onUpdate?(.recents)
        }
    }

    private func loadAlphabet() {
        alphabetTask?.cancel()
        alphabetTask = Task { [weak self] in
            guard let self else { return }
            do {
                let response: LibraryFirstCharacterResponse = try await api.request(.sectionFirstCharacter(sectionId: sectionId))
                guard !Task.isCancelled else { return }
                alphabet = LibraryAlphabetIndex(entries: response.MediaContainer.Directory ?? [])
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.error("\(kind.logName) firstCharacter fetch failed section=\(sectionId): \(error.localizedDescription)", category: .networking)
                alphabet = LibraryAlphabetIndex(entries: [])
            }
            onUpdate?(.alphabet)
        }
    }
}
