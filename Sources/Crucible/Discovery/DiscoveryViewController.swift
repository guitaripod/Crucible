import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// The Discover tab: Trakt's feed of one kind at a time, a featured title, the viewer's own row of genres and filters, and a
/// shelf for every chart Trakt answers. Availability and requests change cards in place, so the feed never reloads to show them.
final class DiscoveryViewController: UICollectionViewController {
    private enum Section: Hashable {
        case header
        case hero
        case shelf(String)
        case skeletonHero
        case skeletonShelf(Int)
    }

    private enum Item: Hashable {
        case header
        case hero
        case card(CardKey)
        case skeletonHero
        case skeleton(Int)
    }

    private struct CardKey: Hashable {
        let shelf: String
        let item: String
    }

    private struct CachedFeed {
        let feed: DiscoveryFeed
        let filters: DiscoveryFilters
        let at: Date
    }

    private static let skeletonShelves = 2
    private static let skeletonCards = 6
    private static let availabilityShelfCount = 6
    private static let availabilityCardCount = 8
    private static let feedLifetime: TimeInterval = 5 * 60
    private static let featuredGenres = [
        "drama", "comedy", "action", "thriller", "science-fiction",
        "horror", "romance", "documentary", "animation", "crime",
    ]

    private let api: APIClient
    private var kind: DiscoveryKind = .movie
    private var filters = DiscoveryFilters()
    private var feed: DiscoveryFeed?
    private var caches: [DiscoveryKind: CachedFeed] = [:]
    private var options: [DiscoveryKind: DiscoveryOptions] = [:]
    private var cards: [CardKey: DiscoveryEntry] = [:]
    private var shelves: [String: DiscoveryShelf] = [:]
    private var cardKeys: [String: [CardKey]] = [:]
    private var requestCount = 0
    private var offlineNotice: String?
    private var firstLoadError: Error?
    private var isLoading = false
    private var filtersLoading = false
    private var heroWatchlisted = false
    private var watchlistHero: String?
    private var lastStatus: TraktAccount.Status?
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private lazy var availability = DiscoveryCardAvailabilityLoader(api: api)
    private lazy var connectView = DiscoveryConnectView { [weak self] in self?.presentConnect() }

    private var loadTask: Task<Void, Never>?
    private var optionsTask: Task<Void, Never>?
    private var requestsTask: Task<Void, Never>?
    private var watchlistTask: Task<Void, Never>?
    private var accountObserver: UUID?
    private var seerrObserver: UUID?
    nonisolated(unsafe) private var requestsObserver: (any NSObjectProtocol)?
    nonisolated(unsafe) private var watchlistObserver: (any NSObjectProtocol)?

    init(api: APIClient) {
        self.api = api
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        loadTask?.cancel()
        optionsTask?.cancel()
        requestsTask?.cancel()
        watchlistTask?.cancel()
        if let accountObserver {
            Task { @MainActor in TraktAccount.shared.stopObserving(accountObserver) }
        }
        if let seerrObserver {
            Task { @MainActor in SeerrAccount.shared.stopObserving(seerrObserver) }
        }
        if let requestsObserver { NotificationCenter.default.removeObserver(requestsObserver) }
        if let watchlistObserver { NotificationCenter.default.removeObserver(watchlistObserver) }
    }

    override func loadView() {
        super.loadView()
        let grid = collectionView!
        grid.removeFromSuperview()
        let container = UIView()
        container.backgroundColor = Theme.Color.canvas
        grid.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: container.topAnchor),
            grid.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Discover", comment: "Title of the Trakt-powered Discover tab")
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = Theme.Color.canvas
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.accessibilityIdentifier = "discover.feed"
        collectionView.allowsKeyboardFocus()
        collectionView.alwaysBounceVertical = true
        collectionView.refreshControl = UIRefreshControl(frame: .zero, primaryAction: UIAction { [weak self] _ in
            self?.refresh()
        })
        configureNavigation()
        registerCells()
        configureDataSource()
        collectionView.collectionViewLayout = makeLayout()
        addConnectView()
        observe()
        availability.onResolved = { [weak self] item in self?.availabilityDidResolve(item) }
        seerrObserver = SeerrAccount.shared.observe { [weak self] in self?.requestDidChange(nil) }
        lastStatus = TraktAccount.shared.status
        applyAccountState()
        if TraktAccount.shared.isConnected {
            loadOptionsIfNeeded()
            load()
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (controller: DiscoveryViewController, _: UITraitCollection) in
            controller.reconfigureHeader()
            controller.collectionView.collectionViewLayout.invalidateLayout()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard TraktAccount.shared.isConnected else {
            applyAccountState()
            return
        }
        if let cached = caches[kind], cached.filters == filters {
            if Date().timeIntervalSince(cached.at) > Self.feedLifetime {
                load()
            }
        } else if feed == nil, !isLoading, firstLoadError == nil {
            load()
        }
        reloadRequestCount()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        collectionView.collectionViewLayout.invalidateLayout()
    }

