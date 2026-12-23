import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// The Discover feed (`TVDiscoveryViewController`): one screen for movies and shows, Trakt's trending title as its hero,
/// then the shelves Trakt sends in their own order, each card carrying its chart place, its score and where the viewer's
/// server has it. Trakt's account is the screen's gate, never the destination's: without it the feed explains itself and
/// offers to connect. A request made anywhere redraws the badges without re-reading the feed; only a refresh does that.
@MainActor
final class DiscoverScreen: ScreenView {
    private static let feedLifetime: TimeInterval = 5 * 60
    private static let seedCount = 6

    private let api: APIClient
    private let backdrop = BackdropView()
    private let hero = HeroInfoView()
    private let actions = DetailActionRow()
    private let page = PageView()
    private let heroRoom = SpacerView(height: 0)
    private let chrome = DiscoverChrome()
    private let topEdge = SoftTopEdgeView()
    private let state = StateView()
    private let skeletons = [SkeletonShelfView(style: .poster), SkeletonShelfView(style: .poster)]
    private let availability: DiscoverAvailabilityLoader

    private var kind = ViewChoices.load("discover.kind", fallback: DiscoveryKind.movie) {
        didSet { ViewChoices.save(kind, key: "discover.kind") }
    }
    private var filters = ViewChoices.loadJSON("discover.filters", fallback: DiscoveryFilters()) {
        didSet { ViewChoices.saveJSON(filters, key: "discover.filters") }
    }
    private var feed: DiscoveryFeed?
    private var options: DiscoveryOptions?
    private var requestCount = 0
    private var failure: String?
    private var lastLoaded: Date?
    private var isLoading = true
    private var isTraktUnavailable = false
    private var shelves: [String: DiscoverShelfRow] = [:]
    private var heroEntry: DiscoveryEntry?
    private var watchlisted = false
    private var pendingHeroFocus = false
    private var wasConnected = false
    private var liveTask: Task<Void, Never>?
    private var optionsTask: Task<Void, Never>?
    private var requestTask: Task<Void, Never>?
    private var watchlistTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var mapTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var accountObserver: UUID?

    private var coverWatch: CoverWatch?

    init(api: APIClient) {
        self.api = api
        availability = DiscoverAvailabilityLoader(api: api)
        super.init()
        hero.onReveal = { [weak self] in
            guard let item = self?.heroEntry?.item else { return }
            CoverBook.shared.open($0 == .ratings ? .scores : .synopses, of: CoverSubject(item))
        }
        coverWatch = CoverWatch { [weak self] in self?.coversChanged() }
        [backdrop, page, topEdge, hero, actions, chrome, state].forEach(addSubview)
        skeletons.forEach { $0.count = 4 }
        chrome.isHidden = true
        state.isHidden = true
        actions.tint = Brand.trakt
        hero.eyebrowColor = Brand.traktOnArt
        page.onScroll = { [weak self] offset in self?.scrolled(offset) }
        availability.onChange = { [weak self] in self?.updateCards() }
        chrome.onKind = { [weak self] kind in self?.setKind(kind) }
        chrome.onGenre = { [weak self] slug in self?.selectGenre(slug) }
        chrome.onFilters = { [weak self] in self?.presentFilters() }
        chrome.onSearch = { [weak self] in self?.presentSearch() }
        chrome.onRequests = { [weak self] in self?.presentRequests() }
        render()
    }

    isolated deinit {
        liveTask?.cancel()
        optionsTask?.cancel()
        requestTask?.cancel()
        watchlistTask?.cancel()
        refreshTask?.cancel()
        mapTask?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
        if let accountObserver { TraktAccount.shared.stopObserving(accountObserver) }
    }

    override var preferredFocusView: View? {
        if !actions.isHidden { return actions.preferredFocusView }
        if !state.isHidden { return state }
        return page.isHidden ? nil : skeletons.first
    }

    override var remembersFocus: Bool { true }

    // MARK: - Appearing

    override func screenDidAppear() {
        startObserving()
        guard TraktAccount.shared.isConnected else {
            clearFeed()
            isLoading = true
            render()
            return
        }
        refreshRequestCount(refreshAvailability: feed != nil)
        ensureOptions()
        if feed == nil {
            isLoading = true
            load(force: false)
        } else if isStale {
            load(force: false)
        } else {
            render()
            loadWatchlist()
            resolveHeroAvailability()
        }
    }

