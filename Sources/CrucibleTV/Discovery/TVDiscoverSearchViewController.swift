import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// The scope of a Trakt search: one kind of title or both.
enum TVDiscoverSearchScope: String, CaseIterable, Hashable, Sendable {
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

/// Trakt search on Apple TV: a poster grid of what Trakt finds, narrowed by the Discover filters, with the trending chart and
/// the viewer's recent searches before a query is typed.
final class TVDiscoverSearchViewController: TVScreenViewController, UISearchResultsUpdating {
    private enum Section: Hashable, Sendable {
        case scopes, hint, trending, recents, results
    }

    private enum Item: Hashable, Sendable {
        case scope(TVDiscoverSearchScope)
        case filter
        case hint
        case trending(DiscoveryEntry)
        case recent(String)
        case clearRecents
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
    private static let skeletonCount = 18
    private static let filterChipID = "discover.search.filters"
    private static let recentChipPrefix = "discover.search.recent."
    private static let clearChipID = "discover.search.clear"

    private let env: TVAppEnvironment
    private let api: APIClient
    private var dataSource: DataSource!
    private lazy var availability = TVDiscoveryAvailabilityLoader(api: api)
    private var scope: TVDiscoverSearchScope = .both
    private var filters = DiscoveryFilters()
    private var optionCache: [DiscoveryKind: DiscoveryOptions] = [:]
    private var recents: [String] = []
    private var trending: [DiscoveryEntry] = []
    private var results: [DiscoveryItem] = []
    private var query = ""
    private var displayedQuery = ""
    private var page = 1
    private var pageCount: Int?
    private var hasMore = false
    private var isLoadingPage = false
    private var isSearching = false
    private var trendingRequested = false
    private var filtersLoading = false
    private var token = 0
    private lazy var searchSlot = makeTaskSlot()
    private lazy var trendingSlot = makeTaskSlot()
    private lazy var paginationSlot = makeTaskSlot()
    private lazy var optionsSlot = makeTaskSlot()
    private lazy var availabilitySlot = makeTaskSlot()
    nonisolated(unsafe) private var requestsObserver: (any NSObjectProtocol)?

    weak var searchController: UISearchController?
    weak var host: UIViewController?

    init(env: TVAppEnvironment) {
        self.env = env
        api = env.api
        super.init(layout: UICollectionViewLayout())
        collectionView.collectionViewLayout = makeLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let requestsObserver { NotificationCenter.default.removeObserver(requestsObserver) }
    }

    override var hidesBarsWhileScrolling: Bool { false }

    override func playFocused(at indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath),
              let discoveryItem = discoveryItem(from: item),
              TVDiscoveryRequestState(availability.state(for: discoveryItem)).canRequestQuickly else { return false }
        TVDiscoveryActions.request(discoveryItem, env: env, from: navigator, onChange: { [weak self] in
            self?.refreshAvailability()
        })
        return true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        collectionView.backgroundColor = .clear
        collectionView.accessibilityIdentifier = "discover.search.screen"
        configureDataSource()
        availability.onResolved = { [weak self] item in self?.availabilityDidResolve(item) }
        observeSeerrRequests()
        recents = loadRecentSearches()
        renderIdle()
        loadTrending()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if query.count >= Self.minimumCharacters, !isSearching, !isShowingState, results.isEmpty || displayedQuery != query {
            beginSearch(query, debounce: false)
        } else if query.count < Self.minimumCharacters, trending.isEmpty, !trendingRequested {
            loadTrending()
        }
        let stored = loadRecentSearches()
        guard stored != recents else { return }
        recents = stored
        if query.count < Self.minimumCharacters {
            renderIdle()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isSearching = false
        isLoadingPage = false
        if filtersLoading {
            filtersLoading = false
            reconfigureScopeRow()
        }
        if trending.isEmpty {
            trendingRequested = false
        }
    }

    private var navigator: UIViewController {
        host ?? self
    }

    private var currentSearchText: String {
        (searchController?.searchBar.text ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, _ in
            guard let self, let section = self.dataSource?.sectionIdentifier(for: index) else {
                return Self.placeholderSection()
            }
            switch section {
            case .scopes: return Self.scopesSection()
            case .hint: return Self.hintSection()
            case .trending: return TVShelf.poster()
            case .recents: return TVShelf.chips(header: true)
            case .results: return TVShelf.grid(columns: 6)
            }
        }
    }