    private func configureNavigation() {
        let search = UIBarButtonItem(
            image: UIImage(systemName: "magnifyingglass"),
            primaryAction: UIAction { [weak self] _ in self?.openSearch() }
        )
        search.accessibilityIdentifier = "discover.search"
        search.accessibilityLabel = DiscoveryCopy.searchTitle
        let refresh = UIBarButtonItem(
            image: UIImage(systemName: "arrow.clockwise"),
            primaryAction: UIAction { [weak self] _ in self?.refresh() }
        )
        refresh.accessibilityIdentifier = "discover.refresh"
        refresh.accessibilityLabel = String(localized: "Refresh", comment: "Button that reloads the Discover feed")
        navigationItem.rightBarButtonItems = [refresh, search]
    }

    private func registerCells() {
        collectionView.register(DiscoveryFeedHeaderCell.self, forCellWithReuseIdentifier: DiscoveryFeedHeaderCell.reuseIdentifier)
        collectionView.register(DiscoveryHeroCell.self, forCellWithReuseIdentifier: DiscoveryHeroCell.reuseIdentifier)
        collectionView.register(DiscoveryPosterCell.self, forCellWithReuseIdentifier: DiscoveryPosterCell.reuseIdentifier)
        collectionView.register(DiscoverySkeletonCell.self, forCellWithReuseIdentifier: DiscoverySkeletonCell.reuseIdentifier)
        collectionView.register(
            DiscoveryShelfHeaderView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader,
            withReuseIdentifier: DiscoveryShelfHeaderView.reuseIdentifier
        )
        collectionView.register(
            DiscoveryOfflineNoticeView.self,
            forSupplementaryViewOfKind: UICollectionView.elementKindSectionFooter,
            withReuseIdentifier: DiscoveryOfflineNoticeView.reuseIdentifier
        )
    }

