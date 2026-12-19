import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// The Discover tab on Apple TV: Trakt's feed of one kind at a time, a featured title, the viewer's genre chips and filters,
/// and a shelf for every chart Trakt answers. Availability and requests change cards in place, so the feed never reloads to
/// show them.
final class TVDiscoverViewController: TVScreenViewController {
    enum Section: Hashable, Sendable {
        case controls
        case genres
        case notice
        case hero
        case actions
        case shelf(String)
    }

    enum HeroAction: String, Hashable, Sendable {
        case primary
        case watchlist
    }

    enum Item: Hashable, Sendable {
        case control(String)
        case genre(String)
        case notice
        case hero
        case action(HeroAction)
        case card(TVDiscoveryCardKey)
    }

    struct CardEntry: Hashable, Sendable {
        let entry: DiscoveryEntry
        let rank: Int?
        let delta: Int?
        let showsMovement: Bool
        let isRecommendation: Bool
    }

    typealias DataSource = UICollectionViewDiffableDataSource<Section, Item>
    typealias Snapshot = NSDiffableDataSourceSnapshot<Section, Item>

    enum ControlID {
        static let movies = "discover.kind.movies"
        static let shows = "discover.kind.shows"
        static let search = "discover.search"
        static let filters = "discover.filters"
        static let refresh = "discover.refresh"
        static let requests = "discover.requests"
        static let genrePrefix = "discover.genre."
    }

    static let allGenreSlug = "all"
    static let heroHeight: CGFloat = 320

    let env: TVAppEnvironment
    let api: APIClient
    var kind: DiscoveryKind = .movie
    var filters = DiscoveryFilters()
    var feed: DiscoveryFeed?
    var caches: [DiscoveryKind: TVDiscoveryCachedFeed] = [:]
    var options: [DiscoveryKind: DiscoveryOptions] = [:]
    var shelves: [String: DiscoveryShelf] = [:]
    var cards: [TVDiscoveryCardKey: CardEntry] = [:]
    var cardKeys: [String: [TVDiscoveryCardKey]] = [:]
    var requestCount = 0
    var offlineNotice: String?
    var firstLoadError: Error?
    var isLoading = false
    var filtersLoading = false
    var heroWatchlisted = false
    var watchlistHero: String?
    var lastStatus: TraktAccount.Status?
    var lastBookRefresh = Date.distantPast
    var backdropItemID: String?
    var dataSource: DataSource!

    let backdrop = TVBackdropView()
    lazy var availability = TVDiscoveryAvailabilityLoader(api: api)
    lazy var loadSlot = makeTaskSlot()
    lazy var optionsSlot = makeTaskSlot()
    lazy var requestsSlot = makeTaskSlot()
    lazy var watchlistSlot = makeTaskSlot()
    lazy var filterOptionsSlot = makeTaskSlot()
    lazy var refreshSlot = makeTaskSlot()
    lazy var availabilityBookSlot = makeTaskSlot()
    lazy var backdropSlot = makeTaskSlot()
    var accountObserver: UUID?
    var seerrObserver: UUID?
    nonisolated(unsafe) private var requestsObserver: (any NSObjectProtocol)?
    nonisolated(unsafe) private var watchlistObserver: (any NSObjectProtocol)?

    init(env: TVAppEnvironment) {
        self.env = env
        api = env.api
        super.init(layout: UICollectionViewLayout())
        title = String(localized: "Discover", comment: "Title of the Trakt-powered Discover tab")
        collectionView.collectionViewLayout = makeLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let accountObserver {
            Task { @MainActor in TraktAccount.shared.stopObserving(accountObserver) }
        }
        if let seerrObserver {
            Task { @MainActor in SeerrAccount.shared.stopObserving(seerrObserver) }
        }
        if let requestsObserver { NotificationCenter.default.removeObserver(requestsObserver) }
        if let watchlistObserver { NotificationCenter.default.removeObserver(watchlistObserver) }
    }