    override func screenWillDisappear() {
        liveTask?.cancel()
        liveTask = nil
        optionsTask?.cancel()
        optionsTask = nil
        requestTask?.cancel()
        requestTask = nil
        watchlistTask?.cancel()
        watchlistTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        mapTask?.cancel()
        mapTask = nil
        availability.cancelAll()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        if let accountObserver { TraktAccount.shared.stopObserving(accountObserver) }
        accountObserver = nil
    }

    private var isStale: Bool {
        guard let feed else { return true }
        return Date().timeIntervalSince(feed.generatedAt) > Self.feedLifetime
    }

    /// Ctrl+R and the Retry of a failed refresh: Trakt is read again and so is Seerr's media map, then the feed is built
    /// on the fresh answers. The feed on screen stays until the new one arrives.
    func reload() {
        guard TraktAccount.shared.isConnected else {
            render()
            return
        }
        failure = nil
        applyChrome()
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            await DiscoveryAvailabilityBook.shared.refresh()
            guard !Task.isCancelled, let self else { return }
            self.load(force: true)
        }
    }

    // MARK: - Loading

    private func load(force: Bool, resetScroll: Bool = false) {
        guard TraktAccount.shared.isConnected else {
            render()
            return
        }
        liveTask?.cancel()
        if feed == nil {
            isLoading = true
            render()
        }
        if resetScroll { page.setOffset(.zero, animated: false) }
        let kind = kind
        let filters = filters
        liveTask = Task { [weak self] in
            do {
                let loaded = try await DiscoveryStore.shared.feed(kind: kind, filters: filters, force: force)
                guard !Task.isCancelled, let self, self.kind == kind, self.filters == filters else { return }
                self.adopt(loaded)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.fail(error)
            }
        }
    }

    private func adopt(_ loaded: DiscoveryFeed) {
        let firstPaint = feed == nil
        feed = loaded
        lastLoaded = Date()
        failure = nil
        isLoading = false
        isTraktUnavailable = false
        seedAvailability(loaded)
        render()
        if pendingHeroFocus || (firstPaint && !containsFocus) {
            pendingHeroFocus = false
            if let target = actions.preferredFocusView { window?.focus.focus(target, animated: false) }
        }
        loadWatchlist()
    }

    /// The first paint of the badges: what the availability book already knows for the hero and the first cards of every
    /// shelf, while only the hero is asked about now. Every other card asks as focus or the pointer reaches it.
    private func seedAvailability(_ feed: DiscoveryFeed) {
        let items = seededItems(of: feed)
        availability.reset()
        availability.seed(items)
        availability.load(items)
    }

    private func seededItems(of feed: DiscoveryFeed) -> [DiscoveryItem] {
        var items: [DiscoveryItem] = []
        if let hero = feed.hero?.item { items.append(hero) }
        for shelf in feed.shelves {
            items.append(contentsOf: shelf.entries.prefix(Self.seedCount).map(\.item))
        }
        return items
    }

    private func fail(_ error: Error) {
        isLoading = false
        if let trakt = error as? TraktError {
            switch trakt {
            case .signedOut, .unauthorized:
                TraktAccount.shared.tokenRefused()
                clearFeed()
                render()
                return
            case .notAvailable:
                clearFeed()
                isTraktUnavailable = true
                render()
                return
            default:
                break
            }
        }
        failure = error.localizedDescription
        render()
    }

    private func ensureOptions() {
        guard options == nil else { return }
        optionsTask?.cancel()
        let kind = kind
        optionsTask = Task { [weak self] in
            let loaded = try? await DiscoveryStore.shared.options(kind: kind)
            guard !Task.isCancelled, let self, self.kind == kind, let loaded,
                  !(loaded.genres.isEmpty && loaded.languages.isEmpty && loaded.countries.isEmpty && loaded.networks.isEmpty) else { return }
            self.options = loaded
            self.applyChrome()
        }
    }

    private func refreshRequestCount(refreshAvailability: Bool = false) {
        requestTask?.cancel()
        requestTask = Task { [weak self] in
            let count = await DiscoveryStore.shared.activeRequestCount()
            guard !Task.isCancelled, let self, count != self.requestCount else { return }
            self.requestCount = count
            self.applyChrome()
            if refreshAvailability { self.refreshAvailabilityMap() }
        }
    }

    // MARK: - Live state

    private func startObserving() {
        wasConnected = TraktAccount.shared.isConnected
        if accountObserver == nil {
            accountObserver = TraktAccount.shared.observe { [weak self] in self?.accountChanged() }
        }
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .traktWatchlistChanged, object: nil, queue: .main) { [weak self] note in
                let changed = (note.object as? DiscoveryItem)?.id
                Task { @MainActor [weak self] in
                    guard let self, let changed, changed == self.heroEntry?.item.id else { return }
                    self.loadWatchlist()
                }
            },
            center.addObserver(forName: .seerrRequestsChanged, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.requestsChanged() }
            },
            center.addObserver(forName: .discoveryChanged, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.load(force: true) }
            },
        ]
    }

    /// A connection that went away clears the feed, so the next account never sees it; a new connection asks for one.
    private func accountChanged() {
        let connected = TraktAccount.shared.isConnected
        if wasConnected, !connected {
            clearFeed()
            failure = nil
            isTraktUnavailable = TraktAccount.shared.status == .unavailable
            isLoading = true
        }
        wasConnected = connected
        if connected {
            isTraktUnavailable = false
            if feed == nil {
                isLoading = true
                load(force: false)
            }
        }
        render()
    }

    /// A request changed the server's answers: the strip counts them afresh and the media map is read again, then the
    /// hero and the cards the feed seeded ask for their new state through the bounded queue.
    private func requestsChanged() {
        refreshRequestCount()
        refreshAvailabilityMap()
    }

    /// Reads Seerr's media map again and asks about the hero and the seeded cards, so a request's new state shows without
    /// the feed itself being read again. The old badges stay on screen until the fresh answers land.
    private func refreshAvailabilityMap() {
        guard let feed else { return }
        let items = seededItems(of: feed)
        availability.reset()
        mapTask?.cancel()
        mapTask = Task { [weak self] in
            await DiscoveryAvailabilityBook.shared.refresh()
            guard !Task.isCancelled, let self else { return }
            self.availability.seed(items)
            self.availability.load(items)
        }
    }

    /// One title's answer read again on the way back from a page it was requested from, ahead of the queue.
    private func resolveHeroAvailability() {
        guard let item = heroEntry?.item else { return }
        availability.resolve(item, force: true)
    }

    private func loadWatchlist() {
        guard let item = heroEntry?.item, item.ids.trakt != nil, TraktAccount.shared.isConnected else {
            watchlisted = false
            updateHeroActions()
            return
        }
        watchlistTask?.cancel()
        watchlistTask = Task { [weak self] in
            let listed = await DiscoveryStore.shared.watchlistContains(item)
            guard !Task.isCancelled, let self, self.heroEntry?.item.id == item.id, listed != self.watchlisted else { return }
            self.watchlisted = listed
            self.updateHeroActions()
        }
    }

    // MARK: - Rendering

    private func render() {
        if isTraktUnavailable {
            presentAccount(.unavailable)
            return
        }
        let status = TraktAccount.shared.status
        guard case .connected = status else {
            presentAccount(status)
            return
        }
        applyChrome()
        chrome.isHidden = false
        if let feed {
            showFeed(feed)
        } else if isLoading || failure == nil {
            showSkeleton()
        } else if let failure {
            showFailure(failure)
        }
        setNeedsLayout()
    }

    private func applyChrome() {
        chrome.apply(kind: kind, filters: filters, options: options, requestCount: requestCount,
                     offlineText: failure == nil ? nil : DiscoveryCopy.offlineRefresh)
        setNeedsLayout()
    }

    private func showFeed(_ feed: DiscoveryFeed) {
        guard let entry = feed.hero, !feed.shelves.isEmpty else {
            showEmpty()
            return
        }
        heroEntry = entry
        configureHero(entry)
        var sections: [View] = [heroRoom]
        var used = Set<String>()
        for shelf in feed.shelves {
            let row = shelves[shelf.id] ?? makeRow()
            if shelves[shelf.id] == nil { shelves[shelf.id] = row }
            row.apply(shelf) { [weak self] id in self?.availability.state(for: id) ?? .unknown }
            sections.append(row.view)
            used.insert(shelf.id)
        }
        for (id, row) in shelves where !used.contains(id) {
            row.view.removeFromSuperview()
            shelves[id] = nil
        }
        page.setSections(sections)
        page.isHidden = false
        state.isHidden = true
        hero.isHidden = false
        actions.isHidden = false
        setNeedsLayout()
    }

    private func showSkeleton() {
        heroEntry = nil
        hero.configure(nil, animated: false)
        backdrop.show(nil, immediate: true)
        hero.isHidden = true
        actions.isHidden = true
        page.isHidden = false
        state.isHidden = true
        page.setSections([heroRoom] + skeletons)
        setNeedsLayout()
    }

    private func showEmpty() {
        heroEntry = nil
        hero.configure(nil, animated: false)
        backdrop.show(nil, immediate: true)
        hero.isHidden = true
        actions.isHidden = true
        page.isHidden = true
        state.isHidden = false
        let reset = filters.isActive
            ? StateView.Action(title: String(localized: "Reset Filters", comment: "Button that clears the Discover filters and shows the whole feed"),
                               handler: { [weak self] in self?.resetFilters() })
            : nil
        state.show(.empty(title: DiscoveryCopy.emptyTitle, message: DiscoveryCopy.emptyText, symbol: "sparkles", action: reset))
        setNeedsLayout()
    }

    private func showFailure(_ message: String) {
        heroEntry = nil
        hero.configure(nil, animated: false)
        backdrop.show(nil, immediate: true)
        hero.isHidden = true
        actions.isHidden = true
        page.isHidden = true
        state.isHidden = false
        state.show(.error(title: DiscoveryCopy.loadFailed, message: message,
                          retryTitle: String(localized: "Retry", comment: "Button that tries loading the Discover feed again"),
                          retry: { [weak self] in self?.load(force: true) }))
        setNeedsLayout()
    }

    /// The account states: the destination opens whatever Trakt says, and the feed is one action away when it is missing.
    private func presentAccount(_ status: TraktAccount.Status) {
        heroEntry = nil
        hero.configure(nil, animated: false)
        backdrop.show(nil, immediate: true)
        hero.isHidden = true
        actions.isHidden = true
        page.isHidden = true
        chrome.isHidden = true
        state.isHidden = false
        switch status {
        case .unavailable:
            state.show(.empty(title: TraktCopy.unavailable, message: nil, symbol: "sparkles", action: nil))
        case .restricted:
            state.show(.empty(title: TraktCopy.restricted, message: nil, symbol: "sparkles", action: nil))
        case .disconnected:
            state.show(.empty(title: DiscoveryCopy.connectTitle, message: DiscoveryCopy.connectStory, symbol: "sparkles",
                              action: connectAction(TraktCopy.connect)))
        case .needsReconnect:
            state.show(.empty(title: DiscoveryCopy.connectTitle, message: TraktCopy.needsReconnect, symbol: "sparkles",
                              action: connectAction(TraktCopy.reconnect)))
        case .connected:
            break
        }
        setNeedsLayout()
    }

    private func connectAction(_ title: String) -> StateView.Action {
        StateView.Action(title: title, handler: { [weak self] in self?.navigation?.push(TraktLinkScreen()) }, tint: Brand.trakt)
    }

    private func configureHero(_ entry: DiscoveryEntry) {
        let item = entry.item
        var meta = [DiscoveryCopy.rank(entry.rank ?? 1)]
        if let year = item.year { meta.append(String(year)) }
        if let format = item.formatText { meta.append(format) }
        if let genre = item.displayGenres.first { meta.append(genre) }
        var ratings: [HeroRating] = []
        if let score = item.visibleRating {
            ratings.append(HeroRating(mark: .brand("trakt", isWordmark: true), text: score.text,
                                      spoken: score.isCovered ? CoverCopy.spokenScores : "\(TraktCopy.name) \(score.text)", isCovered: score.isCovered))
        }
        let overview = item.visibleOverview
        var info = HeroInfo(eyebrow: DiscoveryCopy.heroEyebrow, title: item.title, metaParts: meta, ratings: ratings, synopsis: overview?.text, titleStyle: .title1)
        info.coversSynopsis = overview?.isCovered ?? false
        hero.configure(info, animated: false)
        backdrop.show(DiscoverArt.backdrop(item) ?? DiscoverArt.poster(item), immediate: false)
        updateHeroActions()
    }

    private func updateHeroActions() {
        guard let entry = heroEntry else { return }
        let item = entry.item
        let state = availability.state(for: item.id)
        let canWatchlist = TraktAccount.shared.isConnected && item.ids.trakt != nil
        actions.setActions([
            DetailAction(id: "discover.primary", title: DiscoverActions.requestTitle(state),
                         symbol: DiscoverActions.requestSymbol(state), isPrimary: true,
                         behaviour: .run { [weak self] in self?.openPrimary() }),
            DetailAction(id: "discover.watchlist", title: String(localized: "Watchlist", comment: "Button that saves a Discover title to the Trakt watchlist"),
                         symbol: watchlisted ? "bookmark.fill" : "bookmark", isEnabled: canWatchlist,
                         behaviour: .run { [weak self] in self?.toggleWatchlist() }),
        ])
        setNeedsLayout()
    }

    /// Availability answers land here, coalesced by the loader: the cards take their new badges and the hero its new
    /// primary, while the feed itself is not read again.
    private func updateCards() {
        for row in shelves.values {
            row.refresh { [weak self] id in self?.availability.state(for: id) ?? .unknown }
        }
        updateHeroActions()
    }

    private func coversChanged() {
        if let heroEntry { configureHero(heroEntry) }
        updateCards()
    }

    private func makeRow() -> DiscoverShelfRow {
        let row = DiscoverShelfRow(kind: kind)
        row.onOpen = { [weak self] item in
            guard let self else { return }
            DiscoverActions.open(item, api: self.api, from: self, availability: self.availability.state(for: item.id))
        }
        row.onPrimary = { [weak self] item in self?.primary(item) ?? false }
        row.onMenu = { [weak self] item, point, allowsNotInterested in
            self?.presentMenu(item, at: point, allowsNotInterested: allowsNotInterested)
        }
        row.onFocus = { [weak self, weak row] item in
            guard let self else { return }
            self.availability.load([item])
            if let row, self.page.sections.dropFirst().first === row.view { self.bringHeroBack() }
        }
        row.onHover = { [weak self] item in self?.availability.load([item]) }
        row.onSeeAll = { [weak self] chart in self?.openSeeAll(chart) }
        return row
    }

    // MARK: - Actions

    private func setKind(_ newKind: DiscoveryKind) {
        guard newKind != kind else { return }
        kind = newKind
        if newKind == .movie { filters.network = nil }
        options = nil
        optionsTask?.cancel()
        pendingHeroFocus = true
        clearFeed()
        isLoading = true
        page.setOffset(.zero, animated: false)
        render()
        ensureOptions()
        load(force: false)
    }

    /// One genre at a time on the feed: choosing the chosen chip again shows everything.
    private func selectGenre(_ slug: String?) {
        let wanted: Set<String>
        if let slug {
            wanted = filters.genres == [slug] ? [] : [slug]
        } else {
            wanted = []
        }
        guard filters.genres != wanted else { return }
        filters.genres = wanted
        applyChrome()
        load(force: false, resetScroll: true)
    }

    private func apply(filters applied: DiscoveryFilters) {
        guard applied != filters else { return }
        filters = applied
        applyChrome()
        load(force: false, resetScroll: true)
    }

    private func resetFilters() {
        guard filters.isActive else { return }
        filters = DiscoveryFilters()
        applyChrome()
        load(force: false, resetScroll: true)
    }

    private func presentFilters() {
        let screen = DiscoverFilterScreen(kind: kind, filters: filters, options: options, api: api) { [weak self] applied in
            self?.apply(filters: applied)
        }
        navigation?.push(screen)
    }

    private func presentSearch() {
        navigation?.push(DiscoverSearchScreen(api: api))
    }

    private func presentRequests() {
        navigation?.push(SeerrRequestsScreen(api: api))
    }

    private func openSeeAll(_ chart: DiscoveryChart) {
        navigation?.push(DiscoverGridScreen(api: api, title: chart.title, kind: kind, chart: chart, filters: filters))
    }

    private func openPrimary() {
        guard let item = heroEntry?.item else { return }
        let state = availability.state(for: item.id)
        if DiscoverCards.isRequestable(state) {
            DiscoverActions.request(item, api: api, from: self)
        } else {
            DiscoverActions.open(item, api: api, from: self, availability: state)
        }
    }

    private func toggleWatchlist() {
        guard let item = heroEntry?.item, item.ids.trakt != nil, TraktAccount.shared.isConnected else { return }
        watchlisted.toggle()
        updateHeroActions()
        DiscoverActions.toggleWatchlist(item, api: api, from: self) { [weak self] listed in
            guard let self, listed != self.watchlisted else { return }
            self.watchlisted = listed
            self.updateHeroActions()
        }
    }

    /// A card's hover button (`DiscoverActions.primary`).
    private func primary(_ item: DiscoveryItem) -> Bool {
        DiscoverActions.primary(item, api: api, from: self, availability: availability.state(for: item.id))
        return true
    }

    private func presentMenu(_ item: DiscoveryItem, at point: Point?, allowsNotInterested: Bool) {
        let changed: (() -> Void)? = allowsNotInterested ? { [weak self] in self?.load(force: true) } : nil
        DiscoverActions.menu(for: item, api: api, from: self, availability: availability.state(for: item.id), at: point,
                             allowsNotInterested: allowsNotInterested, onChange: changed)
    }

    private func clearFeed() {
        liveTask?.cancel()
        liveTask = nil
        feed = nil
        heroEntry = nil
        watchlisted = false
        lastLoaded = nil
        shelves.values.forEach { $0.view.removeFromSuperview() }
        shelves.removeAll()
        page.setSections([])
        availability.cancelAll()
    }

    // MARK: - Layout

    /// Focus on the first shelf brings the hero back, as Home does, so the shelf under it never hides what the viewer
    /// scrolled past.
    private func bringHeroBack() {
        guard page.offset > 0 else { return }
        page.setOffset(0, animated: true)
    }

    private func scrolled(_ offset: Float) {
        let fade = max(hero.frame.height + actions.frame.height + Theme.current.metrics.tv(40), 1)
        let heroOpacity = min(max(1 - offset / fade, 0), 1)
        hero.translation = Point(x: 0, y: -offset)
        actions.translation = Point(x: 0, y: -offset)
        hero.alpha = heroOpacity
        actions.alpha = heroOpacity
        topEdge.alpha = min(max(offset / Theme.current.metrics.tv(140), 0), 1)
        backdrop.dimming = min(max(offset / max(heroRoom.height, 1), 0), 1)
        rootView?.contentScrolled(offset: offset)
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        backdrop.frame = bounds
        page.frame = bounds
        let chromeHeight = chrome.isHidden ? 0 : chrome.sizeThatFits(Size(width: frame.width, height: 0)).height
        chrome.frame = Rect(x: 0, y: metrics.tabBarClearance, width: frame.width, height: chromeHeight)
        topEdge.frame = Rect(x: 0, y: 0, width: frame.width, height: metrics.tabBarClearance + chromeHeight + metrics.tv(24))
        let contentTop = chrome.isHidden ? metrics.tabBarClearance : chrome.frame.maxY
        page.topInset = contentTop + metrics.tv(20)
        state.frame = Rect(x: 0, y: contentTop, width: frame.width, height: max(frame.height - contentTop, 0))
        let showsHero = feed != nil && !page.isHidden && !actions.isHidden
        let heroHeight = max(metrics.heroHeight, min(frame.height * 0.46, frame.width * 0.30))
        if showsHero {
            hero.frame = Rect(x: metrics.sideMargin, y: contentTop + metrics.tv(24), width: frame.width - metrics.sideMargin * 2,
                              height: heroHeight * 0.62)
            let actionHeight = actions.sizeThatFits(Size(width: frame.width, height: 0)).height
            actions.frame = Rect(x: 0, y: hero.frame.maxY + metrics.tv(12), width: frame.width, height: actionHeight)
            heroRoom.height = max(heroHeight, metrics.tv(24) + hero.frame.height + metrics.tv(12) + actionHeight + metrics.tv(20))
        } else {
            heroRoom.height = 0
        }
        page.setNeedsLayout()
    }
}

extension DiscoverScreen: Reloadable {}