    private func configureDataSource() {
        dataSource = UICollectionViewDiffableDataSource<Section, Item>(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            guard let self else { return nil }
            switch item {
            case .header:
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: DiscoveryFeedHeaderCell.reuseIdentifier, for: indexPath)
                guard let header = cell as? DiscoveryFeedHeaderCell else { return cell }
                self.configure(header)
                return header
            case .hero:
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: DiscoveryHeroCell.reuseIdentifier, for: indexPath)
                guard let heroCell = cell as? DiscoveryHeroCell, let hero = self.feed?.hero else { return cell }
                heroCell.configure(self.heroConfiguration(for: hero))
                return heroCell
            case .card(let key):
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: DiscoveryPosterCell.reuseIdentifier, for: indexPath)
                guard let poster = cell as? DiscoveryPosterCell, let entry = self.cards[key] else { return cell }
                poster.configure(self.cardConfiguration(for: key, entry: entry))
                return poster
            case .skeletonHero:
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: DiscoverySkeletonCell.reuseIdentifier, for: indexPath)
                cell.contentView.clipsToBounds = true
                cell.clipsToBounds = true
                return cell
            case .skeleton:
                return collectionView.dequeueReusableCell(withReuseIdentifier: DiscoverySkeletonCell.reuseIdentifier, for: indexPath)
            }
        }
        dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
            guard let self else { return nil }
            if kind == UICollectionView.elementKindSectionHeader {
                guard let section = self.dataSource.sectionIdentifier(for: indexPath.section),
                      case .shelf(let identifier) = section,
                      let shelf = self.shelves[identifier] else { return nil }
                let view = collectionView.dequeueReusableSupplementaryView(
                    ofKind: kind,
                    withReuseIdentifier: DiscoveryShelfHeaderView.reuseIdentifier,
                    for: indexPath
                )
                guard let header = view as? DiscoveryShelfHeaderView else { return view }
                header.configure(title: shelf.title, subtitle: shelf.subtitle, actionTitle: self.seeAllTitle(for: shelf))
                header.onAction = { [weak self] in self?.seeAll(shelf) }
                return header
            }
            if kind == UICollectionView.elementKindSectionFooter {
                let view = collectionView.dequeueReusableSupplementaryView(
                    ofKind: kind,
                    withReuseIdentifier: DiscoveryOfflineNoticeView.reuseIdentifier,
                    for: indexPath
                )
                guard let notice = view as? DiscoveryOfflineNoticeView else { return view }
                notice.configure(self.offlineNotice ?? "")
                return notice
            }
            return nil
        }
    }

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            guard let self, let section = self.dataSource?.sectionIdentifier(for: index) else {
                return Self.emptySection()
            }
            switch section {
            case .header:
                return self.headerSection(environment)
            case .hero:
                return self.heroSection(environment)
            case .shelf:
                return self.shelfSection(environment)
            case .skeletonHero:
                return self.heroSection(environment)
            case .skeletonShelf:
                return self.skeletonShelfSection(environment)
            }
        }
    }

    /// A section with no size, returned while a snapshot change outlives the sections it replaced.
    private static func emptySection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(1))
        let item = NSCollectionLayoutItem(layoutSize: size)
        return NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [item]))
    }

    private func headerSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(168))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let section = NSCollectionLayoutSection(group: .horizontal(layoutSize: size, subitems: [item]))
        var insets = Theme.sideInsets(environment)
        insets.top = Theme.Space.xs
        insets.bottom = Theme.Space.xs
        section.contentInsets = insets
        if offlineNotice != nil {
            let footerSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(32))
            section.boundarySupplementaryItems = [
                NSCollectionLayoutBoundarySupplementaryItem(
                    layoutSize: footerSize,
                    elementKind: UICollectionView.elementKindSectionFooter,
                    alignment: .bottom
                ),
            ]
        }
        return section
    }

    private func heroSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let insets = Theme.sideInsets(environment)
        let width = max(0, environment.container.effectiveContentSize.width - insets.leading - insets.trailing)
        let size = NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1),
            heightDimension: .absolute(DiscoveryHeroCell.height(width: width))
        )
        let item = NSCollectionLayoutItem(layoutSize: size)
        let section = NSCollectionLayoutSection(group: .horizontal(layoutSize: size, subitems: [item]))
        section.contentInsets = NSDirectionalEdgeInsets(
            top: 0,
            leading: insets.leading,
            bottom: Theme.Space.s,
            trailing: insets.trailing
        )
        return section
    }

    private func shelfSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let width = Theme.Room(environment).posterRailWidth
        let height = DiscoveryPosterCell.size(width: width, aspect: Theme.Size.posterAspect).height
        let size = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .estimated(height))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let section = NSCollectionLayoutSection(group: .horizontal(layoutSize: size, subitems: [item]))
        section.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
        section.interGroupSpacing = Theme.Space.s
        let insets = Theme.sideInsets(environment)
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: insets.leading, bottom: Theme.Space.m, trailing: insets.trailing)
        let headerSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(64))
        section.boundarySupplementaryItems = [
            NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: headerSize,
                elementKind: UICollectionView.elementKindSectionHeader,
                alignment: .top
            ),
        ]
        return section
    }

    private func skeletonShelfSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let width = Theme.Room(environment).posterRailWidth
        let height = DiscoveryPosterCell.size(width: width, aspect: Theme.Size.posterAspect).height
        let size = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .estimated(height))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let section = NSCollectionLayoutSection(group: .horizontal(layoutSize: size, subitems: [item]))
        section.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
        section.interGroupSpacing = Theme.Space.s
        let insets = Theme.sideInsets(environment)
        section.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.s, leading: insets.leading, bottom: Theme.Space.m, trailing: insets.trailing)
        return section
    }

    private func addConnectView() {
        connectView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(connectView)
        NSLayoutConstraint.activate([
            connectView.topAnchor.constraint(equalTo: view.topAnchor),
            connectView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            connectView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            connectView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        connectView.isHidden = true
    }

    private func observe() {
        accountObserver = TraktAccount.shared.observe { [weak self] in self?.accountChanged() }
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

    private func accountChanged() {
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

    private func applyAccountState() {
        switch TraktAccount.shared.status {
        case .connected:
            connectView.isHidden = true
            collectionView.isHidden = false
        case .disconnected, .needsReconnect:
            connectView.secondaryLine = TraktAccount.shared.status == .needsReconnect ? TraktCopy.needsReconnect : nil
            connectView.isHidden = false
            view.bringSubviewToFront(connectView)
            collectionView.isHidden = true
            contentUnavailableConfiguration = nil
        case .unavailable:
            connectView.isHidden = true
            collectionView.isHidden = false
            contentUnavailableConfiguration = unavailableConfiguration()
        case .restricted:
            connectView.isHidden = true
            collectionView.isHidden = false
            contentUnavailableConfiguration = restrictedConfiguration()
        }
    }

    private func clearFeed() {
        loadTask?.cancel()
        optionsTask?.cancel()
        requestsTask?.cancel()
        watchlistTask?.cancel()
        isLoading = false
        filtersLoading = false
        feed = nil
        cards = [:]
        shelves = [:]
        cardKeys = [:]
        caches = [:]
        requestCount = 0
        offlineNotice = nil
        firstLoadError = nil
        heroWatchlisted = false
        watchlistHero = nil
        guard let dataSource else { return }
        dataSource.apply(NSDiffableDataSourceSnapshot<Section, Item>(), animatingDifferences: false)
    }

    private func load(force: Bool = false) {
        guard TraktAccount.shared.isConnected else {
            applyAccountState()
            return
        }
        let requestedKind = kind
        let requestedFilters = filters
        let baseline = caches[requestedKind].flatMap { $0.filters == requestedFilters ? $0.feed : nil }

        loadTask?.cancel()
        isLoading = true
        firstLoadError = nil

        if let baseline {
            if feed?.generatedAt != baseline.generatedAt {
                applyFeed(baseline, animated: false)
            }
        } else {
            showSkeleton()
        }

        loadTask = Task { [weak self] in
            do {
                let loaded = try await DiscoveryStore.shared.feed(kind: requestedKind, filters: requestedFilters, force: force)
                guard !Task.isCancelled, let self else { return }
                guard self.kind == requestedKind, self.filters == requestedFilters else { return }
                self.isLoading = false
                self.firstLoadError = nil
                self.collectionView.refreshControl?.endRefreshing()
                self.caches[requestedKind] = CachedFeed(feed: loaded, filters: requestedFilters, at: Date())
                self.setOfflineNotice(nil)
                self.applyFeed(loaded, animated: true)
                self.loadOptionsIfNeeded()
                self.reloadRequestCount()
            } catch {
                guard !Task.isCancelled, let self else { return }
                guard self.kind == requestedKind, self.filters == requestedFilters else { return }
                if error is CancellationError { return }
                self.isLoading = false
                self.collectionView.refreshControl?.endRefreshing()
                if self.caches[requestedKind]?.filters == requestedFilters {
                    if let old = self.caches[requestedKind]?.feed, self.feed?.generatedAt != old.generatedAt {
                        self.applyFeed(old, animated: false)
                    }
                    self.setOfflineNotice(DiscoveryCopy.offlineRefresh)
                } else {
                    self.firstLoadError = error
                    self.showFailure(error)
                }
            }
        }
    }

    private func refresh() {
        Haptics.selection()
        availability.forget()
        load(force: true)
        Task { await DiscoveryAvailabilityBook.shared.refresh() }
    }

    private func requestDidChange(_ item: DiscoveryItem?) {
        Task { [weak self] in
            await DiscoveryAvailabilityBook.shared.refresh()
            guard let self else { return }
            self.availability.forget()
            if let item { self.availability.resolve([item]) }
            if let feed = self.feed { self.resolveAvailability(for: feed) }
            self.reloadRequestCount()
        }
    }

    private func reloadRequestCount() {
        requestsTask?.cancel()
        requestsTask = Task { [weak self] in
            let count = await DiscoveryStore.shared.activeRequestCount()
            guard !Task.isCancelled, let self else { return }
            guard count != self.requestCount else { return }
            self.requestCount = count
            self.reconfigureHeader()
        }
    }

    private func loadOptionsIfNeeded() {
        let requestedKind = kind
        guard options[requestedKind] == nil else { return }
        optionsTask?.cancel()
        optionsTask = Task { [weak self] in
            let loaded = (try? await DiscoveryStore.shared.options(kind: requestedKind)) ?? DiscoveryOptions()
            guard !Task.isCancelled, let self else { return }
            if Self.hasChoices(loaded) {
                self.options[requestedKind] = loaded
            }
            guard self.kind == requestedKind else { return }
            self.reconfigureHeader()
        }
    }

    private static func hasChoices(_ options: DiscoveryOptions) -> Bool {
        !(options.genres.isEmpty && options.languages.isEmpty && options.countries.isEmpty && options.networks.isEmpty)
    }

    private func applyFeed(_ newFeed: DiscoveryFeed, animated: Bool) {
        let hadFeed = feed != nil
        feed = newFeed
        buildLookups(newFeed)
        if newFeed.hero?.item.id != watchlistHero {
            heroWatchlisted = false
        }
        applySnapshot(newFeed, animated: animated && hadFeed && !UIAccessibility.isReduceMotionEnabled)
        if newFeed.isEmpty {
            showEmpty()
        } else {
            contentUnavailableConfiguration = nil
        }
        loadHeroWatchlist()
        resolveAvailability(for: newFeed)
    }

    private func buildLookups(_ newFeed: DiscoveryFeed) {
        var lookup: [CardKey: DiscoveryEntry] = [:]
        var shelfLookup: [String: DiscoveryShelf] = [:]
        var itemKeys: [String: [CardKey]] = [:]
        for shelf in newFeed.shelves {
            shelfLookup[shelf.id] = shelf
            for entry in shelf.entries {
                let key = CardKey(shelf: shelf.id, item: entry.id)
                lookup[key] = entry
                itemKeys[entry.item.id, default: []].append(key)
            }
        }
        cards = lookup
        shelves = shelfLookup
        cardKeys = itemKeys
    }

    private func applySnapshot(_ newFeed: DiscoveryFeed, animated: Bool) {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.header])
        snapshot.appendItems([.header], toSection: .header)
        if newFeed.hero != nil {
            snapshot.appendSections([.hero])
            snapshot.appendItems([.hero], toSection: .hero)
        }
        for shelf in newFeed.shelves where !shelf.entries.isEmpty {
            let section = Section.shelf(shelf.id)
            snapshot.appendSections([section])
            snapshot.appendItems(shelf.entries.map { .card(CardKey(shelf: shelf.id, item: $0.id)) }, toSection: section)
        }
        dataSource.apply(snapshot, animatingDifferences: animated)
    }

    private func showSkeleton() {
        feed = nil
        cards = [:]
        shelves = [:]
        cardKeys = [:]
        firstLoadError = nil
        contentUnavailableConfiguration = nil
        setOfflineNotice(nil)
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.header])
        snapshot.appendItems([.header], toSection: .header)
        snapshot.appendSections([.skeletonHero])
        snapshot.appendItems([.skeletonHero], toSection: .skeletonHero)
        for index in 0..<Self.skeletonShelves {
            let section = Section.skeletonShelf(index)
            snapshot.appendSections([section])
            snapshot.appendItems((0..<Self.skeletonCards).map { .skeleton(index * Self.skeletonCards + $0) }, toSection: section)
        }
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func showEmpty() {
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "binoculars")
        config.text = DiscoveryCopy.emptyTitle
        config.secondaryText = DiscoveryCopy.emptyText
        if filters.isActive {
            config.button = actionButtonConfiguration(String(localized: "Reset Filters", comment: "Button that clears every Discover filter when the feed has nothing to show"))
            config.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.resetFilters() }
        }
        contentUnavailableConfiguration = config
    }

    private func showFailure(_ error: Error) {
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "wifi.exclamationmark")
        config.text = DiscoveryCopy.loadFailed
        config.secondaryText = error.localizedDescription
        config.button = actionButtonConfiguration(String(localized: "Retry", comment: "Button that tries loading the Discover feed again"))
        config.buttonProperties.primaryAction = UIAction { [weak self] _ in
            guard let self else { return }
            self.contentUnavailableConfiguration = nil
            self.load(force: true)
        }
        contentUnavailableConfiguration = config
    }

    private func unavailableConfiguration() -> UIContentUnavailableConfiguration {
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "binoculars")
        config.text = TraktCopy.unavailable
        return config
    }

    private func restrictedConfiguration() -> UIContentUnavailableConfiguration {
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "person.crop.circle.badge.exclamationmark")
        config.text = TraktCopy.restricted
        return config
    }

    private func actionButtonConfiguration(_ title: String) -> UIButton.Configuration {
        var config = ThemeButton.primaryConfiguration(title: title)
        config.baseBackgroundColor = DiscoveryPalette.accent
        config.baseForegroundColor = DiscoveryPalette.onAccent
        return config
    }

    private func setOfflineNotice(_ text: String?) {
        guard text != offlineNotice else { return }
        offlineNotice = text
        collectionView.collectionViewLayout.invalidateLayout()
    }

    private func resolveAvailability(for feed: DiscoveryFeed) {
        var items: [DiscoveryItem] = []
        if let hero = feed.hero { items.append(hero.item) }
        for shelf in feed.shelves.prefix(Self.availabilityShelfCount) {
            items.append(contentsOf: shelf.entries.prefix(Self.availabilityCardCount).map(\.item))
        }
        var seen = Set<String>()
        availability.resolve(items.filter { seen.insert($0.id).inserted })
    }

    private func availabilityDidResolve(_ item: DiscoveryItem) {
        var identifiers: [Item] = []
        if feed?.hero?.item.id == item.id { identifiers.append(.hero) }
        for key in cardKeys[item.id] ?? [] { identifiers.append(.card(key)) }
        let visible = Set(collectionView.indexPathsForVisibleItems)
        let present = identifiers.filter { identifier in
            guard let path = dataSource.indexPath(for: identifier) else { return false }
            return visible.contains(path)
        }
        reconfigure(present)
    }

    private func reconfigure(_ identifiers: [Item]) {
        guard !identifiers.isEmpty else { return }
        var snapshot = dataSource.snapshot()
        let present = identifiers.filter { snapshot.indexOfItem($0) != nil }
        guard !present.isEmpty else { return }
        snapshot.reconfigureItems(present)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func loadHeroWatchlist() {
        guard let hero = feed?.hero?.item else {
            heroWatchlisted = false
            watchlistHero = nil
            return
        }
        if watchlistHero != hero.id {
            heroWatchlisted = false
            watchlistHero = hero.id
        }
        watchlistTask?.cancel()
        watchlistTask = Task { [weak self] in
            let listed = await DiscoveryStore.shared.watchlistContains(hero)
            guard !Task.isCancelled, let self else { return }
            guard self.feed?.hero?.item.id == hero.id else { return }
            self.heroWatchlisted = listed
            self.reconfigureHero()
        }
    }

    private func reconfigureHero() {
        reconfigure([.hero])
    }

    private func reconfigureHeader() {
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(.header) != nil else { return }
        snapshot.reconfigureItems([.header])
        dataSource.apply(snapshot, animatingDifferences: false) { [weak self] in
            self?.collectionView.collectionViewLayout.invalidateLayout()
        }
    }

    private func configure(_ cell: DiscoveryFeedHeaderCell) {
        cell.configure(
            kind: kind,
            genres: orderedGenres(options[kind]?.genres ?? []),
            selectedGenres: filters.genres,
            filtersActive: filters.isActive,
            filtersLoading: filtersLoading,
            requestCount: requestCount,
            onKind: { [weak self] kind in self?.selectKind(kind) },
            onGenre: { [weak self] slug in self?.selectGenre(slug) },
            onFilters: { [weak self] in self?.openFilters() },
            onRequests: { [weak self] in self?.openRequests() }
        )
    }

    private func orderedGenres(_ genres: [DiscoveryOption]) -> [DiscoveryOption] {
        var remaining = genres
        var ordered: [DiscoveryOption] = []
        for slug in Self.featuredGenres {
            if let index = remaining.firstIndex(where: { $0.slug == slug }) {
                ordered.append(remaining.remove(at: index))
            }
        }
        ordered.append(contentsOf: remaining.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending })
        return ordered
    }

    private func cardConfiguration(for key: CardKey, entry: DiscoveryEntry) -> DiscoveryCardConfiguration {
        let shelf = shelves[key.shelf]
        var chart: DiscoveryChart?
        if let shelf, case .chart(let found) = shelf.kind { chart = found }
        let ranked = entry.rank ?? position(of: key)
        return DiscoveryCardConfiguration(
            item: entry.item,
            availability: availability.state(for: entry.item),
            rank: chart == nil ? nil : ranked,
            delta: entry.delta,
            showsMovement: chart?.showsRankMovement ?? false,
            width: Theme.Room(width: collectionView.bounds.width, height: collectionView.bounds.height).posterRailWidth,
            artworkAspect: Theme.Size.posterAspect,
            isDimmed: false,
            onQuickRequest: { [weak self] in self?.request(entry.item) }
        )
    }

    private func position(of key: CardKey) -> Int? {
        shelves[key.shelf]?.entries.firstIndex { $0.id == key.item }.map { $0 + 1 }
    }

    private func heroConfiguration(for entry: DiscoveryEntry) -> DiscoveryHeroConfiguration {
        let state = DiscoveryRequestState(availability.state(for: entry.item))
        return DiscoveryHeroConfiguration(
            item: entry.item,
            rank: entry.rank,
            availability: availability.state(for: entry.item),
            primaryTitle: state.title,
            primarySymbol: state.symbol,
            isPrimaryBusy: false,
            watchlisted: heroWatchlisted,
            onPrimary: { [weak self] in self?.openHeroPrimary(entry.item) },
            onWatchlist: { [weak self] in self?.toggleHeroWatchlist(entry.item) },
            onOpenTrakt: { [weak self] in self?.openOnTrakt(entry.item) }
        )
    }

    private func openHeroPrimary(_ item: DiscoveryItem) {
        let state = DiscoveryRequestState(availability.state(for: item))
        guard state.opensSheet else {
            DiscoveryActions.playOnPlex(item, availability: availability.state(for: item), api: api, from: self)
            return
        }
        request(item)
    }

    private func request(_ item: DiscoveryItem) {
        DiscoveryActions.request(item: item, api: api, from: self) { [weak self] in
            self?.requestDidChange(item)
        }
    }

    private func toggleHeroWatchlist(_ item: DiscoveryItem) {
        DiscoveryActions.toggleWatchlist(item, from: self) { [weak self] in
            self?.loadHeroWatchlist()
        }
    }

    private func openOnTrakt(_ item: DiscoveryItem) {
        DiscoveryActions.openOnTrakt(item)
    }

    private func selectKind(_ newKind: DiscoveryKind) {
        guard newKind != kind else { return }
        kind = newKind
        if newKind == .movie { filters.network = nil }
        loadTask?.cancel()
        isLoading = false
        firstLoadError = nil
        setOfflineNotice(nil)
        if let cached = caches[newKind], cached.filters == filters {
            applyFeed(cached.feed, animated: false)
            loadOptionsIfNeeded()
            reconfigureHeader()
            scrollToTop()
            if Date().timeIntervalSince(cached.at) > Self.feedLifetime { load() }
        } else {
            load()
            loadOptionsIfNeeded()
            reconfigureHeader()
            scrollToTop()
        }
    }

    private func selectGenre(_ slug: String?) {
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

    private func applyFilters() {
        loadTask?.cancel()
        isLoading = false
        firstLoadError = nil
        setOfflineNotice(nil)
        reconfigureHeader()
        if let cached = caches[kind], cached.filters == filters {
            applyFeed(cached.feed, animated: false)
            scrollToTop()
            if Date().timeIntervalSince(cached.at) > Self.feedLifetime { load() }
        } else {
            scrollToTop()
            load()
        }
    }

    private func resetFilters() {
        Haptics.selection()
        filters = DiscoveryFilters()
        applyFilters()
    }

    private func openFilters() {
        guard !filtersLoading else { return }
        Haptics.selection()
        let requestedKind = kind
        if let loaded = options[requestedKind] {
            presentFilters(loaded)
            return
        }
        filtersLoading = true
        reconfigureHeader()
        Task { [weak self] in
            guard let self else { return }
            let loaded = (try? await DiscoveryStore.shared.options(kind: requestedKind)) ?? DiscoveryOptions()
            if Self.hasChoices(loaded) { self.options[requestedKind] = loaded }
            guard self.kind == requestedKind else {
                self.filtersLoading = false
                self.reconfigureHeader()
                return
            }
            self.filtersLoading = false
            self.reconfigureHeader()
            self.presentFilters(loaded)
        }
    }

    private func presentFilters(_ options: DiscoveryOptions) {
        DiscoveryFilterSheet.present(filters: filters, options: options, kind: kind, from: self) { [weak self] updated in
            guard let self, updated != self.filters else { return }
            self.filters = updated
            self.applyFilters()
        }
    }

    private func openSearch() {
        navigationController?.pushViewController(DiscoverySearchViewController(api: api), animated: true)
    }

    private func openRequests() {
        navigationController?.pushViewController(SeerrRequestsViewController(api: api), animated: true)
    }

    private func openDetail(_ item: DiscoveryItem) {
        navigationController?.pushViewController(DiscoveryDetailViewController(api: api, item: item), animated: true)
    }

    private func presentConnect() {
        let connect = TraktConnectViewController { [weak self] in self?.connected() }
        let navigation = UINavigationController(rootViewController: connect)
        navigation.modalPresentationStyle = .pageSheet
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        present(navigation, animated: true)
    }

    private func connected() {
        guard !isLoading else { return }
        load(force: true)
    }

    private func seeAllTitle(for shelf: DiscoveryShelf) -> String? {
        if case .chart = shelf.kind { return DiscoveryCopy.seeAll }
        return nil
    }

    private func seeAll(_ shelf: DiscoveryShelf) {
        guard case .chart(let chart) = shelf.kind else { return }
        navigationController?.pushViewController(DiscoveryBrowseViewController(api: api, chart: chart, kind: kind), animated: true)
    }

    private func scrollToTop() {
        guard collectionView.numberOfSections > 0 else { return }
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
    }

    private func notInterestedAction(for item: DiscoveryItem) -> UIAction {
        UIAction(title: DiscoveryCopy.notInterested, image: UIImage(systemName: "eye.slash"), attributes: .destructive) { [weak self] _ in
            self?.hide(item)
        }
    }

    private func hide(_ item: DiscoveryItem) {
        Task { [weak self] in
            do {
                try await DiscoveryStore.shared.notInterested(item)
                guard let self else { return }
                self.caches.removeAll()
                self.load(force: true)
            } catch {
                if error is CancellationError { return }
                self?.presentTraktMessage(error.localizedDescription)
            }
        }
    }

    private func card(at indexPath: IndexPath) -> (shelf: DiscoveryShelf, entry: DiscoveryEntry)? {
        guard let identifier = dataSource.itemIdentifier(for: indexPath) else { return nil }
        switch identifier {
        case .card(let key):
            guard let entry = cards[key], let shelf = shelves[key.shelf] else { return nil }
            return (shelf, entry)
        case .hero:
            guard let hero = feed?.hero, let shelf = shelves.values.first(where: { $0.entries.contains(where: { $0.id == hero.id }) }) else {
                return nil
            }
            return (shelf, hero)
        default:
            return nil
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let identifier = dataSource.itemIdentifier(for: indexPath) else { return }
        switch identifier {
        case .card(let key):
            if let entry = cards[key] { openDetail(entry.item) }
        case .hero:
            if let hero = feed?.hero { openDetail(hero.item) }
        default:
            break
        }
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        guard let identifier = dataSource.itemIdentifier(for: indexPath) else { return }
        switch identifier {
        case .card(let key):
            if let entry = cards[key] { availability.resolve([entry.item]) }
        case .hero:
            if let hero = feed?.hero { availability.resolve([hero.item]) }
        default:
            break
        }
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let found = card(at: indexPath) else { return nil }
        let item = found.entry.item
        let extra: [UIMenuElement] = found.shelf.kind == .recommendations ? [notInterestedAction(for: item)] : []
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            return DiscoveryActions.menu(for: item, api: self.api, host: self, extra: extra) { [weak self] in
                self?.requestDidChange(item)
            }
        }
    }
}

