import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarCore
import UIKit

final class ActivityHistoryViewController: UICollectionViewController, UISearchResultsUpdating {
    private enum Section: Hashable {
        case controls
        case week
        case day(Date)
        case footer
    }

    private enum Entry: Hashable {
        case controls
        case week
        case item(HistoryItem)
        case footer
    }

    private let api: APIClient
    private var dataSource: UICollectionViewDiffableDataSource<Section, Entry>!
    private var coverWatch: CoverWatch?
    private let feed: HistoryFeed
    private let searchController = UISearchController(searchResultsController: nil)
    private var playTask: Task<Void, Never>?
    private var playerCoordinator: PlayerCoordinator?
    private var filter: HistoryFilter = .all
    private var busyIDs: Set<String> = []
    private var serverState: ServerStateFollower?
    private var searchQuery = ""
    private var searchResultCount = 0
    private var week: HistoryWeek?
    private var daySummaries: [Date: String] = [:]
    private var footerRetrying = false
    private var ratingOverrides: [String: UserRating] = [:]
    private var clearedRatings: Set<String> = []
    private var ratingTasks: [String: Task<Void, Never>] = [:]
    private var listedGuids: Set<String> = []
    private var watchlistLoaded = false
    private var watchlistTask: Task<Void, Never>?

    init(api: APIClient) {
        self.api = api
        self.feed = HistoryFeed(api: api)
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        playTask?.cancel()
        watchlistTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Watch History")
        navigationItem.largeTitleDisplayMode = .always
        view.backgroundColor = Theme.Color.canvas
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.allowsKeyboardFocus()
        collectionView.keyboardDismissMode = .onDrag
        collectionView.collectionViewLayout = makeLayout()

        configureSearchController()
        navigationItem.rightBarButtonItem = SortMenu.barButtonItem({ [feed] in feed.sortMenu }, onSelect: { [weak self] in self?.changeOrder($0) })
        configureDataSource()

        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in self?.feed.refresh() }, for: .valueChanged)
        collectionView.refreshControl = refresh
        collectionView.prefetchDataSource = self
        loadWatchlist()
        contentUnavailableConfiguration = UIContentUnavailableConfiguration.loading()
        feed.onEvent = { [weak self] event in self?.handle(event) }
        coverWatch = .redrawing { [weak self] in self?.dataSource }
        serverState = ServerStateFollower(matching: { $0.everything || $0.movesWatchState }, isOnScreen: { [weak self] in
            self?.viewIfLoaded?.window != nil
        }, refresh: { [weak self] in
            self?.feed.refreshTop()
        })
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("history", feature: true)
    }

    /// Plays made since the list was loaded, here or anywhere else, go on top when the screen comes back.
    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        feed.refreshTop()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isMovingFromParent {
            feed.cancel()
            watchlistTask?.cancel()
        }
    }

    private func configureSearchController() {
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.keepBarsOnPad()
        let searchBar = searchController.searchBar
        searchBar.placeholder = String(localized: "Search")
        searchBar.tintColor = Theme.Color.accentText
        searchBar.autocapitalizationType = .none
        searchBar.autocorrectionType = .no
        searchBar.returnKeyType = .search
        searchBar.searchTextField.accessibilityIdentifier = "history.search"
        navigationItem.searchController = searchController
        updateSearchPresentation()
        definesPresentationContext = true
        registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (controller: ActivityHistoryViewController, _: UITraitCollection) in
            controller.updateSearchPresentation()
        }
    }

    /// A phone keeps the search field under the title; a large screen leaves it a pull away, so the title and the week keep
    /// their room.
    private func updateSearchPresentation() {
        navigationItem.hidesSearchBarWhenScrolling = traitCollection.horizontalSizeClass != .compact
    }

    func updateSearchResults(for searchController: UISearchController) {
        let query = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard query != searchQuery else { return }
        searchQuery = query
        applySnapshot()
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            guard let self, let section = self.section(at: sectionIndex) else { return Self.emptySection() }
            switch section {
            case .controls:
                return self.listSection(environment: environment, isControls: true)
            case .week:
                return self.cardSection(environment: environment, estimatedHeight: 132, bottom: Theme.Space.s)
            case .day:
                return self.listSection(environment: environment, isControls: false)
            case .footer:
                return self.cardSection(environment: environment, estimatedHeight: 88, bottom: Theme.Space.l)
            }
        }
    }

    private func section(at index: Int) -> Section? {
        let sections = dataSource?.snapshot().sectionIdentifiers ?? []
        return sections.indices.contains(index) ? sections[index] : nil
    }

    private static func emptySection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(1))
        let item = NSCollectionLayoutItem(layoutSize: size)
        return NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [item]))
    }

    private func listSection(environment: NSCollectionLayoutEnvironment, isControls: Bool) -> NSCollectionLayoutSection {
        var config = UICollectionLayoutListConfiguration(appearance: .plain)
        config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in self?.removeAction(at: indexPath) }
        config.leadingSwipeActionsConfigurationProvider = { [weak self] indexPath in self?.playAction(at: indexPath) }
        config.backgroundColor = Theme.Color.canvas
        config.headerMode = isControls ? .none : .supplementary
        config.showsSeparators = !isControls
        config.separatorConfiguration.color = Theme.Color.separator
        config.itemSeparatorHandler = { _, sectionConfiguration in
            var separator = sectionConfiguration
            separator.topSeparatorVisibility = .hidden
            separator.bottomSeparatorInsets = NSDirectionalEdgeInsets(top: 0, leading: 74, bottom: 0, trailing: 0)
            return separator
        }
        let listSection = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
        listSection.boundarySupplementaryItems.first { $0.elementKind == UICollectionView.elementKindSectionHeader }?.pinToVisibleBounds = true
        Theme.centerReadable(listSection, environment)
        return listSection
    }

    private func cardSection(environment: NSCollectionLayoutEnvironment, estimatedHeight: CGFloat, bottom: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(estimatedHeight))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        let gutter = Theme.Room(environment).gutter
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: gutter, bottom: bottom, trailing: gutter)
        Theme.centerReadable(section, environment)
        return section
    }

    private func configureDataSource() {
        let controlsCell = UICollectionView.CellRegistration<UICollectionViewListCell, Entry> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = controlsConfiguration()
            cell.backgroundConfiguration = .clear()
        }

        let itemCell = UICollectionView.CellRegistration<UICollectionViewListCell, HistoryItem> { [weak self] cell, _, entry in
            guard let self else { return }
            cell.contentConfiguration = rowConfiguration(for: entry)
            cell.accessibilityIdentifier = "history.row.\(entry.uniqueId)"
            cell.configurationUpdateHandler = { cell, state in
                var background = UIBackgroundConfiguration.clear()
                if state.isHighlighted || state.isSelected {
                    background.backgroundColor = Theme.Color.surfaceRaised
                }
                cell.backgroundConfiguration = background
            }
        }

        let weekCell = UICollectionView.CellRegistration<HistoryWeekCell, Entry> { [weak self] cell, _, _ in
            guard let self, let week else { return }
            cell.configure(with: week) { [weak self] in self?.openStatistics() }
            cell.accessibilityIdentifier = "history.week"
        }

        let footerCell = UICollectionView.CellRegistration<HistoryLoadMoreCell, Entry> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.configure(isRetrying: footerRetrying) { [weak self] in self?.retryMore() }
            cell.accessibilityIdentifier = "history.loadMore"
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, entry in
            switch entry {
            case .controls:
                return collectionView.dequeueConfiguredReusableCell(using: controlsCell, for: indexPath, item: entry)
            case .week:
                return collectionView.dequeueConfiguredReusableCell(using: weekCell, for: indexPath, item: entry)
            case .item(let item):
                return collectionView.dequeueConfiguredReusableCell(using: itemCell, for: indexPath, item: item)
            case .footer:
                return collectionView.dequeueConfiguredReusableCell(using: footerCell, for: indexPath, item: entry)
            }
        }

        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] header, _, indexPath in
            guard let self, let date = date(forSection: indexPath.section) else { return }
            header.contentConfiguration = dayHeaderConfiguration(for: date)
            header.backgroundColor = Theme.Color.canvas
            var background = UIBackgroundConfiguration.clear()
            background.backgroundColor = Theme.Color.canvas
            header.backgroundConfiguration = background
            header.accessibilityTraits = .header
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private func controlsConfiguration() -> HistoryControlsConfiguration {
        let chips = HistoryFilter.allCases.map { FilterChipsView.Chip(id: $0.rawValue, title: $0.title, isSelected: $0 == filter) }
        let summary = searchQuery.isEmpty || searchResultCount == 0 ? nil : HistorySummary.playsText(searchResultCount)
        return HistoryControlsConfiguration(chips: chips, summary: summary) { [weak self] id in
            guard let self, let selected = HistoryFilter(rawValue: id), selected != filter else { return }
            filter = selected
            applySnapshot()
        }
    }

    private func rowConfiguration(for entry: HistoryItem) -> HistoryRowConfiguration {
        let row = entry.row
        return HistoryRowConfiguration(
            posterPath: row.posterPath,
            title: row.title,
            subtitle: row.subtitle,
            meta: row.timeText,
            isBusy: busyIDs.contains(entry.uniqueId),
            userRating: rating(for: entry),
            coversRating: CoverBook.shared.covers(.stars, of: entry.coverSubject),
            rateIdentifier: "history.rate.\(entry.uniqueId)",
            onPlay: { [weak self] in self?.playAgain(entry) },
            onRate: { [weak self] source in self?.rate(entry, from: source) }
        )
    }

    /// Reads the history from its other end; the rows on screen go at once, since none of them lead it any more.
    private func changeOrder(_ key: String) {
        feed.setSort(key: key)
        applySnapshot()
    }

    private var activeItems: [HistoryItem] {
        let items = feed.items(matching: filter)
        guard !searchQuery.isEmpty else { return items }
        return items.filter { matches($0, query: searchQuery) }
    }

    private func matches(_ item: HistoryItem, query: String) -> Bool {
        if item.visibleTitle.localizedStandardContains(query) { return true }
        if let show = item.grandparentTitle, show.localizedStandardContains(query) { return true }
        return false
    }

    private func applySnapshot() {
        let visible = activeItems
        searchResultCount = visible.count
        week = searchQuery.isEmpty && feed.isNewestFirst ? HistoryWeek.make(for: visible, now: Date()) : nil

        var snapshot = NSDiffableDataSourceSnapshot<Section, Entry>()
        snapshot.appendSections([.controls])
        snapshot.appendItems([.controls], toSection: .controls)
        if week != nil {
            snapshot.appendSections([.week])
            snapshot.appendItems([.week], toSection: .week)
        }

        let groups = HistoryDay.groups(of: visible, calendar: .current)
        daySummaries = Dictionary(uniqueKeysWithValues: groups.compactMap { group in
            HistorySummary.detail(for: group.items).map { (group.day, $0) }
        })
        for group in groups {
            snapshot.appendSections([.day(group.day)])
            snapshot.appendItems(group.items.map { .item($0) }, toSection: .day(group.day))
        }

        let showsFooter = !visible.isEmpty && feed.pager.hasFailed && feed.pager.hasMore
        if showsFooter {
            snapshot.appendSections([.footer])
            snapshot.appendItems([.footer], toSection: .footer)
        }

        let existing = dataSource.snapshot()
        if existing.indexOfItem(.controls) != nil {
            snapshot.reconfigureItems([.controls])
        }
        if week != nil, existing.indexOfItem(.week) != nil {
            snapshot.reconfigureItems([.week])
        }
        if showsFooter, existing.indexOfItem(.footer) != nil {
            snapshot.reconfigureItems([.footer])
        }

        let animated = !UIAccessibility.isReduceMotionEnabled && searchQuery.isEmpty && !feed.items.isEmpty && existing.numberOfItems > 1
        dataSource.apply(snapshot, animatingDifferences: animated) { [weak self] in
            self?.refreshVisibleDayHeaders()
            self?.updateContentUnavailable()
        }
        if searchQuery.isEmpty {
            feed.loadMoreIfNeeded(visibleCount: visible.count)
        }
    }

    private func reconfigure(_ item: HistoryItem) {
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(.item(item)) != nil else { return }
        snapshot.reconfigureItems([.item(item)])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func reconfigureFooter() {
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(.footer) != nil else { return }
        snapshot.reconfigureItems([.footer])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func handle(_ event: HistoryFeed.Event) {
        finishRefreshing()
        footerRetrying = false
        applySnapshot()
    }

    private func updateContentUnavailable() {
        if !searchQuery.isEmpty {
            contentUnavailableConfiguration = searchUnavailableConfiguration()
            return
        }
        contentUnavailableConfiguration = feedUnavailableConfiguration()
    }

    private func feedUnavailableConfiguration() -> UIContentUnavailableConfiguration? {
        let state = feed.emptyState(filter: filter)
        if state == .loading {
            return .loading()
        }
        guard let content = state.content else { return nil }
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: content.symbolName)
        config.imageProperties.tintColor = Theme.Color.labelTertiary
        config.text = content.title
        config.textProperties.font = Theme.Font.title3
        config.textProperties.color = Theme.Color.label
        if let message = content.message {
            config.secondaryText = message
            config.secondaryTextProperties.font = Theme.Font.subheadline
            config.secondaryTextProperties.color = Theme.Color.labelSecondary
        }
        if state == .loadFailed {
            config.button = ThemeButton.primaryConfiguration(title: String(localized: "Try Again"))
            config.buttonProperties.primaryAction = UIAction { [weak self] _ in
                self?.contentUnavailableConfiguration = UIContentUnavailableConfiguration.loading()
                self?.feed.retry()
            }
        }
        return config
    }

    private func searchUnavailableConfiguration() -> UIContentUnavailableConfiguration? {
        if feed.items.isEmpty {
            return feedUnavailableConfiguration()
        }
        guard activeItems.isEmpty else { return nil }
        var config = UIContentUnavailableConfiguration.search()
        config.image = UIImage(systemName: "magnifyingglass")
        config.imageProperties.tintColor = Theme.Color.labelTertiary
        config.text = String(localized: "No results for “\(searchQuery)”")
        config.textProperties.font = Theme.Font.title3
        config.textProperties.color = Theme.Color.label
        return config
    }

    private func finishRefreshing() {
        guard collectionView.refreshControl?.isRefreshing == true else { return }
        collectionView.refreshControl?.endRefreshing()
        Haptics.soft()
    }

    private func openStatistics() {
        Haptics.light()
        navigationController?.pushViewController(StatisticsViewController(api: api, entry: .homeWeek), animated: true)
    }

    private func playAgain(_ entry: HistoryItem) {
        guard !busyIDs.contains(entry.uniqueId) else { return }
        Haptics.light()
        busyIDs.insert(entry.uniqueId)
        reconfigure(entry)
        playTask = Task { [weak self] in
            guard let self else { return }
            defer {
                busyIDs.remove(entry.uniqueId)
                reconfigure(entry)
            }
            do {
                let found = try await feed.metadata(for: entry)
                guard !Task.isCancelled else { return }
                guard let metadata = found else {
                    presentPlaybackError { [weak self] in self?.playAgain(entry) }
                    return
                }
                playerCoordinator = Theme.quickPlay(api: api, item: metadata, from: self)
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.error("History play again failed for \(entry.ratingKey): \(error.localizedDescription)", category: .playback)
                presentPlaybackError { [weak self] in self?.playAgain(entry) }
            }
        }
    }

    private func rating(for item: HistoryItem) -> UserRating? {
        if clearedRatings.contains(item.ratingKey) { return nil }
        return ratingOverrides[item.ratingKey] ?? item.userRating
    }

    private func rate(_ item: HistoryItem, from source: UIView) {
        Haptics.light()
        RatingViewController.present(from: self, source: source, title: item.visibleTitle, rating: rating(for: item)) { [weak self] rating in
            self?.storeRating(rating, for: item)
        }
    }

    /// Shows the new rating on every row of the title at once, then sends it. A refused save puts the row back and says
    /// so, so the stars never claim a rating the server does not have.
    private func storeRating(_ rating: UserRating?, for item: HistoryItem) {
        let previous = self.rating(for: item)
        applyRating(rating, for: item.ratingKey)
        let key = item.ratingKey
        let api = api
        let previousTask = ratingTasks[key]
        ratingTasks[key] = Task { @MainActor [weak self] in
            await previousTask?.value
            guard !Task.isCancelled, let self else { return }
            self.applyRating(rating, for: key)
            do {
                try await RatingService.setRating(rating, ratingKey: key, api: api)
            } catch {
                self.applyRating(previous, for: key)
                Haptics.error()
                presentSimpleAlert(title: String(localized: "Couldn’t Save Rating"), message: error.localizedDescription)
            }
        }
    }

    private func applyRating(_ rating: UserRating?, for ratingKey: String) {
        if let rating {
            ratingOverrides[ratingKey] = rating
            clearedRatings.remove(ratingKey)
        } else {
            ratingOverrides.removeValue(forKey: ratingKey)
            clearedRatings.insert(ratingKey)
        }
        reconfigureRating(ratingKey)
    }

    private func reconfigureRating(_ ratingKey: String) {
        var snapshot = dataSource.snapshot()
        let rows = snapshot.itemIdentifiers.filter { entry in
            if case .item(let item) = entry { return item.ratingKey == ratingKey }
            return false
        }
        guard !rows.isEmpty else { return }
        snapshot.reconfigureItems(rows)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func loadWatchlist() {
        watchlistTask?.cancel()
        let token = api.token
        watchlistTask = Task { [weak self] in
            let items = try? await WatchlistService.items(token: token)
            guard !Task.isCancelled, let self else { return }
            self.listedGuids = Set((items ?? []).compactMap(\.guid))
            self.watchlistLoaded = items != nil
        }
    }

    private func watchlistAction(for item: HistoryItem) -> UIAction? {
        guard watchlistLoaded, ["movie", "show"].contains(item.type), let guid = item.guid else { return nil }
        let isListed = listedGuids.contains(guid)
        return UIAction(
            title: isListed ? WatchlistService.remove : WatchlistService.add,
            image: UIImage(systemName: isListed ? "bookmark.slash" : "bookmark")
        ) { [weak self] _ in
            self?.toggleWatchlist(guid: guid)
        }
    }

    private func toggleWatchlist(guid: String) {
        let adding = !listedGuids.contains(guid)
        if adding {
            listedGuids.insert(guid)
        } else {
            listedGuids.remove(guid)
        }
        Haptics.light()
        let token = api.token
        Task { @MainActor [weak self] in
            do {
                if adding {
                    try await WatchlistService.add(guid: guid, token: token)
                } else {
                    try await WatchlistService.remove(guid: guid, token: token)
                }
                Haptics.success()
            } catch {
                guard let self else { return }
                if adding {
                    listedGuids.remove(guid)
                } else {
                    listedGuids.insert(guid)
                }
                Haptics.error()
                presentSimpleAlert(title: String(localized: "Couldn’t Update"), message: error.localizedDescription)
            }
        }
    }

    private func openShow(_ ratingKey: String) {
        navigationController?.pushViewController(ShowDetailViewController(api: api, showRatingKey: ratingKey), animated: true)
    }

    private func play(_ item: PlexMetadata) {
        Haptics.light()
        playerCoordinator = Theme.quickPlay(api: api, item: item, from: self)
    }

    /// The download control as the title's own page builds it, loaded when the menu item is opened: the item's metadata
    /// is not in the history row.
    private func downloadElement(for entry: HistoryItem) -> UIDeferredMenuElement {
        UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self else { completion([]); return }
            Task { @MainActor in
                guard let metadata = try? await feed.metadata(for: entry) else { completion([]); return }
                completion([DetailDownload.menu(for: metadata, onPlayOffline: nil)])
            }
        }
    }

    /// The playlist picker as the title's own menu builds it, loaded with the item's metadata when the menu opens.
    private func playlistElement(for entry: HistoryItem) -> UIDeferredMenuElement {
        UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self else { completion([]); return }
            Task { @MainActor in
                guard let metadata = try? await feed.metadata(for: entry) else { completion([]); return }
                completion([PlaylistMenu.addMenu(for: [metadata], api: api, host: self)])
            }
        }
    }

    /// Next Episode is offered only when the server has one, so the row never promises a step that is not there.
    private func nextEpisodeElement(for entry: HistoryItem) -> UIDeferredMenuElement? {
        guard entry.type == "episode", let seasonKey = entry.parentRatingKey else { return nil }
        return UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self else { completion([]); return }
            Task { @MainActor in
                do {
                    guard let next = try await MovieDetailLoader.nextEpisode(after: entry.ratingKey, inSeason: seasonKey, api: api) else {
                        completion([])
                        return
                    }
                    completion([UIAction(title: String(localized: "Play Next Episode"), image: UIImage(systemName: "forward.end.fill")) { [weak self] _ in
                        self?.play(next)
                    }])
                } catch {
                    completion([])
                }
            }
        }
    }

    private func menu(for entry: HistoryItem, at indexPath: IndexPath) -> UIMenu {
        let current = rating(for: entry)
        let primary: [UIMenuElement] = [
            UIAction(title: String(localized: "Play Again"), image: UIImage(systemName: "play.fill")) { [weak self] _ in
                self?.playAgain(entry)
            },
            UIAction(title: UserRatingCopy.actionTitle(for: current, isCovered: current != nil && CoverBook.shared.covers(.stars, of: entry.coverSubject)), image: UIImage(systemName: current == nil ? "star" : "star.fill")) { [weak self] _ in
                guard let self, let cell = collectionView.cellForItem(at: indexPath) else { return }
                Haptics.light()
                rate(entry, from: cell)
            },
        ]
        var save = [UIMenuElement]()
        if let watchlist = watchlistAction(for: entry) {
            save.append(watchlist)
        }
        if entry.type == "movie" || entry.type == "episode" {
            save.append(downloadElement(for: entry))
        }
        save.append(playlistElement(for: entry))
        var navigate: [UIMenuElement] = [
            UIAction(title: String(localized: "Go to Details"), image: UIImage(systemName: "info.circle")) { [weak self] _ in
                self?.open(entry)
            },
        ]
        if case .episode(_, let showKey, _) = entry.destination, let showKey {
            navigate.append(UIAction(title: String(localized: "Go to Show"), image: UIImage(systemName: "tv")) { [weak self] _ in
                self?.openShow(showKey)
            })
        }
        if let next = nextEpisodeElement(for: entry) {
            navigate.append(next)
        }
        if entry.type == "movie" || entry.type == "episode" {
            navigate.append(CoverMenu.menu(for: entry.coverSubject, isShow: entry.type == "episode"))
        }
        var groups: [UIMenuElement] = [UIMenu(options: .displayInline, children: primary)]
        if !save.isEmpty {
            groups.append(UIMenu(options: .displayInline, children: save))
        }
        groups.append(UIMenu(options: .displayInline, children: navigate))
        groups.append(UIMenu(options: .displayInline, children: ShareActions.elements(WatchCardOrigin(history: entry.destination), api: api, host: self)))
        if ServerOwnership.allows(.forget, on: entry.ratingKey), entry.historyKey != nil {
            groups.append(UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "Remove from History"), image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                    self?.remove(entry)
                },
            ]))
        }
        return UIMenu(children: groups)
    }

    /// The owner's swipe that deletes a play from the server's watch history, which also takes it out of every app's
    /// history and the server's own statistics.
    private func removeAction(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard case .item(let entry) = dataSource.itemIdentifier(for: indexPath), ServerOwnership.allows(.forget, on: entry.ratingKey),
              entry.historyKey != nil else { return nil }
        let remove = UIContextualAction(style: .destructive, title: String(localized: "Remove", comment: "Swipe action that deletes a play from the server's watch history")) { [weak self] _, _, done in
            done(true)
            self?.remove(entry)
        }
        remove.image = UIImage(systemName: "trash")
        return UISwipeActionsConfiguration(actions: [remove])
    }

    private func playAction(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard case .item(let entry) = dataSource.itemIdentifier(for: indexPath) else { return nil }
        let play = UIContextualAction(style: .normal, title: String(localized: "Play")) { [weak self] _, _, done in
            done(true)
            self?.playAgain(entry)
        }
        play.image = UIImage(systemName: "play.fill")
        play.backgroundColor = Theme.Color.accent
        let configuration = UISwipeActionsConfiguration(actions: [play])
        configuration.performsFirstActionWithFullSwipe = true
        return configuration
    }

    private func remove(_ entry: HistoryItem) {
        guard let historyKey = entry.historyKey else { return }
        let api = api
        ManageMenus.run(host: self) { [weak self] in
            try await LibraryManagement.deleteHistoryEntry(historyKey: historyKey, api: api)
            self?.feed.drop(entry)
            self?.applySnapshot()
        }
    }

    private func presentPlaybackError(retry: (() -> Void)? = nil) {
        Haptics.error()
        let alert = UIAlertController(title: String(localized: "Couldn't Start Playback"), message: String(localized: "The server didn't return this title. Try again in a moment."), preferredStyle: .alert)
        if let retry {
            alert.addAction(UIAlertAction(title: String(localized: "Try Again"), style: .default) { _ in retry() })
        }
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }

    private func retryMore() {
        guard !footerRetrying else { return }
        footerRetrying = true
        reconfigureFooter()
        feed.prefetchMore()
        guard !feed.pager.isLoadingMore else { return }
        footerRetrying = false
        reconfigureFooter()
    }

    private func open(_ entry: HistoryItem) {
        switch entry.destination {
        case .episode(let ratingKey, let showRatingKey, let seasonRatingKey):
            let vc = MediaDetailViewController(
                api: api,
                ratingKey: ratingKey,
                mediaType: "episode",
                showRatingKey: showRatingKey,
                seasonRatingKey: seasonRatingKey
            )
            navigationController?.pushViewController(vc, animated: true)
        case .show(let ratingKey):
            let vc = ShowDetailViewController(api: api, showRatingKey: ratingKey)
            navigationController?.pushViewController(vc, animated: true)
        case .movie(let ratingKey):
            let vc = MediaDetailViewController(api: api, ratingKey: ratingKey, mediaType: "movie")
            navigationController?.pushViewController(vc, animated: true)
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard case .item(let entry) = dataSource.itemIdentifier(for: indexPath) else { return }
        open(entry)
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, case .item(let entry) = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return UIContextMenuConfiguration(identifier: entry.uniqueId as NSString, previewProvider: nil) { [weak self] _ in
            self?.menu(for: entry, at: indexPath)
        }
    }

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        if case .item = dataSource.itemIdentifier(for: indexPath) { return true }
        return false
    }

    override func collectionView(_ collectionView: UICollectionView, canFocusItemAt indexPath: IndexPath) -> Bool {
        self.collectionView(collectionView, shouldSelectItemAt: indexPath)
    }
}

