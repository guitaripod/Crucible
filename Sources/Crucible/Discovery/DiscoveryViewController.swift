import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// The Discover tab: Trakt's feed of one kind at a time, a featured title, the viewer's own row of genres and filters, and a
/// shelf for every chart Trakt answers. Availability and requests change cards in place, so the feed never reloads to show them.
final class DiscoveryViewController: UICollectionViewController {

    let api: APIClient
    var kind: DiscoveryKind = .movie
    private var filters = DiscoveryFilters()
    private var feed: DiscoveryFeed?
    private var caches: [DiscoveryKind: DiscoveryCachedFeed] = [:]
    private var options: [DiscoveryKind: DiscoveryOptions] = [:]
    private var cards: [DiscoveryCardKey: DiscoveryEntry] = [:]
    private var shelves: [String: DiscoveryShelf] = [:]
    private var cardKeys: [String: [DiscoveryCardKey]] = [:]
    private var requestCount = 0
    private var offlineNotice: String?
    private var firstLoadError: Error?
    private var isLoading = false
    private var filtersLoading = false
    private var heroWatchlisted = false
    private var watchlistHero: String?
    private var lastStatus: TraktAccount.Status?
    private var dataSource: UICollectionViewDiffableDataSource<DiscoveryFeedSection, DiscoveryFeedItem>!
    private lazy var availability = DiscoveryCardAvailabilityLoader(api: api)
    private lazy var connectView = DiscoveryConnectView { [weak self] in self?.presentConnect() }

    private var loadTask: Task<Void, Never>?
    private var optionsTask: Task<Void, Never>?
    private var requestsTask: Task<Void, Never>?
    private var watchlistTask: Task<Void, Never>?
    private var availabilityFlush: Task<Void, Never>?
    private var pendingAvailability = Set<DiscoveryFeedItem>()
    private var lastBookRefresh = Date.distantPast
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
        availabilityFlush?.cancel()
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
        seerrObserver = SeerrAccount.shared.observe { [weak self] in
            self?.lastBookRefresh = .distantPast
            self?.requestDidChange(nil)
        }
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
            if Date().timeIntervalSince(cached.at) > DiscoveryFeedTuning.feedLifetime {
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
        dataSource = UICollectionViewDiffableDataSource<DiscoveryFeedSection, DiscoveryFeedItem>(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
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
        availabilityFlush?.cancel()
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
        dataSource.apply(NSDiffableDataSourceSnapshot<DiscoveryFeedSection, DiscoveryFeedItem>(), animatingDifferences: false)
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
                self.caches[requestedKind] = DiscoveryCachedFeed(feed: loaded, filters: requestedFilters, at: Date())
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
        availability.forget()
        if let item {
            DiscoveryAvailabilityBook.shared.invalidate(item)
            availability.resolve([item])
        } else if Date().timeIntervalSince(lastBookRefresh) > 30 {
            lastBookRefresh = Date()
            Task { @MainActor [weak self] in
                await DiscoveryAvailabilityBook.shared.refresh()
                guard let self, !Task.isCancelled else { return }
                self.availability.forget()
                self.resolveVisibleAvailability()
            }
        }
        reloadRequestCount()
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
        var lookup: [DiscoveryCardKey: DiscoveryEntry] = [:]
        var shelfLookup: [String: DiscoveryShelf] = [:]
        var itemKeys: [String: [DiscoveryCardKey]] = [:]
        for shelf in newFeed.shelves {
            shelfLookup[shelf.id] = shelf
            for entry in shelf.entries {
                let key = DiscoveryCardKey(shelf: shelf.id, item: entry.id)
                lookup[key] = entry
                itemKeys[entry.item.id, default: []].append(key)
            }
        }
        cards = lookup
        shelves = shelfLookup
        cardKeys = itemKeys
    }

    private func applySnapshot(_ newFeed: DiscoveryFeed, animated: Bool) {
        var snapshot = NSDiffableDataSourceSnapshot<DiscoveryFeedSection, DiscoveryFeedItem>()
        snapshot.appendSections([.header])
        snapshot.appendItems([.header], toSection: .header)
        if newFeed.hero != nil {
            snapshot.appendSections([.hero])
            snapshot.appendItems([.hero], toSection: .hero)
        }
        for shelf in newFeed.shelves where !shelf.entries.isEmpty {
            let section = DiscoveryFeedSection.shelf(shelf.id)
            snapshot.appendSections([section])
            snapshot.appendItems(shelf.entries.map { .card(DiscoveryCardKey(shelf: shelf.id, item: $0.id)) }, toSection: section)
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
        var snapshot = NSDiffableDataSourceSnapshot<DiscoveryFeedSection, DiscoveryFeedItem>()
        snapshot.appendSections([.header])
        snapshot.appendItems([.header], toSection: .header)
        snapshot.appendSections([.skeletonHero])
        snapshot.appendItems([.skeletonHero], toSection: .skeletonHero)
        for index in 0..<DiscoveryFeedTuning.skeletonShelves {
            let section = DiscoveryFeedSection.skeletonShelf(index)
            snapshot.appendSections([section])
            snapshot.appendItems((0..<DiscoveryFeedTuning.skeletonCards).map { .skeleton(index * DiscoveryFeedTuning.skeletonCards + $0) }, toSection: section)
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
        guard let hero = feed.hero else { return }
        availability.resolve([hero.item])
    }

    private func availabilityDidResolve(_ item: DiscoveryItem) {
        var identifiers: [DiscoveryFeedItem] = []
        if feed?.hero?.item.id == item.id { identifiers.append(.hero) }
        for key in cardKeys[item.id] ?? [] { identifiers.append(.card(key)) }
        let visible = Set(collectionView.indexPathsForVisibleItems)
        let present = identifiers.filter { identifier in
            guard let path = dataSource.indexPath(for: identifier) else { return false }
            return visible.contains(path)
        }
        guard !present.isEmpty else { return }
        pendingAvailability.formUnion(present)
        guard availabilityFlush == nil else { return }
        availabilityFlush = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(60))
            guard let self, !Task.isCancelled else { return }
            let items = self.pendingAvailability
            self.pendingAvailability.removeAll()
            self.availabilityFlush = nil
            self.reconfigure(Array(items))
        }
    }

    /// Re-reads the cards on screen after a background media map refresh, so a badge that changed elsewhere catches up.
    private func resolveVisibleAvailability() {
        var items: [DiscoveryItem] = []
        if let hero = feed?.hero { items.append(hero.item) }
        for path in collectionView.indexPathsForVisibleItems {
            guard let identifier = dataSource.itemIdentifier(for: path), case .card(let key) = identifier,
                  let entry = cards[key] else { continue }
            items.append(entry.item)
        }
        availability.resolve(items)
    }

    private func reconfigure(_ identifiers: [DiscoveryFeedItem]) {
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
        for slug in DiscoveryFeedTuning.featuredGenres {
            if let index = remaining.firstIndex(where: { $0.slug == slug }) {
                ordered.append(remaining.remove(at: index))
            }
        }
        ordered.append(contentsOf: remaining.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending })
        return ordered
    }

    private func cardConfiguration(for key: DiscoveryCardKey, entry: DiscoveryEntry) -> DiscoveryCardConfiguration {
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

    private func position(of key: DiscoveryCardKey) -> Int? {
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
            if Date().timeIntervalSince(cached.at) > DiscoveryFeedTuning.feedLifetime { load() }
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
            if Date().timeIntervalSince(cached.at) > DiscoveryFeedTuning.feedLifetime { load() }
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