/// The top of the Discover feed: the Movies and Shows switch, the genre chips the viewer narrows by, the filter button and,
/// when Seerr has requests on their way, the strip that opens them.
final class DiscoveryFeedHeaderCell: UICollectionViewCell {
    static let reuseIdentifier = "discovery.feed.header"
    static let allChipID = "all"

    private let kindSwitch = DiscoveryKindSwitchView()
    private let chips = FilterChipsView()
    private let filterButton = UIButton(configuration: .plain())
    private let filterDot = UIView()
    private let requestsButton = UIButton(configuration: .plain())
    private let stack = UIStackView()

    private var onKind: ((DiscoveryKind) -> Void)?
    private var onGenre: ((String?) -> Void)?
    private var onFilters: (() -> Void)?
    private var onRequests: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(
        kind: DiscoveryKind,
        genres: [DiscoveryOption],
        selectedGenres: Set<String>,
        filtersActive: Bool,
        filtersLoading: Bool,
        requestCount: Int,
        onKind: @escaping (DiscoveryKind) -> Void,
        onGenre: @escaping (String?) -> Void,
        onFilters: @escaping () -> Void,
        onRequests: @escaping () -> Void
    ) {
        self.onKind = onKind
        self.onGenre = onGenre
        self.onFilters = onFilters
        self.onRequests = onRequests
        kindSwitch.select(kind)
        updateFilterButton(active: filtersActive, loading: filtersLoading)
        updateRequests(requestCount)
        var rows = [FilterChipsView.Chip(
            id: Self.allChipID,
            title: DiscoveryCopy.allGenres,
            isSelected: selectedGenres.isEmpty,
            tint: DiscoveryPalette.accent
        )]
        rows.append(contentsOf: genres.map { option in
            FilterChipsView.Chip(
                id: option.slug,
                title: option.name,
                isSelected: selectedGenres.contains(option.slug),
                tint: DiscoveryPalette.accent
            )
        })
        chips.setChips(rows)
    }