extension ActivityHistoryViewController {
    private func date(forSection section: Int) -> Date? {
        let identifiers = dataSource.snapshot().sectionIdentifiers
        guard identifiers.indices.contains(section), case .day(let date) = identifiers[section] else { return nil }
        return date
    }

    private func dayHeaderConfiguration(for date: Date) -> HistoryDayHeaderConfiguration {
        HistoryDayHeaderConfiguration(
            title: HistoryDay.title(for: date, now: Date(), calendar: .current),
            detail: daySummaries[date]
        )
    }

    private func refreshVisibleDayHeaders() {
        let sections = dataSource.snapshot().sectionIdentifiers
        for (index, section) in sections.enumerated() {
            guard case .day(let date) = section else { continue }
            let indexPath = IndexPath(item: 0, section: index)
            guard let header = collectionView.supplementaryView(forElementKind: UICollectionView.elementKindSectionHeader, at: indexPath) as? UICollectionViewListCell else { continue }
            header.contentConfiguration = dayHeaderConfiguration(for: date)
        }
    }
}

extension ActivityHistoryViewController: UICollectionViewDataSourcePrefetching {
    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        let snapshot = dataSource.snapshot()
        guard let lastDay = snapshot.sectionIdentifiers.last(where: { section in
            if case .day = section { return true }
            return false
        }), let sectionIndex = snapshot.sectionIdentifiers.firstIndex(of: lastDay) else { return }
        let lastCount = snapshot.numberOfItems(inSection: lastDay)
        let reachingEnd = indexPaths.contains { $0.section == sectionIndex && HistoryPager.isWithinPrefetchWindow(position: $0.item, count: lastCount) }
        if reachingEnd {
            feed.prefetchMore()
        }
    }
}
