import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// The scope of a Trakt search: one kind of title or both.
enum DiscoverySearchScope: String, CaseIterable {
    case movies, shows, both

    var title: String {
        switch self {
        case .movies: return DiscoveryCopy.movies
        case .shows: return DiscoveryCopy.shows
        case .both: return DiscoveryCopy.both
        }
    }

    /// The kind the store searches, or nil for both kinds at once.
    var kind: DiscoveryKind? {
        switch self {
        case .movies: return .movie
        case .shows: return .show
        case .both: return nil
        }
    }

    var accessibilityIdentifier: String { "discover.search.scope.\(rawValue)" }
}

/// Trakt search: a poster grid of what Trakt finds, narrowed by the Discover filters, with the trending chart and the viewer's
/// recent searches before a query is typed.
final class DiscoverySearchViewController: CardCollectionViewController {
    private var sideSafeArea = SideSafeAreaWatch()
    private enum Section: Hashable {
        case hint, trending, recents, results
    }

    private enum Item: Hashable {
        case hint
        case trending(DiscoveryEntry)
        case recent(String)
        case result(DiscoveryItem)
        case skeleton(Int)
    }

    private typealias DataSource = UICollectionViewDiffableDataSource<Section, Item>
    private typealias Snapshot = NSDiffableDataSourceSnapshot<Section, Item>

    private static let debounce = Duration.milliseconds(300)
    private static let minimumCharacters = 2
    private static let pageSize = 24
    private static let recentLimit = 8
    private static let recentDefaultsKey = "discover.recentSearches"
    private static let skeletonCount = 9
    private static let retry = String(localized: "Retry", comment: "Button that tries loading Trakt search results again")

    private let api: APIClient
    private let searchController = UISearchController(searchResultsController: nil)
    private let scopeChips = DiscoveryScopeChipsView()
    private let filtersButton = UIButton(configuration: .plain())
    private let filtersDot = UIView()
    private var dataSource: DataSource!
    private var coverWatch: CoverWatch?
    private lazy var availability = DiscoveryCardAvailabilityLoader(api: api)
    private var scope: DiscoverySearchScope = .both
    private var filters = DiscoveryFilters()
    private var optionCache: [DiscoveryKind: DiscoveryOptions] = [:]
    private var optionsTask: Task<Void, Never>?
    private var recents: [String] = []
    private var trending: [DiscoveryEntry] = []
    private var results: [DiscoveryItem] = []
    private var query = ""
    private var page = 1
    private var pageCount: Int?
    private var hasMore = false
    private var isLoadingPage = false
    private var token = 0
    private var searchTask: Task<Void, Never>?
    private var trendingTask: Task<Void, Never>?
    private var paginationTask: Task<Void, Never>?
    nonisolated(unsafe) private var availabilityObserver: (any NSObjectProtocol)?

    init(api: APIClient) {
        self.api = api
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        searchTask?.cancel()
        trendingTask?.cancel()
        paginationTask?.cancel()
        optionsTask?.cancel()
        if let availabilityObserver { NotificationCenter.default.removeObserver(availabilityObserver) }
    }

    /// The scope chips sit above the grid and stay there, so the view is a container around the collection view.
    override func loadView() {
        super.loadView()
        let grid = collectionView!
        grid.removeFromSuperview()
        let container = UIView()
        container.backgroundColor = Theme.Color.canvas
        grid.translatesAutoresizingMaskIntoConstraints = false
        scopeChips.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(scopeChips)
        container.addSubview(grid)
        NSLayoutConstraint.activate([
            scopeChips.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor),
            scopeChips.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scopeChips.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            grid.topAnchor.constraint(equalTo: scopeChips.bottomAnchor, constant: Theme.Space.xs),
            grid.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            grid.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = DiscoveryCopy.searchTitle
        view.backgroundColor = Theme.Color.canvas
        navigationItem.largeTitleDisplayMode = .never
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.accessibilityIdentifier = "discover.search.screen"
        collectionView.allowsKeyboardFocus()
        collectionView.keyboardDismissMode = .onDrag
        collectionView.collectionViewLayout = makeLayout()
        configureSearchController()
        configureFiltersButton()
        configureScopeChips()
        configureDataSource()
        coverWatch = .redrawing { [weak self] in self?.dataSource }
        recents = loadRecentSearches()
        availability.onResolved = { [weak self] item in self?.availabilityDidResolve(item) }
        observeSeerrRequests()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (controller: DiscoverySearchViewController, _: UITraitCollection) in
            controller.collectionView.collectionViewLayout.invalidateLayout()
        }
        renderIdle()
        loadTrending()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        if sideSafeArea.moved(in: view) { collectionView.collectionViewLayout.invalidateLayout() }
    }