    private func setupViews() {
        contentView.backgroundColor = .clear
        kindSwitch.onSelect = { [weak self] kind in self?.onKind?(kind) }

        chips.accessibilityIdentifier = "discover.genres"
        chips.sideInset = 0
        chips.onSelect = { [weak self] identifier in
            self?.onGenre?(identifier == Self.allChipID ? nil : identifier)
        }

        configureFilterButton()
        configureRequestsButton()

        let topRow = UIStackView(arrangedSubviews: [kindSwitch, UIView(), filterButton])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = Theme.Space.s
        kindSwitch.widthAnchor.constraint(equalToConstant: 220).isActive = true

        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = Theme.Space.xs
        stack.addArrangedSubview(topRow)
        stack.addArrangedSubview(chips)
        stack.addArrangedSubview(requestsButton)
        stack.setCustomSpacing(Theme.Space.s, after: topRow)
        stack.setCustomSpacing(Theme.Space.xs, after: chips)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Theme.Space.xs),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Theme.Space.xs),
        ])
    }

    private func configureFilterButton() {
        filterButton.configuration = filterConfiguration(active: false)
        filterButton.translatesAutoresizingMaskIntoConstraints = false
        filterButton.clipsToBounds = false
        filterButton.accessibilityLabel = DiscoveryCopy.filters
        filterButton.accessibilityIdentifier = "discover.filters"
        filterButton.addAction(UIAction { [weak self] _ in self?.onFilters?() }, for: .primaryActionTriggered)

        filterDot.backgroundColor = DiscoveryPalette.accent
        filterDot.layer.cornerRadius = 4
        filterDot.isUserInteractionEnabled = false
        filterDot.isHidden = true
        filterDot.translatesAutoresizingMaskIntoConstraints = false
        filterButton.addSubview(filterDot)

        NSLayoutConstraint.activate([
            filterButton.widthAnchor.constraint(equalToConstant: Theme.Size.minTarget),
            filterButton.heightAnchor.constraint(equalToConstant: Theme.Size.minTarget),
            filterDot.widthAnchor.constraint(equalToConstant: 8),
            filterDot.heightAnchor.constraint(equalToConstant: 8),
            filterDot.topAnchor.constraint(equalTo: filterButton.topAnchor, constant: 5),
            filterDot.trailingAnchor.constraint(equalTo: filterButton.trailingAnchor, constant: -5),
        ])
    }

    private func configureRequestsButton() {
        requestsButton.isHidden = true
        requestsButton.isPointerInteractionEnabled = true
        requestsButton.accessibilityIdentifier = "discover.requests"
        requestsButton.addAction(UIAction { [weak self] _ in self?.onRequests?() }, for: .primaryActionTriggered)
        requestsButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.minTarget).isActive = true
    }

    private func filterConfiguration(active: Bool) -> UIButton.Configuration {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(
            systemName: "line.3.horizontal.decrease",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        )
        config.contentInsets = .zero
        config.baseForegroundColor = active ? DiscoveryPalette.accentText : Theme.Color.label
        return config
    }

    private func updateFilterButton(active: Bool, loading: Bool) {
        filterDot.isHidden = !active
        var config = filterConfiguration(active: active)
        config.showsActivityIndicator = loading
        filterButton.configuration = config
        filterButton.isEnabled = !loading
        filterButton.accessibilityTraits = active ? [.button, .selected] : .button
    }

    private func updateRequests(_ count: Int) {
        requestsButton.isHidden = count == 0
        guard count > 0 else { return }
        var config = UIButton.Configuration.plain()
        config.title = DiscoveryCopy.requestsOnTheirWay(count)
        config.image = UIImage(
            systemName: "arrow.down.circle",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        )
        config.imagePadding = 8
        config.baseForegroundColor = DiscoveryPalette.accentText
        config.background.backgroundColor = DiscoveryPalette.accentTint
        config.background.cornerRadius = Theme.Radius.s
        config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.footnoteSemibold
            return outgoing
        }
        requestsButton.configuration = config
    }
}