    override func installViews() {
        super.installViews()
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(backdrop, at: 0)
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    override func playFocused(at indexPath: IndexPath) -> Bool {
        guard case .card(let key)? = dataSource.itemIdentifier(for: indexPath),
              let entry = cards[key],
              TVDiscoveryRequestState(availability.state(for: entry.entry.item)).canRequestQuickly else { return false }
        TVDiscoveryActions.request(entry.entry.item, env: env, from: self, onChange: { [weak self] in
            self?.requestDidChange(entry.entry.item)
        })
        return true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.accessibilityIdentifier = "discover.feed"
        configureDataSource()
        observe()
        availability.onResolved = { [weak self] item in self?.availabilityDidResolve(item) }
        lastStatus = TraktAccount.shared.status
        applyAccountState()
        if TraktAccount.shared.isConnected {
            loadOptionsIfNeeded()
            load()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard TraktAccount.shared.isConnected else {
            applyAccountState()
            return
        }
        if let cached = caches[kind], cached.filters == filters {
            if Date().timeIntervalSince(cached.at) > TVDiscoveryFeedTuning.feedLifetime {
                load()
            }
        } else if feed == nil, !isLoading, firstLoadError == nil {
            load()
        }
        reloadRequestCount()
        loadHeroWatchlist()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isLoading = false
        if filtersLoading {
            filtersLoading = false
            updateControls()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("discover", feature: true)
    }

    override func initialFocusIndexPath() -> IndexPath? {
        guard dataSource != nil else { return nil }
        let snapshot = dataSource.snapshot()
        if let section = snapshot.indexOfSection(.actions), !snapshot.itemIdentifiers(inSection: .actions).isEmpty {
            return IndexPath(item: 0, section: section)
        }
        for sectionID in snapshot.sectionIdentifiers {
            guard case .shelf = sectionID,
                  let index = snapshot.indexOfSection(sectionID),
                  !snapshot.itemIdentifiers(inSection: sectionID).isEmpty else { continue }
            return IndexPath(item: 0, section: index)
        }
        if let section = snapshot.indexOfSection(.controls), !snapshot.itemIdentifiers(inSection: .controls).isEmpty {
            return IndexPath(item: 0, section: section)
        }
        return nil
    }

    func observe() {
        accountObserver = TraktAccount.shared.observe { [weak self] in self?.accountChanged() }
        seerrObserver = SeerrAccount.shared.observe { [weak self] in
            self?.lastBookRefresh = .distantPast
            self?.requestDidChange(nil)
        }
        requestsObserver = NotificationCenter.default.addObserver(
            forName: .seerrRequestsChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reloadRequestCount() }
        }
        watchlistObserver = NotificationCenter.default.addObserver(
            forName: .traktWatchlistChanged,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let changed = note.object as? DiscoveryItem
            MainActor.assumeIsolated {
                guard let self, let changed, self.feed?.hero?.item.id == changed.id else { return }
                self.loadHeroWatchlist()
            }
        }
    }

    func accountChanged() {
        let status = TraktAccount.shared.status
        let wasConnected = lastStatus.map { previous -> Bool in
            if case .connected = previous { return true }
            return false
        } ?? false
        lastStatus = status
        if wasConnected, !TraktAccount.shared.isConnected {
            clearFeed()
        }
        applyAccountState()
        guard TraktAccount.shared.isConnected else { return }
        if !wasConnected || feed == nil {
            if !isLoading { load(force: true) }
        }
    }

    func applyAccountState() {
        switch TraktAccount.shared.status {
        case .connected:
            break
        case .disconnected, .needsReconnect:
            clearBackdrop()
            let message: String
            if TraktAccount.shared.status == .needsReconnect {
                message = TraktCopy.needsReconnect + "\n\n" + DiscoveryCopy.connectStory
            } else {
                message = DiscoveryCopy.connectStory
            }
            show(state: .empty(
                title: DiscoveryCopy.connectTitle,
                message: message,
                symbol: "binoculars",
                action: TVStateView.Action(title: TraktCopy.connect) { [weak self] in
                    self?.openTraktSettings()
                }
            ))
        case .unavailable:
            clearBackdrop()
            show(state: .empty(title: TraktCopy.unavailable, message: nil, symbol: "binoculars", action: nil))
        case .restricted:
            clearBackdrop()
            show(state: .empty(
                title: TraktCopy.restricted,
                message: nil,
                symbol: "person.crop.circle.badge.exclamationmark",
                action: nil
            ))
        }
    }

    func openTraktSettings() {
        TVNavigation.push(TVTraktSettingsViewController(), from: self)
    }

    func clearFeed() {
        loadSlot.cancel()
        optionsSlot.cancel()
        requestsSlot.cancel()
        watchlistSlot.cancel()
        filterOptionsSlot.cancel()
        refreshSlot.cancel()
        availabilityBookSlot.cancel()
        availability.forget()
        isLoading = false
        filtersLoading = false
        feed = nil
        shelves = [:]
        cards = [:]
        cardKeys = [:]
        caches = [:]
        requestCount = 0
        offlineNotice = nil
        firstLoadError = nil
        heroWatchlisted = false
        watchlistHero = nil
        clearBackdrop()
        if let dataSource {
            dataSource.apply(Snapshot(), animatingDifferences: false)
        }
    }

    func load(force: Bool = false) {
        guard TraktAccount.shared.isConnected else {
            applyAccountState()
            return
        }
        let requestedKind = kind
        let requestedFilters = filters
        let baseline = caches[requestedKind].flatMap { $0.filters == requestedFilters ? $0.feed : nil }
        isLoading = true
        firstLoadError = nil
        if let baseline {
            if feed?.generatedAt != baseline.generatedAt {
                applyFeed(baseline, animated: false)
            } else if isShowingState {
                showContent()
            }
        } else {
            showSkeleton()
        }
        loadSlot.run { [weak self] in
            do {
                let loaded = try await DiscoveryStore.shared.feed(kind: requestedKind, filters: requestedFilters, force: force)
                guard !Task.isCancelled, let self else { return }
                guard self.kind == requestedKind, self.filters == requestedFilters else { return }
                self.isLoading = false
                self.firstLoadError = nil
                self.offlineNotice = nil
                self.caches[requestedKind] = TVDiscoveryCachedFeed(feed: loaded, filters: requestedFilters, at: Date())
                self.applyFeed(loaded, animated: true)
                self.loadOptionsIfNeeded()
                self.reloadRequestCount()
            } catch {
                guard !Task.isCancelled, let self else { return }
                guard self.kind == requestedKind, self.filters == requestedFilters else { return }
                if error is CancellationError { return }
                self.isLoading = false
                if self.caches[requestedKind]?.filters == requestedFilters {
                    if let old = self.caches[requestedKind]?.feed, self.feed?.generatedAt != old.generatedAt {
                        self.applyFeed(old, animated: false)
                    }
                    self.setOfflineNotice(DiscoveryCopy.offlineRefresh)
                } else {
                    self.firstLoadError = error
                    self.offlineNotice = nil
                    self.showFailure(error)
                }
            }
        }
    }

    func refresh() {
        Haptics.selection()
        availability.forget()
        load(force: true)
        refreshSlot.run { [weak self] in
            await DiscoveryAvailabilityBook.shared.refresh()
            guard !Task.isCancelled, let self else { return }
            self.availability.forget()
            self.reconfigureVisibleAvailability()
            self.resolveVisibleAvailability()
        }
    }

    func reloadRequestCount() {
        requestsSlot.run { [weak self] in
            let count = await DiscoveryStore.shared.activeRequestCount()
            guard !Task.isCancelled, let self else { return }
            guard count != self.requestCount else { return }
            self.requestCount = count
            self.updateControls()
        }
    }

    func loadOptionsIfNeeded() {
        let requestedKind = kind
        guard options[requestedKind] == nil else { return }
        optionsSlot.run { [weak self] in
            let loaded = (try? await DiscoveryStore.shared.options(kind: requestedKind)) ?? DiscoveryOptions()
            guard !Task.isCancelled, let self else { return }
            if Self.hasChoices(loaded) {
                self.options[requestedKind] = loaded
            }
            guard self.kind == requestedKind else { return }
            self.updateGenres()
            self.updateControls()
        }
    }

    static func hasChoices(_ options: DiscoveryOptions) -> Bool {
        !(options.genres.isEmpty && options.languages.isEmpty && options.countries.isEmpty && options.networks.isEmpty)
    }

    func applyFeed(_ newFeed: DiscoveryFeed, animated: Bool) {
        let hadFeed = feed != nil
        feed = newFeed
        buildLookups(newFeed)
        if newFeed.hero?.item.id != watchlistHero {
            heroWatchlisted = false
        }
        applySnapshot(animated: animated && hadFeed && TVMotion.animationsEnabled)
        if newFeed.isEmpty {
            showEmpty()
        } else {
            showContent()
        }
        loadHeroWatchlist()
        resolveAvailability(for: newFeed)
        loadBackdrop(for: newFeed.hero?.item)
    }

    func buildLookups(_ newFeed: DiscoveryFeed) {
        var lookup: [TVDiscoveryCardKey: CardEntry] = [:]
        var shelfLookup: [String: DiscoveryShelf] = [:]
        var itemKeys: [String: [TVDiscoveryCardKey]] = [:]
        for shelf in newFeed.shelves {
            shelfLookup[shelf.id] = shelf
            let chart: DiscoveryChart?
            if case .chart(let found) = shelf.kind {
                chart = found
            } else {
                chart = nil
            }
            for (index, entry) in shelf.entries.enumerated() {
                let key = TVDiscoveryCardKey(shelf: shelf.id, item: entry.id)
                let rank: Int? = chart == nil ? nil : (entry.rank ?? index + 1)
                lookup[key] = CardEntry(
                    entry: entry,
                    rank: rank,
                    delta: entry.delta,
                    showsMovement: chart?.showsRankMovement ?? false,
                    isRecommendation: shelf.kind == .recommendations
                )
                itemKeys[entry.item.id, default: []].append(key)
            }
        }
        shelves = shelfLookup
        cards = lookup
        cardKeys = itemKeys
    }

    func applySnapshot(animated: Bool) {
        guard dataSource != nil else { return }
        var snapshot = Snapshot()
        snapshot.appendSections([.controls])
        snapshot.appendItems(controlItems, toSection: .controls)
        snapshot.appendSections([.genres])
        snapshot.appendItems(genreItems, toSection: .genres)
        if offlineNotice != nil {
            snapshot.appendSections([.notice])
            snapshot.appendItems([.notice], toSection: .notice)
        }
        if feed?.hero != nil {
            snapshot.appendSections([.hero])
            snapshot.appendItems([.hero], toSection: .hero)
            snapshot.appendSections([.actions])
            snapshot.appendItems([.action(.primary), .action(.watchlist)], toSection: .actions)
        }
        for shelf in feed?.shelves ?? [] where !shelf.entries.isEmpty {
            let section = Section.shelf(shelf.id)
            snapshot.appendSections([section])
            snapshot.appendItems(
                shelf.entries.map { .card(TVDiscoveryCardKey(shelf: shelf.id, item: $0.id)) },
                toSection: section
            )
        }
        dataSource.applyReconfiguringExisting(snapshot, animated: animated && TVMotion.animationsEnabled)
    }

    var controlItems: [Item] {
        var items: [Item] = [
            .control(ControlID.movies),
            .control(ControlID.shows),
            .control(ControlID.search),
            .control(ControlID.filters),
            .control(ControlID.refresh),
        ]
        if requestCount > 0 {
            items.append(.control(ControlID.requests))
        }
        return items
    }

    var genreItems: [Item] {
        [.genre(Self.allGenreSlug)] + orderedGenres(options[kind]?.genres ?? []).map { .genre($0.slug) }
    }

    func orderedGenres(_ genres: [DiscoveryOption]) -> [DiscoveryOption] {
        var remaining = genres
        var ordered: [DiscoveryOption] = []
        for slug in TVDiscoveryFeedTuning.featuredGenres {
            if let index = remaining.firstIndex(where: { $0.slug == slug }) {
                ordered.append(remaining.remove(at: index))
            }
        }
        ordered.append(contentsOf: remaining.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending })
        return ordered
    }

    func updateControls() {
        updateChipSection(.controls, items: controlItems)
    }

    func updateGenres() {
        updateChipSection(.genres, items: genreItems)
    }

    func updateChipSection(_ section: Section, items: [Item]) {
        guard dataSource != nil else { return }
        let snapshot = dataSource.snapshot()
        guard snapshot.indexOfSection(section) != nil else { return }
        if snapshot.itemIdentifiers(inSection: section) == items {
            reconfigure(items)
        } else {
            applySnapshot(animated: false)
        }
    }

    func showSkeleton() {
        feed = nil
        shelves = [:]
        cards = [:]
        cardKeys = [:]
        offlineNotice = nil
        firstLoadError = nil
        heroWatchlisted = false
        watchlistHero = nil
        clearBackdrop()
        if let dataSource {
            dataSource.apply(Snapshot(), animatingDifferences: false)
        }
        show(state: .skeleton(.grid(
            title: String(localized: "Discover", comment: "Title of the Trakt-powered Discover tab"),
            style: .poster,
            columns: 6
        )))
    }

    func showEmpty() {
        clearBackdrop()
        let action: TVStateView.Action? = filters.isActive
            ? TVStateView.Action(title: String(localized: "Reset Filters", comment: "Button that clears every Discover filter when the feed has nothing to show")) { [weak self] in
                self?.resetFilters()
            }
            : nil
        show(state: .empty(title: DiscoveryCopy.emptyTitle, message: DiscoveryCopy.emptyText, symbol: "binoculars", action: action))
    }

    func showFailure(_ error: Error) {
        clearBackdrop()
        show(state: .error(
            title: DiscoveryCopy.loadFailed,
            message: error.localizedDescription,
            retryTitle: String(localized: "Retry", comment: "Button that tries loading the Discover feed again")
        ) { [weak self] in
            self?.load(force: true)
        })
    }

    func setOfflineNotice(_ text: String?) {
        guard text != offlineNotice else { return }
        offlineNotice = text
        applySnapshot(animated: false)
        if feed?.isEmpty == false {
            showContent()
        }
    }

    func resolveAvailability(for feed: DiscoveryFeed) {
        guard let hero = feed.hero else { return }
        availability.resolve([hero.item])
    }

    func resolveVisibleAvailability() {
        var items: [DiscoveryItem] = []
        if let hero = feed?.hero?.item { items.append(hero) }
        for path in collectionView.indexPathsForVisibleItems {
            guard case .card(let key)? = dataSource.itemIdentifier(for: path),
                  let entry = cards[key] else { continue }
            items.append(entry.entry.item)
        }
        guard !items.isEmpty else { return }
        availability.resolve(items)
    }

    func reconfigureVisibleAvailability() {
        var identifiers: [Item] = []
        if feed?.hero != nil {
            identifiers.append(contentsOf: [.hero, .action(.primary), .action(.watchlist)])
        }
        for path in collectionView.indexPathsForVisibleItems {
            if case .card(let key)? = dataSource.itemIdentifier(for: path) {
                identifiers.append(.card(key))
            }
        }
        reconfigure(identifiers)
    }

    func reconfigure(_ identifiers: [Item]) {
        guard !identifiers.isEmpty, dataSource != nil else { return }
        var snapshot = dataSource.snapshot()
        let present = identifiers.filter { snapshot.indexOfItem($0) != nil }
        guard !present.isEmpty else { return }
        snapshot.reconfigureItems(present)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    func reconfigureHero() {
        reconfigure([.hero, .action(.primary), .action(.watchlist)])
    }

    func loadHeroWatchlist() {
        guard let hero = feed?.hero?.item else {
            heroWatchlisted = false
            watchlistHero = nil
            return
        }
        if watchlistHero != hero.id {
            heroWatchlisted = false
            watchlistHero = hero.id
        }
        watchlistSlot.run { [weak self] in
            let listed = await DiscoveryStore.shared.watchlistContains(hero)
            guard !Task.isCancelled, let self else { return }
            guard self.feed?.hero?.item.id == hero.id else { return }
            guard listed != self.heroWatchlisted else { return }
            self.heroWatchlisted = listed
            self.reconfigureHero()
        }
    }

    func availabilityDidResolve(_ item: DiscoveryItem) {
        var identifiers: [Item] = []
        if feed?.hero?.item.id == item.id {
            identifiers.append(contentsOf: [.hero, .action(.primary)])
        }
        for key in cardKeys[item.id] ?? [] {
            identifiers.append(.card(key))
        }
        reconfigure(identifiers)
    }

    func requestDidChange(_ item: DiscoveryItem?) {
        availability.forget()
        if let item {
            DiscoveryAvailabilityBook.shared.invalidate(item)
            availability.resolve([item])
        } else if Date().timeIntervalSince(lastBookRefresh) > 30 {
            lastBookRefresh = Date()
            availabilityBookSlot.run { [weak self] in
                await DiscoveryAvailabilityBook.shared.refresh()
                guard !Task.isCancelled, let self else { return }
                self.availability.forget()
                self.reconfigureVisibleAvailability()
                self.resolveVisibleAvailability()
            }
        }
        reloadRequestCount()
    }

    func selectKind(_ newKind: DiscoveryKind) {
        guard newKind != kind else { return }
        kind = newKind
        if newKind == .movie { filters.network = nil }
        loadSlot.cancel()
        filterOptionsSlot.cancel()
        isLoading = false
        filtersLoading = false
        firstLoadError = nil
        offlineNotice = nil
        if let cached = caches[newKind], cached.filters == filters {
            applyFeed(cached.feed, animated: false)
            loadOptionsIfNeeded()
            updateControls()
            updateGenres()
            scrollToTop()
            if Date().timeIntervalSince(cached.at) > TVDiscoveryFeedTuning.feedLifetime { load() }
        } else {
            load()
            loadOptionsIfNeeded()
            updateControls()
            updateGenres()
            scrollToTop()
        }
    }

    func selectGenre(_ slug: String?) {
        let updated: Set<String>
        if let slug {
            updated = filters.genres == Set([slug]) ? [] : [slug]
        } else {
            updated = []
        }
        guard updated != filters.genres else { return }
        filters.genres = updated
        applyFilters()
    }

    func applyFilters() {
        loadSlot.cancel()
        filterOptionsSlot.cancel()
        isLoading = false
        filtersLoading = false
        firstLoadError = nil
        offlineNotice = nil
        updateControls()
        updateGenres()
        if let cached = caches[kind], cached.filters == filters {
            applyFeed(cached.feed, animated: false)
            scrollToTop()
            if Date().timeIntervalSince(cached.at) > TVDiscoveryFeedTuning.feedLifetime { load() }
        } else {
            scrollToTop()
            load()
        }
    }

    func resetFilters() {
        Haptics.selection()
        filters = DiscoveryFilters()
        applyFilters()
    }

    func openFilters() {
        guard !filtersLoading else { return }
        Haptics.selection()
        let requestedKind = kind
        if let loaded = options[requestedKind] {
            presentFilters(loaded, kind: requestedKind)
            return
        }
        filtersLoading = true
        updateControls()
        filterOptionsSlot.run { [weak self] in
            let loaded = (try? await DiscoveryStore.shared.options(kind: requestedKind)) ?? DiscoveryOptions()
            guard !Task.isCancelled, let self else { return }
            if Self.hasChoices(loaded) {
                self.options[requestedKind] = loaded
            }
            self.filtersLoading = false
            self.updateControls()
            guard self.kind == requestedKind else { return }
            self.updateGenres()
            self.presentFilters(loaded, kind: requestedKind)
        }
    }

    func presentFilters(_ options: DiscoveryOptions, kind: DiscoveryKind) {
        let screen = TVDiscoverFilterViewController(kind: kind, options: options, filters: filters) { [weak self] updated in
            guard let self, updated != self.filters else { return }
            self.filters = updated
            self.applyFilters()
        }
        TVNavigation.push(screen, from: self)
    }

    func openSearch() {
        TVNavigation.push(TVScreens.discoverSearch(env), from: self)
    }

    func openRequests() {
        TVNavigation.push(TVSeerrRequestsViewController(env: env), from: self)
    }

    func scrollToTop() {
        guard collectionView.numberOfSections > 0 else { return }
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
    }

    func clearBackdrop() {
        backdropItemID = nil
        backdropSlot.cancel()
        backdrop.show(image: nil, animated: false)
    }

    func loadBackdrop(for item: DiscoveryItem?) {
        guard let item else {
            clearBackdrop()
            return
        }
        guard backdropItemID != item.id else { return }
        backdropItemID = item.id
        let url = item.backdropURL ?? item.posterURL
        backdropSlot.run { [weak self] in
            guard let url else {
                self?.backdrop.show(image: nil, animated: false)
                return
            }
            let image = await RemoteImageLoader.shared.image(at: url)
            guard !Task.isCancelled, let self else { return }
            self.backdrop.show(image: image, animated: true)
        }
    }

    func heroEntry() -> DiscoveryEntry? {
        feed?.hero
    }

    func currentHeroInfo() -> TVHeroInfo? {
        guard let hero = heroEntry() else { return nil }
        return TVDiscoverCards.heroInfo(
            for: hero.item,
            rank: hero.rank,
            availability: availability.state(for: hero.item),
            watchlisted: heroWatchlisted
        )
    }

    func openHeroPrimary() {
        guard let hero = heroEntry()?.item else { return }
        let state = TVDiscoveryRequestState(availability.state(for: hero))
        if state.opensSheet {
            TVDiscoveryActions.request(hero, env: env, from: self, onChange: { [weak self] in
                self?.requestDidChange(hero)
            })
        } else {
            TVDiscoveryActions.open(hero, env: env, from: self)
        }
    }

    func toggleHeroWatchlist() {
        guard let hero = heroEntry()?.item else { return }
        TVDiscoveryActions.toggleWatchlist(hero, env: env, from: self, onChange: { [weak self] in
            self?.loadHeroWatchlist()
        })
    }

    var removeFromTraktWatchlistTitle: String {
        String(localized: "Remove from Trakt Watchlist", comment: "Action that takes a Discover title off the viewer's Trakt watchlist")
    }

    func configure(actionCell: TVDiscoverHeroActionCell, action: HeroAction) {
        guard let hero = heroEntry()?.item else {
            actionCell.clear()
            return
        }
        switch action {
        case .primary:
            let state = TVDiscoveryRequestState(availability.state(for: hero))
            actionCell.configure(
                id: "primary",
                title: state.title,
                symbol: state.symbol,
                style: .traktPrimary,
                accessibilityLabel: "\(state.title), \(hero.title)"
            ) { [weak self] in
                self?.openHeroPrimary()
            }
        case .watchlist:
            let title = heroWatchlisted ? removeFromTraktWatchlistTitle : DiscoveryCopy.addToTraktWatchlist
            actionCell.configure(
                id: "watchlist",
                title: title,
                symbol: heroWatchlisted ? "bookmark.fill" : "bookmark",
                style: .glass,
                accessibilityLabel: "\(title), \(hero.title)"
            ) { [weak self] in
                self?.toggleHeroWatchlist()
            }
        }
    }

    func card(for key: TVDiscoveryCardKey, entry: CardEntry) -> TVCardItem {
        TVDiscoverCards.card(
            for: entry.entry.item,
            availability: availability.state(for: entry.entry.item),
            rank: entry.rank,
            delta: entry.delta,
            showsMovement: entry.showsMovement
        )
    }

    func notInterestedAction(for item: DiscoveryItem) -> UIAction {
        UIAction(title: DiscoveryCopy.notInterested, image: UIImage(systemName: "eye.slash"), attributes: .destructive) { [weak self] _ in
            self?.hideRecommendation(item)
        }
    }

    func isHeroInRecommendations(_ item: DiscoveryItem) -> Bool {
        guard let shelves = feed?.shelves else { return false }
        return shelves.contains { shelf in
            shelf.kind == .recommendations && shelf.entries.contains { $0.item.id == item.id }
        }
    }

    func hideRecommendation(_ item: DiscoveryItem) {
        guard let shown = feed else { return }
        Haptics.selection()
        let cached = caches[kind]
        let trimmed = shown.dismissing(item)
        if let cached {
            caches[kind] = TVDiscoveryCachedFeed(feed: cached.feed.dismissing(item), filters: cached.filters, at: cached.at)
        }
        applyFeed(trimmed, animated: true)
        Task { @MainActor [weak self] in
            do {
                try await DiscoveryStore.shared.notInterested(item)
            } catch {
                if error is CancellationError { return }
                Haptics.error()
                guard let self else { return }
                if self.feed?.generatedAt == trimmed.generatedAt, self.kind == shown.kind {
                    self.caches[shown.kind] = cached
                    self.applyFeed(shown, animated: true)
                }
                self.presentAlert(title: TraktCopy.name, message: error.localizedDescription)
            }
        }
    }
}