    private func configureSearchController() {
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.keepBarsOnPad()
        definesPresentationContext = true
        let bar = searchController.searchBar
        bar.placeholder = DiscoveryCopy.searchPlaceholder
        bar.tintColor = DiscoveryPalette.accent
        bar.autocapitalizationType = .none
        bar.autocorrectionType = .no
        bar.spellCheckingType = .no
        bar.returnKeyType = .search
        bar.delegate = self
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        navigationItem.preferredSearchBarPlacement = .stacked
    }

    private func configureScopeChips() {
        scopeChips.onSelect = { [weak self] scope in self?.select(scope: scope) }
        scopeChips.select(scope)
    }

    private func configureFiltersButton() {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(
            systemName: "line.3.horizontal.decrease",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        )
        config.contentInsets = .zero
        config.baseForegroundColor = Theme.Color.label
        filtersButton.configuration = config
        filtersButton.translatesAutoresizingMaskIntoConstraints = false
        filtersButton.clipsToBounds = false
        filtersButton.accessibilityLabel = DiscoveryCopy.filters
        filtersButton.accessibilityIdentifier = "discover.search.filters"
        filtersButton.addAction(UIAction { [weak self] _ in self?.presentFilterSheet() }, for: .primaryActionTriggered)

        filtersDot.backgroundColor = DiscoveryPalette.accentText
        filtersDot.layer.cornerRadius = 4
        filtersDot.isUserInteractionEnabled = false
        filtersDot.isHidden = true
        filtersDot.translatesAutoresizingMaskIntoConstraints = false
        filtersButton.addSubview(filtersDot)

        NSLayoutConstraint.activate([
            filtersButton.widthAnchor.constraint(equalToConstant: Theme.Size.minTarget),
            filtersButton.heightAnchor.constraint(equalToConstant: Theme.Size.minTarget),
            filtersDot.widthAnchor.constraint(equalToConstant: 8),
            filtersDot.heightAnchor.constraint(equalToConstant: 8),
            filtersDot.topAnchor.constraint(equalTo: filtersButton.topAnchor, constant: 5),
            filtersDot.trailingAnchor.constraint(equalTo: filtersButton.trailingAnchor, constant: -5),
        ])
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: filtersButton)
        updateFilterButton()
    }

    private func updateFilterButton() {
        let active = filters.isActive
        filtersDot.isHidden = !active
        var config = filtersButton.configuration
        config?.baseForegroundColor = active ? DiscoveryPalette.accentText : Theme.Color.label
        filtersButton.configuration = config
        filtersButton.accessibilityTraits = active ? [.button, .selected] : .button
    }

    private func setFiltersLoading(_ loading: Bool) {
        var config = filtersButton.configuration
        config?.showsActivityIndicator = loading
        filtersButton.configuration = config
        filtersButton.isEnabled = !loading
    }

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            guard let self, let section = self.section(at: sectionIndex) else { return Self.placeholderSection() }
            switch section {
            case .hint:
                return self.hintSection(environment)
            case .trending:
                return self.trendingSection(environment)
            case .recents:
                return self.chipsSection(environment)
            case .results:
                return Theme.gridLayout(environment: environment, fitsCards: true)
            }
        }
    }

    private static func placeholderSection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(1))
        let item = NSCollectionLayoutItem(layoutSize: size)
        return NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [item]))
    }

    private func hintSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let room = Theme.Room(environment)
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(44))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let section = NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [item]))
        section.contentInsets = NSDirectionalEdgeInsets(
            top: Theme.Space.s, leading: room.gutter, bottom: Theme.Space.xs, trailing: room.gutter
        )
        return section
    }

    private func trendingSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let room = Theme.Room(environment)
        let available = environment.container.effectiveContentSize.width - room.gutter * 2
        let width = Theme.railWidth(preferred: room.posterRailWidth, minimum: 96, available: available, gap: Theme.Space.s)
        let height = DiscoveryPosterCell.size(width: width, aspect: Theme.Size.posterAspect).height
        let itemSize = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .estimated(height))
        let item = NSCollectionLayoutItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1))
        )
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: itemSize, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuous
        section.interGroupSpacing = Theme.Space.s
        section.contentInsets = NSDirectionalEdgeInsets(
            top: 0, leading: room.gutter, bottom: Theme.Space.m, trailing: room.gutter
        )
        section.boundarySupplementaryItems = [headerItem()]
        return section
    }

    private func chipsSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let room = Theme.Room(environment)
        let size = NSCollectionLayoutSize(
            widthDimension: .estimated(96), heightDimension: .estimated(FilterChipsView.height)
        )
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuous
        section.interGroupSpacing = Theme.Space.xs
        section.contentInsets = NSDirectionalEdgeInsets(
            top: 0, leading: room.gutter, bottom: Theme.Space.m, trailing: room.gutter
        )
        section.boundarySupplementaryItems = [headerItem()]
        return section
    }

    private func headerItem() -> NSCollectionLayoutBoundarySupplementaryItem {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(56))
        return NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: size, elementKind: UICollectionView.elementKindSectionHeader, alignment: .top
        )
    }

    private func configureDataSource() {
        let hintReg = UICollectionView.CellRegistration<DiscoverySearchHintCell, String> { cell, _, text in
            cell.configure(text)
        }
        let trendingReg = UICollectionView.CellRegistration<DiscoveryPosterCell, DiscoveryEntry> { [weak self] cell, _, entry in
            guard let self else { return }
            cell.configure(DiscoveryCardConfiguration(
                item: entry.item,
                availability: self.availability.state(for: entry.item),
                onQuickRequest: { [weak self] in self?.request(entry.item) }
            ))
        }
        let posterReg = UICollectionView.CellRegistration<DiscoveryPosterCell, DiscoveryItem> { [weak self] cell, _, item in
            guard let self else { return }
            cell.configure(DiscoveryCardConfiguration(
                item: item,
                availability: self.availability.state(for: item),
                onQuickRequest: { [weak self] in self?.request(item) }
            ))
        }
        let chipReg = UICollectionView.CellRegistration<DiscoveryRecentChipCell, String> { cell, _, term in
            cell.configure(title: term) { [weak self] in self?.selectRecent(term) }
        }
        let skeletonReg = UICollectionView.CellRegistration<DiscoverySkeletonCell, Int> { _, _, _ in }

        dataSource = DataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .hint:
                return collectionView.dequeueConfiguredReusableCell(
                    using: hintReg, for: indexPath, item: DiscoveryCopy.searchHint
                )
            case .trending(let entry):
                return collectionView.dequeueConfiguredReusableCell(using: trendingReg, for: indexPath, item: entry)
            case .recent(let term):
                return collectionView.dequeueConfiguredReusableCell(using: chipReg, for: indexPath, item: term)
            case .result(let discoveryItem):
                return collectionView.dequeueConfiguredReusableCell(using: posterReg, for: indexPath, item: discoveryItem)
            case .skeleton(let index):
                return collectionView.dequeueConfiguredReusableCell(using: skeletonReg, for: indexPath, item: index)
            }
        }

        let headerReg = UICollectionView.SupplementaryRegistration<DiscoverySearchSectionHeaderView>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] header, _, indexPath in
            guard let self, let section = self.section(at: indexPath.section) else { return }
            switch section {
            case .trending:
                header.configure(title: DiscoveryCopy.heroEyebrow, actionTitle: nil, onAction: nil)
            case .recents:
                header.configure(
                    title: DiscoveryCopy.recentSearches,
                    actionTitle: DiscoveryCopy.clear,
                    onAction: { [weak self] in self?.clearRecents() }
                )
            case .hint, .results:
                header.configure(title: "", actionTitle: nil, onAction: nil)
            }
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerReg, for: indexPath)
        }
    }

    private func section(at index: Int) -> Section? {
        guard let dataSource else { return nil }
        let sections = dataSource.snapshot().sectionIdentifiers
        return sections.indices.contains(index) ? sections[index] : nil
    }

    private func item(at indexPath: IndexPath) -> Item? {
        dataSource.itemIdentifier(for: indexPath)
    }

    private func renderIdle() {
        var snapshot = Snapshot()
        snapshot.appendSections([.hint])
        snapshot.appendItems([.hint], toSection: .hint)
        if !trending.isEmpty {
            snapshot.appendSections([.trending])
            snapshot.appendItems(trending.map(Item.trending), toSection: .trending)
        }
        if !recents.isEmpty {
            snapshot.appendSections([.recents])
            snapshot.appendItems(recents.map(Item.recent), toSection: .recents)
        }
        dataSource.apply(snapshot, animatingDifferences: false)
        showUnavailable(nil)
        collectionView.collectionViewLayout.invalidateLayout()
        resolveVisibleAvailability()
    }

    /// Shows the loading, empty or failed words over the grid while leaving the scope chips reachable.
    private func showUnavailable(_ configuration: UIContentUnavailableConfiguration?) {
        contentUnavailableConfiguration = configuration
        view.bringSubviewToFront(scopeChips)
    }

    /// Draws the empty state only while no query is being searched, so a trending answer never covers results.
    private func renderIdleIfIdle() {
        guard query.count < Self.minimumCharacters else { return }
        renderIdle()
    }

    private func showIdleState() {
        results = []
        page = 1
        pageCount = nil
        hasMore = false
        isLoadingPage = false
        query = ""
        renderIdle()
    }

    private func showLoadingState() {
        results = []
        page = 1
        pageCount = nil
        hasMore = false
        isLoadingPage = false
        var snapshot = Snapshot()
        snapshot.appendSections([.results])
        snapshot.appendItems((0..<Self.skeletonCount).map(Item.skeleton), toSection: .results)
        dataSource.apply(snapshot, animatingDifferences: false)
        showUnavailable(nil)
        collectionView.collectionViewLayout.invalidateLayout()
    }

    private func beginSearch(_ text: String, debounce: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= Self.minimumCharacters else { return showIdleState() }
        searchTask?.cancel()
        paginationTask?.cancel()
        token &+= 1
        let current = token
        query = trimmed
        page = 1
        pageCount = nil
        hasMore = false
        isLoadingPage = false
        searchTask = Task { [weak self] in
            if debounce { try? await Task.sleep(for: Self.debounce) }
            guard !Task.isCancelled, let self, self.token == current else { return }
            self.showLoadingState()
            do {
                let loaded = try await DiscoveryStore.shared.search(
                    trimmed,
                    kind: self.scope.kind,
                    filters: self.filters,
                    page: 1,
                    limit: Self.pageSize
                )
                guard !Task.isCancelled, self.token == current else { return }
                self.applyFirstPage(loaded)
            } catch {
                guard !Task.isCancelled, self.token == current, !(error is CancellationError) else { return }
                self.showFailure(error)
            }
        }
    }

    private func applyFirstPage(_ loaded: TraktPage<DiscoveryItem>) {
        results = loaded.items
        page = loaded.page
        pageCount = loaded.pageCount
        hasMore = loaded.hasMore(limit: Self.pageSize)
        isLoadingPage = false
        guard !results.isEmpty else { return showNoResults() }
        var snapshot = Snapshot()
        snapshot.appendSections([.results])
        snapshot.appendItems(results.map(Item.result), toSection: .results)
        dataSource.apply(snapshot, animatingDifferences: false)
        showUnavailable(nil)
        collectionView.collectionViewLayout.invalidateLayout()
        resolveVisibleAvailability()
    }

    private func appendPage(_ loaded: TraktPage<DiscoveryItem>) {
        isLoadingPage = false
        page = loaded.page
        pageCount = loaded.pageCount
        hasMore = loaded.hasMore(limit: Self.pageSize)
        let existing = Set(results.map(\.id))
        let additions = loaded.items.filter { !existing.contains($0.id) }
        guard !additions.isEmpty else { return }
        results.append(contentsOf: additions)
        var snapshot = dataSource.snapshot()
        snapshot.appendItems(additions.map(Item.result), toSection: .results)
        dataSource.apply(snapshot, animatingDifferences: false)
        resolveVisibleAvailability()
    }

    private func loadNextPageIfNeeded(at indexPath: IndexPath) {
        guard !results.isEmpty, !isLoadingPage, hasMore else { return }
        guard indexPath.item >= max(results.count - 6, 0) else { return }
        if let pageCount, page >= pageCount { return hasMore = false }
        let text = query
        let kind = scope.kind
        let filters = self.filters
        let current = token
        let next = page + 1
        isLoadingPage = true
        paginationTask = Task { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await DiscoveryStore.shared.search(
                    text,
                    kind: kind,
                    filters: filters,
                    page: next,
                    limit: Self.pageSize
                )
                guard !Task.isCancelled, self.token == current else { return }
                self.appendPage(loaded)
            } catch {
                guard !Task.isCancelled, self.token == current else { return }
                self.isLoadingPage = false
                self.hasMore = false
            }
        }
    }

    private func showNoResults() {
        isLoadingPage = false
        var snapshot = Snapshot()
        snapshot.appendSections([.results])
        dataSource.apply(snapshot, animatingDifferences: false)
        collectionView.collectionViewLayout.invalidateLayout()
        showUnavailable(noResultsConfiguration())
    }

    private func noResultsConfiguration() -> UIContentUnavailableConfiguration {
        var config = UIContentUnavailableConfiguration.search()
        config.image = UIImage(systemName: "magnifyingglass")
        config.text = DiscoveryCopy.noResultsTitle
        config.secondaryText = DiscoveryCopy.noResultsText(query)
        return config
    }

    private func showFailure(_ error: Error) {
        isLoadingPage = false
        var snapshot = Snapshot()
        snapshot.appendSections([.results])
        dataSource.apply(snapshot, animatingDifferences: false)
        collectionView.collectionViewLayout.invalidateLayout()
        showUnavailable(failureConfiguration(message(for: error)))
    }

    private func failureConfiguration(_ message: String) -> UIContentUnavailableConfiguration {
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "exclamationmark.triangle")
        config.text = DiscoveryCopy.loadFailed
        config.secondaryText = message
        var button = UIButton.Configuration.filled()
        button.title = Self.retry
        button.cornerStyle = .capsule
        button.baseBackgroundColor = DiscoveryPalette.accent
        button.baseForegroundColor = DiscoveryPalette.onAccent
        config.button = button
        config.buttonProperties.primaryAction = UIAction { [weak self] _ in
            guard let self, self.query.count >= Self.minimumCharacters else { return }
            self.beginSearch(self.query, debounce: false)
        }
        return config
    }

    private func message(for error: Error) -> String {
        (error as? TraktError)?.errorDescription ?? error.localizedDescription
    }

    private var currentSearchText: String {
        (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func select(scope newScope: DiscoverySearchScope) {
        guard newScope != scope else { return }
        scope = newScope
        scopeChips.select(newScope)
        trending = []
        let text = currentSearchText
        if text.count >= Self.minimumCharacters {
            beginSearch(text, debounce: false)
        } else {
            showIdleState()
            loadTrending()
        }
    }

    private func selectRecent(_ term: String) {
        searchController.isActive = true
        searchController.searchBar.text = term
        beginSearch(term, debounce: false)
    }

    private func loadTrending() {
        trendingTask?.cancel()
        let scope = self.scope
        trendingTask = Task { [weak self] in
            guard let self else { return }
            let entries = await self.trendingEntries(for: scope)
            guard !Task.isCancelled, self.scope == scope else { return }
            self.trending = entries
            self.renderIdleIfIdle()
            self.resolveVisibleAvailability()
        }
    }

    private func trendingEntries(for scope: DiscoverySearchScope) async -> [DiscoveryEntry] {
        guard let kind = scope.kind else {
            async let movies = trendingEntries(kind: .movie, limit: 12)
            async let shows = trendingEntries(kind: .show, limit: 12)
            let movieEntries = await movies
            let showEntries = await shows
            return Self.interleaved(movieEntries, showEntries)
        }
        return await trendingEntries(kind: kind, limit: 20)
    }

    /// The trending chart of one kind, or its popular chart when trending answered nothing.
    private func trendingEntries(kind: DiscoveryKind, limit: Int) async -> [DiscoveryEntry] {
        let trending = (try? await DiscoveryStore.shared.chart(.trending, kind: kind, limit: limit))?.items ?? []
        guard !Task.isCancelled else { return [] }
        if !trending.isEmpty { return trending }
        let popular = (try? await DiscoveryStore.shared.chart(.popular, kind: kind, limit: limit))?.items ?? []
        return popular
    }

    private static func interleaved(_ first: [DiscoveryEntry], _ second: [DiscoveryEntry]) -> [DiscoveryEntry] {
        var seen = Set<String>()
        var mixed: [DiscoveryEntry] = []
        for index in 0..<max(first.count, second.count) {
            if first.indices.contains(index), seen.insert(first[index].id).inserted {
                mixed.append(first[index])
            }
            if second.indices.contains(index), seen.insert(second[index].id).inserted {
                mixed.append(second[index])
            }
        }
        return mixed
    }

    private func presentFilterSheet() {
        Haptics.selection()
        let kind = scope.kind ?? .movie
        if let options = optionCache[kind] {
            showFilterSheet(options: options, kind: kind)
            return
        }
        setFiltersLoading(true)
        optionsTask?.cancel()
        optionsTask = Task { [weak self] in
            guard let self else { return }
            let options = (try? await DiscoveryStore.shared.options(kind: kind)) ?? DiscoveryOptions()
            guard !Task.isCancelled else { return }
            self.setFiltersLoading(false)
            guard kind == (self.scope.kind ?? .movie) else { return }
            if Self.hasChoices(options) { self.optionCache[kind] = options }
            self.showFilterSheet(options: options, kind: kind)
        }
    }

    private static func hasChoices(_ options: DiscoveryOptions) -> Bool {
        !(options.genres.isEmpty && options.languages.isEmpty && options.countries.isEmpty && options.networks.isEmpty)
    }

    private func showFilterSheet(options: DiscoveryOptions, kind: DiscoveryKind) {
        DiscoveryFilterSheet.present(
            filters: filters,
            options: options,
            kind: kind,
            from: self,
            onApply: { [weak self] updated in
                self?.applyFilters(updated)
            }
        )
    }

    private func applyFilters(_ updated: DiscoveryFilters) {
        filters = updated
        updateFilterButton()
        let text = currentSearchText
        if text.count >= Self.minimumCharacters {
            beginSearch(text, debounce: false)
        }
    }

    private func loadRecentSearches() -> [String] {
        let stored = UserDefaults.standard.stringArray(forKey: Self.recentDefaultsKey) ?? []
        var seen = Set<String>()
        let unique = stored.filter { term in
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
            return seen.insert(trimmed.lowercased()).inserted
        }
        return Array(unique.prefix(Self.recentLimit))
    }

    private func rememberSearch(_ term: String) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = loadRecentSearches()
        list.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        list.insert(trimmed, at: 0)
        recents = Array(list.prefix(Self.recentLimit))
        UserDefaults.standard.set(recents, forKey: Self.recentDefaultsKey)
        if query.count < Self.minimumCharacters { renderIdle() }
    }

    private func clearRecents() {
        Haptics.light()
        recents = []
        UserDefaults.standard.removeObject(forKey: Self.recentDefaultsKey)
        renderIdleIfIdle()
    }

    private func resolveVisibleAvailability() {
        let items = collectionView.indexPathsForVisibleItems.compactMap { item(at: $0) }.compactMap(discoveryItem(from:))
        guard !items.isEmpty else { return }
        availability.resolve(items)
    }

    private func discoveryItem(from item: Item) -> DiscoveryItem? {
        switch item {
        case .result(let discoveryItem): return discoveryItem
        case .trending(let entry): return entry.item
        case .hint, .recent, .skeleton: return nil
        }
    }

    private func request(_ item: DiscoveryItem) {
        DiscoveryActions.request(item, api: api, from: self) { [weak self] in
            guard let self else { return }
            self.availability.forget()
            self.availability.resolve([item])
        }
    }

    private func availabilityDidResolve(_ item: DiscoveryItem) {
        var snapshot = dataSource.snapshot()
        var identifiers: [Item] = []
        if let result = results.first(where: { $0.id == item.id }) {
            identifiers.append(.result(result))
        }
        if let entry = trending.first(where: { $0.item.id == item.id }) {
            identifiers.append(.trending(entry))
        }
        let present = identifiers.filter { snapshot.indexOfItem($0) != nil }
        guard !present.isEmpty else { return }
        snapshot.reconfigureItems(present)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func reloadVisibleCards() {
        let cards = collectionView.indexPathsForVisibleItems.compactMap { item(at: $0) }.filter { item in
            switch item {
            case .result, .trending: return true
            case .hint, .recent, .skeleton: return false
            }
        }
        guard !cards.isEmpty else { return }
        var snapshot = dataSource.snapshot()
        let present = cards.filter { snapshot.indexOfItem($0) != nil }
        guard !present.isEmpty else { return }
        snapshot.reconfigureItems(present)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func observeSeerrRequests() {
        availabilityObserver = NotificationCenter.default.addObserver(
            forName: .seerrRequestsChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshAvailability() }
        }
    }

    /// Asks the availability book again after a request or a watchlist change, then redraws the cards on screen.
    private func refreshAvailability() {
        Task { [weak self] in
            await DiscoveryAvailabilityBook.shared.refresh()
            guard let self else { return }
            self.availability.forget()
            self.reloadVisibleCards()
            self.resolveVisibleAvailability()
        }
    }

    private func open(_ item: DiscoveryItem) {
        DiscoveryActions.open(item, api: api, from: self)
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = item(at: indexPath) else { return }
        switch item {
        case .result(let discoveryItem):
            rememberSearch(currentSearchText)
            open(discoveryItem)
        case .trending(let entry):
            open(entry.item)
        case .recent(let term):
            selectRecent(term)
        case .hint, .skeleton:
            break
        }
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        guard let item = item(at: indexPath) else { return }
        switch item {
        case .result(let discoveryItem):
            availability.resolve([discoveryItem])
            loadNextPageIfNeeded(at: indexPath)
        case .trending(let entry):
            availability.resolve([entry.item])
        case .hint, .recent, .skeleton:
            break
        }
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let item = item(at: indexPath), let discoveryItem = discoveryItem(from: item) else {
            return nil
        }
        return UIContextMenuConfiguration(identifier: discoveryItem.id as NSString, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            return DiscoveryActions.menu(
                for: discoveryItem,
                api: self.api,
                host: self,
                onChange: { [weak self] in self?.refreshAvailability() }
            )
        }
    }
}

extension DiscoverySearchViewController: UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        let text = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= Self.minimumCharacters else {
            searchTask?.cancel()
            paginationTask?.cancel()
            token &+= 1
            return showIdleState()
        }
        beginSearch(text, debounce: true)
    }
}

extension DiscoverySearchViewController: UISearchBarDelegate {
    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
        let trimmed = (searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= Self.minimumCharacters else { return }
        beginSearch(trimmed, debounce: false)
        rememberSearch(trimmed)
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        searchTask?.cancel()
        paginationTask?.cancel()
        token &+= 1
        searchController.isActive = false
        searchController.searchBar.text = nil
        showIdleState()
        if UIDevice.current.userInterfaceIdiom == .phone {
            navigationController?.popViewController(animated: true)
        }
    }
}