/// The two-pill Movies and Shows switch at the top of the feed: the chosen kind in Trakt's red inside a raised track.
final class DiscoveryKindSwitchView: UIView {
    var onSelect: ((DiscoveryKind) -> Void)?

    private let movieButton = UIButton(configuration: .plain())
    private let showButton = UIButton(configuration: .plain())
    private let stack = UIStackView()
    private var selectedKind: DiscoveryKind = .movie

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func select(_ kind: DiscoveryKind) {
        selectedKind = kind
        applySelection()
    }

    private func setupViews() {
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = Theme.Color.surfaceRaised
        layer.cornerRadius = 22
        layer.cornerCurve = .continuous

        movieButton.accessibilityIdentifier = "discover.kind.movies"
        movieButton.accessibilityLabel = DiscoveryCopy.movies
        movieButton.addAction(UIAction { [weak self] _ in self?.chose(.movie) }, for: .primaryActionTriggered)
        showButton.accessibilityIdentifier = "discover.kind.shows"
        showButton.accessibilityLabel = DiscoveryCopy.shows
        showButton.addAction(UIAction { [weak self] _ in self?.chose(.show) }, for: .primaryActionTriggered)

        stack.axis = .horizontal
        stack.alignment = .fill
        stack.distribution = .fillEqually
        stack.spacing = 3
        stack.addArrangedSubview(movieButton)
        stack.addArrangedSubview(showButton)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            heightAnchor.constraint(equalToConstant: 44),
            movieButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 38),
        ])
        applySelection()
    }

    private func chose(_ kind: DiscoveryKind) {
        guard kind != selectedKind else { return }
        selectedKind = kind
        applySelection()
        Haptics.selection()
        onSelect?(kind)
    }

    private func applySelection() {
        apply(.movie, to: movieButton)
        apply(.show, to: showButton)
    }

    private func apply(_ kind: DiscoveryKind, to button: UIButton) {
        let selected = kind == selectedKind
        button.configuration = FilterChipsView.chipConfiguration(
            title: kind == .movie ? DiscoveryCopy.movies : DiscoveryCopy.shows,
            isSelected: selected,
            tint: DiscoveryPalette.accent
        )
        button.accessibilityTraits = selected ? [.button, .selected] : .button
    }
}

/// The slim line under the feed's header when a refresh failed and the last feed stayed on screen.
final class DiscoveryOfflineNoticeView: UICollectionReusableView {
    static let reuseIdentifier = "discovery.offline.notice"

    private let icon = UIImageView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ text: String) {
        label.text = text
    }

    private func setupViews() {
        icon.image = UIImage(systemName: "wifi.exclamationmark")
        icon.tintColor = Theme.Color.labelSecondary
        icon.contentMode = .scaleAspectFit
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 16).isActive = true

        label.font = Theme.Font.footnote
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.labelSecondary
        label.numberOfLines = 0

        let row = UIStackView(arrangedSubviews: [icon, label])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.xs
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.xs),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.xs),
        ])
    }
}