    private static func placeholderSection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(1))
        let item = NSCollectionLayoutItem(layoutSize: size)
        return NSCollectionLayoutSection(group: .horizontal(layoutSize: size, subitems: [item]))
    }

    private static func scopesSection() -> NSCollectionLayoutSection {
        let section = TVShelf.chips()
        section.contentInsets.bottom = TVMetrics.shelfTopInset
        return section
    }

    private static func hintSection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(88))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let section = NSCollectionLayoutSection(group: .horizontal(layoutSize: size, subitems: [item]))
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: Theme.Space.s, trailing: 0)
        return section
    }

    private func configureDataSource() {
        let chipCell = TVChipCell.registration { [weak self] chip in
            self?.chipSelected(chip)
        }
        let posterCell = TVPosterCell.registration()
        let hintCell = TVHostCell.registration { (_: Item) -> UIView in
            TVDiscoverMessageView(text: DiscoveryCopy.searchHint, symbol: "magnifyingglass")
        }
        let skeletonCell = TVHostCell.registration { (_: Int) -> UIView in
            TVDiscoverSkeletonCardView()
        }

        dataSource = DataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            guard let self else { return nil }
            switch item {
            case .scope, .filter, .recent, .clearRecents:
                guard let chip = self.chip(for: item) else { return nil }
                let cell = collectionView.dequeueConfiguredReusableCell(using: chipCell, for: indexPath, item: chip)
                cell.accessibilityIdentifier = chip.id
                return cell
            case .hint:
                return collectionView.dequeueConfiguredReusableCell(using: hintCell, for: indexPath, item: item)
            case .trending(let entry):
                let card = TVDiscoverCards.card(for: entry.item, availability: self.availability.state(for: entry.item))
                let cell = collectionView.dequeueConfiguredReusableCell(using: posterCell, for: indexPath, item: card)
                cell.accessibilityIdentifier = "discover.search.trending.\(entry.id)"
                return cell
            case .result(let discoveryItem):
                let card = TVDiscoverCards.card(for: discoveryItem, availability: self.availability.state(for: discoveryItem))
                let cell = collectionView.dequeueConfiguredReusableCell(using: posterCell, for: indexPath, item: card)
                cell.accessibilityIdentifier = "discover.search.result.\(discoveryItem.id)"
                return cell
            case .skeleton(let index):
                return collectionView.dequeueConfiguredReusableCell(using: skeletonCell, for: indexPath, item: index)
            }
        }
        adopt(dataSource)

        let header = TVSectionHeaderView.registration { [weak self] indexPath in
            self?.header(at: indexPath)
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private func header(at indexPath: IndexPath) -> TVSectionHeader? {
        guard let section = dataSource.sectionIdentifier(for: indexPath.section) else { return nil }
        switch section {
        case .trending:
            return TVSectionHeader(title: DiscoveryCopy.heroEyebrow)
        case .recents:
            return TVSectionHeader(title: DiscoveryCopy.recentSearches)
        default:
            return nil
        }
    }

    private var scopeItems: [Item] {
        [.scope(.movies), .scope(.shows), .scope(.both), .filter]
    }

    private func chip(for item: Item) -> TVChipItem? {
        switch item {
        case .scope(let chipScope):
            return TVChipItem(
                id: chipScope.accessibilityIdentifier,
                title: chipScope.title,
                isSelected: chipScope == scope,
                isTrakt: true,
                accessibilityHint: String(localized: "Filters the results")
            )
        case .filter:
            return TVChipItem(
                id: Self.filterChipID,
                title: DiscoveryCopy.filters,
                symbol: filtersLoading ? "hourglass" : "line.3.horizontal.decrease",
                isSelected: filters.isActive,
                isDimmed: filtersLoading,
                isTrakt: true,
                accessibilityLabel: DiscoveryCopy.filters
            )
        case .recent(let term):
            return TVChipItem(
                id: Self.recentChipPrefix + term,
                title: term,
                symbol: "clock.arrow.circlepath",
                isTrakt: true,
                accessibilityLabel: String(localized: "Recent search, \(term)"),
                accessibilityHint: String(localized: "Searches again")
            )
        case .clearRecents:
            return TVChipItem(
                id: Self.clearChipID,
                title: DiscoveryCopy.clear,
                symbol: "xmark",
                isTrakt: true,
                accessibilityLabel: String(localized: "Clear recent searches"),
                accessibilityHint: String(localized: "Removes every recent search")
            )
        default:
            return nil
        }
    }

    private func chipSelected(_ chip: TVChipItem) {
        switch chip.id {
        case TVDiscoverSearchScope.movies.accessibilityIdentifier:
            select(scope: .movies)
        case TVDiscoverSearchScope.shows.accessibilityIdentifier:
            select(scope: .shows)
        case TVDiscoverSearchScope.both.accessibilityIdentifier:
            select(scope: .both)
        case Self.filterChipID:
            presentFilters()
        case Self.clearChipID:
            clearRecents()
        default:
            guard chip.id.hasPrefix(Self.recentChipPrefix) else { return }
            selectRecent(String(chip.id.dropFirst(Self.recentChipPrefix.count)))
        }
    }

    private func reconfigureScopeRow() {
        guard dataSource != nil else { return }
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfSection(.scopes) != nil else { return }
        let items = scopeItems.filter { snapshot.indexOfItem($0) != nil }
        guard !items.isEmpty else { return }
        snapshot.reconfigureItems(items)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func renderIdle() {
        results = []
        page = 1
        pageCount = nil
        hasMore = false
        isLoadingPage = false
        var snapshot = Snapshot()
        snapshot.appendSections([.scopes])
        snapshot.appendItems(scopeItems, toSection: .scopes)
        snapshot.appendSections([.hint])
        snapshot.appendItems([.hint], toSection: .hint)
        if !trending.isEmpty {
            snapshot.appendSections([.trending])
            snapshot.appendItems(trending.map { .trending($0) }, toSection: .trending)
        }
        if !recents.isEmpty {
            snapshot.appendSections([.recents])
            snapshot.appendItems(recents.map { .recent($0) } + [.clearRecents], toSection: .recents)
        }
        dataSource.apply(snapshot, animatingDifferences: false)
        showContent()
        collectionView.collectionViewLayout.invalidateLayout()
        resolveVisibleAvailability()
    }

    private func renderIdleIfIdle() {
        guard query.count < Self.minimumCharacters else { return }
        renderIdle()
    }

    private func showIdleState() {
        searchSlot.cancel()
        paginationSlot.cancel()
        token &+= 1
        results = []
        page = 1
        pageCount = nil
        hasMore = false
        isLoadingPage = false
        isSearching = false
        query = ""
        displayedQuery = ""
        renderIdle()
    }

    private func showLoadingState() {
        results = []
        page = 1
        pageCount = nil
        hasMore = false
        isLoadingPage = false
        var snapshot = Snapshot()
        snapshot.appendSections([.scopes])
        snapshot.appendItems(scopeItems, toSection: .scopes)
        snapshot.appendSections([.results])
        snapshot.appendItems((0..<Self.skeletonCount).map { .skeleton($0) }, toSection: .results)
        dataSource.apply(snapshot, animatingDifferences: false)
        showContent()
        collectionView.collectionViewLayout.invalidateLayout()
    }

    private func beginSearch(_ text: String, debounce: Bool) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= Self.minimumCharacters else {
            showIdleState()
            return
        }
        paginationSlot.cancel()
        token &+= 1
        let current = token
        query = trimmed
        page = 1
        pageCount = nil
        hasMore = false
        isLoadingPage = false
        isSearching = true
        searchSlot.run { [weak self] in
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
        isSearching = false
        displayedQuery = query
        guard !results.isEmpty else {
            showNoResults()
            return
        }
        var snapshot = Snapshot()
        snapshot.appendSections([.scopes])
        snapshot.appendItems(scopeItems, toSection: .scopes)
        snapshot.appendSections([.results])
        snapshot.appendItems(results.map { .result($0) }, toSection: .results)
        dataSource.apply(snapshot, animatingDifferences: false)
        showContent()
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
        guard snapshot.indexOfSection(.results) != nil else { return }
        snapshot.appendItems(additions.map { .result($0) }, toSection: .results)
        dataSource.apply(snapshot, animatingDifferences: false)
        resolveVisibleAvailability()
    }

    private func loadNextPageIfNeeded(at indexPath: IndexPath) {
        guard !results.isEmpty, !isLoadingPage, hasMore else { return }
        guard indexPath.item >= max(results.count - 6, 0) else { return }
        if let pageCount, page >= pageCount {
            hasMore = false
            return
        }
        let text = query
        let kind = scope.kind
        let currentFilters = filters
        let current = token
        let next = page + 1
        isLoadingPage = true
        paginationSlot.run { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await DiscoveryStore.shared.search(
                    text,
                    kind: kind,
                    filters: currentFilters,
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
        isSearching = false
        displayedQuery = query
        var snapshot = Snapshot()
        snapshot.appendSections([.scopes])
        snapshot.appendItems(scopeItems, toSection: .scopes)
        dataSource.apply(snapshot, animatingDifferences: false)
        show(state: .empty(
            title: DiscoveryCopy.noResultsTitle,
            message: DiscoveryCopy.noResultsText(query),
            symbol: "magnifyingglass",
            action: nil
        ))
    }

    private func showFailure(_ error: Error) {
        isLoadingPage = false
        isSearching = false
        show(state: .error(
            title: DiscoveryCopy.loadFailed,
            message: message(for: error),
            retryTitle: String(localized: "Retry", comment: "Button that tries loading Trakt search results again")
        ) { [weak self] in
            guard let self, self.query.count >= Self.minimumCharacters else { return }
            self.beginSearch(self.query, debounce: false)
        })
    }

    private func message(for error: Error) -> String {
        (error as? TraktError)?.errorDescription ?? error.localizedDescription
    }

    private func select(scope newScope: TVDiscoverSearchScope) {
        guard newScope != scope else { return }
        scope = newScope
        reconfigureScopeRow()
        trending = []
        trendingRequested = false
        let text = currentSearchText
        if text.count >= Self.minimumCharacters {
            beginSearch(text, debounce: false)
        } else {
            showIdleState()
            loadTrending()
        }
    }

    private func selectRecent(_ term: String) {
        searchController?.searchBar.text = term
        beginSearch(term, debounce: false)
        rememberSearch(term)
    }

    private func loadTrending() {
        let currentScope = scope
        trendingRequested = true
        trendingSlot.run { [weak self] in
            guard let self else { return }
            let entries = await self.trendingEntries(for: currentScope)
            guard !Task.isCancelled, self.scope == currentScope else { return }
            self.trending = entries
            self.renderIdleIfIdle()
            self.resolveVisibleAvailability()
        }
    }

    private func trendingEntries(for scope: TVDiscoverSearchScope) async -> [DiscoveryEntry] {
        guard let kind = scope.kind else {
            async let movies = trendingEntries(kind: .movie, limit: 12)
            async let shows = trendingEntries(kind: .show, limit: 12)
            let movieEntries = await movies
            let showEntries = await shows
            return Self.interleaved(movieEntries, showEntries)
        }
        return await trendingEntries(kind: kind, limit: 20)
    }

    private func trendingEntries(kind: DiscoveryKind, limit: Int) async -> [DiscoveryEntry] {
        let trending = (try? await DiscoveryStore.shared.chart(.trending, kind: kind, limit: limit))?.items ?? []
        guard !Task.isCancelled else { return [] }
        if !trending.isEmpty { return trending }
        return (try? await DiscoveryStore.shared.chart(.popular, kind: kind, limit: limit))?.items ?? []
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

    private func presentFilters() {
        guard !filtersLoading else { return }
        Haptics.selection()
        let kind = scope.kind ?? .movie
        if let options = optionCache[kind] {
            pushFilters(options: options, kind: kind)
            return
        }
        filtersLoading = true
        reconfigureScopeRow()
        optionsSlot.run { [weak self] in
            let options = (try? await DiscoveryStore.shared.options(kind: kind)) ?? DiscoveryOptions()
            guard !Task.isCancelled, let self else { return }
            self.filtersLoading = false
            self.reconfigureScopeRow()
            guard kind == (self.scope.kind ?? .movie) else { return }
            if Self.hasChoices(options) { self.optionCache[kind] = options }
            self.pushFilters(options: options, kind: kind)
        }
    }

    private static func hasChoices(_ options: DiscoveryOptions) -> Bool {
        !(options.genres.isEmpty && options.languages.isEmpty && options.countries.isEmpty && options.networks.isEmpty)
    }

    private func pushFilters(options: DiscoveryOptions, kind: DiscoveryKind) {
        let screen = TVDiscoverFilterViewController(kind: kind, options: options, filters: filters) { [weak self] updated in
            self?.applyFilters(updated)
        }
        TVNavigation.push(screen, from: navigator)
    }

    private func applyFilters(_ updated: DiscoveryFilters) {
        filters = updated
        reconfigureScopeRow()
        let text = currentSearchText
        if text.count >= Self.minimumCharacters {
            beginSearch(text, debounce: false)
        }
    }

    private func loadRecentSearches() -> [String] {
        let stored = UserDefaults.standard.stringArray(forKey: Self.recentDefaultsKey) ?? []
        var seen = Set<String>()
        var unique: [String] = []
        for term in stored {
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            guard seen.insert(trimmed.lowercased()).inserted else { continue }
            unique.append(trimmed)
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
        if query.count < Self.minimumCharacters {
            renderIdle()
        }
    }

    private func clearRecents() {
        Haptics.light()
        recents = []
        UserDefaults.standard.removeObject(forKey: Self.recentDefaultsKey)
        renderIdleIfIdle()
    }

    private func resolveVisibleAvailability() {
        let items = collectionView.indexPathsForVisibleItems
            .compactMap { dataSource.itemIdentifier(for: $0) }
            .compactMap { discoveryItem(from: $0) }
        guard !items.isEmpty else { return }
        availability.resolve(items)
    }

    private func discoveryItem(from item: Item) -> DiscoveryItem? {
        switch item {
        case .result(let discoveryItem): return discoveryItem
        case .trending(let entry): return entry.item
        default: return nil
        }
    }

    private func reconfigure(_ items: [Item]) {
        guard !items.isEmpty, dataSource != nil else { return }
        var snapshot = dataSource.snapshot()
        let present = items.filter { snapshot.indexOfItem($0) != nil }
        guard !present.isEmpty else { return }
        snapshot.reconfigureItems(present)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func availabilityDidResolve(_ item: DiscoveryItem) {
        var identifiers: [Item] = []
        if let result = results.first(where: { $0.id == item.id }) {
            identifiers.append(.result(result))
        }
        if let entry = trending.first(where: { $0.item.id == item.id }) {
            identifiers.append(.trending(entry))
        }
        reconfigure(identifiers)
    }

    private func reloadVisibleCards() {
        let cards = collectionView.indexPathsForVisibleItems.compactMap { indexPath -> Item? in
            guard let item = dataSource.itemIdentifier(for: indexPath) else { return nil }
            switch item {
            case .result, .trending: return item
            default: return nil
            }
        }
        reconfigure(cards)
    }

    private func observeSeerrRequests() {
        requestsObserver = NotificationCenter.default.addObserver(
            forName: .seerrRequestsChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshAvailability() }
        }
    }

    private func refreshAvailability() {
        availabilitySlot.run { [weak self] in
            await DiscoveryAvailabilityBook.shared.refresh()
            guard !Task.isCancelled, let self else { return }
            self.availability.forget()
            self.reloadVisibleCards()
            self.resolveVisibleAvailability()
        }
    }

    func updateSearchResults(for searchController: UISearchController) {
        let text = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= Self.minimumCharacters else {
            showIdleState()
            if trending.isEmpty, !trendingRequested { loadTrending() }
            return
        }
        beginSearch(text, debounce: true)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .result(let discoveryItem):
            let term = currentSearchText.isEmpty ? query : currentSearchText
            rememberSearch(term)
            TVDiscoveryActions.open(discoveryItem, env: env, from: navigator)
        case .trending(let entry):
            TVDiscoveryActions.open(entry.item, env: env, from: navigator)
        case .recent(let term):
            selectRecent(term)
        case .scope, .filter, .clearRecents, .hint, .skeleton:
            break
        }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .result(let discoveryItem):
            availability.resolve([discoveryItem])
            loadNextPageIfNeeded(at: indexPath)
        case .trending(let entry):
            availability.resolve([entry.item])
        case .scope, .filter, .recent, .clearRecents, .hint, .skeleton:
            break
        }
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
        with coordinator: UIFocusAnimationCoordinator
    ) {
        super.collectionView(collectionView, didUpdateFocusIn: context, with: coordinator)
        guard let indexPath = context.nextFocusedIndexPath,
              case .result? = dataSource.itemIdentifier(for: indexPath) else { return }
        loadNextPageIfNeeded(at: indexPath)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first,
              let item = dataSource.itemIdentifier(for: indexPath),
              let discoveryItem = discoveryItem(from: item) else { return nil }
        let menu = TVDiscoveryActions.menu(for: discoveryItem, env: env, host: navigator, onChange: { [weak self] in
            self?.refreshAvailability()
        })
        return TVContextMenu.configuration(menu: menu)
    }
}

extension TVDiscoverSearchViewController: UISearchBarDelegate {
    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
        let trimmed = (searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= Self.minimumCharacters else { return }
        beginSearch(trimmed, debounce: false)
        rememberSearch(trimmed)
    }

}
