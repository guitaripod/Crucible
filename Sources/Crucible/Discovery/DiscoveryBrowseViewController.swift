import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// The whole of one Trakt chart: the same poster cards as the feed, numbered from the chart's start, paged to its end.
final class DiscoveryBrowseViewController: CardCollectionViewController {
    private struct RankedEntry: Hashable {
        let entry: DiscoveryEntry
        let rank: Int
    }

    private enum Item: Hashable {
        case entry(RankedEntry)
        case skeleton(Int)
    }

    private typealias DataSource = UICollectionViewDiffableDataSource<Int, Item>
    private typealias Snapshot = NSDiffableDataSourceSnapshot<Int, Item>

    private static let pageSize = 24
    private static let maximumPages = 20
    private static let skeletonCount = 9
    private static let retry = String(localized: "Retry", comment: "Button that tries loading a Trakt chart again")
    private static let emptyTitle = String(localized: "Nothing on This Chart", comment: "Title of a Trakt chart grid with no titles")
    private static let emptyText = String(localized: "Trakt has nothing for this chart right now.", comment: "Text of a Trakt chart grid with no titles")

    private let api: APIClient
    private let chart: DiscoveryChart
    private let kind: DiscoveryKind
    private var dataSource: DataSource!
    private var coverWatch: CoverWatch?
    private var sideSafeArea = SideSafeAreaWatch()
    private lazy var availability = DiscoveryCardAvailabilityLoader(api: api)
    private var rows: [RankedEntry] = []
    private var page = 0
    private var pageCount: Int?
    private var hasMore = false
    private var isLoadingPage = false
    private var generation = 0
    private var loadTask: Task<Void, Never>?
    private var pageTask: Task<Void, Never>?
    private var resolvedIds: Set<String> = []
    private var resolvedTask: Task<Void, Never>?
    nonisolated(unsafe) private var availabilityObserver: (any NSObjectProtocol)?

    init(api: APIClient, chart: DiscoveryChart, kind: DiscoveryKind) {
        self.api = api
        self.chart = chart
        self.kind = kind
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        loadTask?.cancel()
        pageTask?.cancel()
        resolvedTask?.cancel()
        if let availabilityObserver { NotificationCenter.default.removeObserver(availabilityObserver) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = chart.title
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = Theme.Color.canvas
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.accessibilityIdentifier = "discover.browse"
        collectionView.allowsKeyboardFocus()
        collectionView.keyboardDismissMode = .onDrag
        collectionView.collectionViewLayout = makeLayout()
        collectionView.refreshControl = UIRefreshControl(frame: .zero, primaryAction: UIAction { [weak self] _ in
            self?.reload()
        })
        configureDataSource()
        coverWatch = .redrawing { [weak self] in self?.dataSource }
        availability.onResolved = { [weak self] item in self?.availabilityDidResolve(item) }
        observeSeerrRequests()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (controller: DiscoveryBrowseViewController, _: UITraitCollection) in
            controller.collectionView.collectionViewLayout.invalidateLayout()
        }
        loadFirstPage()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        if sideSafeArea.moved(in: view) { collectionView.collectionViewLayout.invalidateLayout() }
    }

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] _, environment in
            guard let self else { return Self.placeholderSection() }
            return self.gridSection(environment)
        }
    }

    private static func placeholderSection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(1))
        let item = NSCollectionLayoutItem(layoutSize: size)
        return NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [item]))
    }

    /// The library's poster grid, with the chart's subtitle as the section's header.
    private func gridSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let section = Theme.gridLayout(environment: environment, fitsCards: true)
        guard let subtitle = chart.subtitle, !subtitle.isEmpty else { return section }
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(40))
        let header = NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: size, elementKind: UICollectionView.elementKindSectionHeader, alignment: .top
        )
        section.boundarySupplementaryItems = [header]
        return section
    }

    private func configureDataSource() {
        let entryReg = UICollectionView.CellRegistration<DiscoveryPosterCell, RankedEntry> { [weak self] cell, _, row in
            guard let self else { return }
            let showsMovement = self.chart.showsRankMovement
            cell.configure(DiscoveryCardConfiguration(
                item: row.entry.item,
                availability: self.availability.state(for: row.entry.item),
                rank: row.rank,
                delta: showsMovement ? row.entry.delta : nil,
                showsMovement: showsMovement,
                onQuickRequest: { [weak self] in self?.request(row.entry.item) }
            ))
        }
        let skeletonReg = UICollectionView.CellRegistration<DiscoverySkeletonCell, Int> { _, _, _ in }

        dataSource = DataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .entry(let row):
                return collectionView.dequeueConfiguredReusableCell(using: entryReg, for: indexPath, item: row)
            case .skeleton(let index):
                return collectionView.dequeueConfiguredReusableCell(using: skeletonReg, for: indexPath, item: index)
            }
        }

        let headerReg = UICollectionView.SupplementaryRegistration<DiscoveryBrowseSubtitleHeaderView>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { [weak self] header, _, _ in
            guard let self, let subtitle = self.chart.subtitle else { return }
            header.configure(subtitle)
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerReg, for: indexPath)
        }
    }

    private func showSkeletonState() {
        var snapshot = Snapshot()
        snapshot.appendSections([0])
        snapshot.appendItems((0..<Self.skeletonCount).map(Item.skeleton), toSection: 0)
        dataSource.apply(snapshot, animatingDifferences: false)
        contentUnavailableConfiguration = nil
        collectionView.collectionViewLayout.invalidateLayout()
    }

    private func loadFirstPage() {
        loadTask?.cancel()
        pageTask?.cancel()
        generation += 1
        let current = generation
        isLoadingPage = false
        hasMore = false
        if rows.isEmpty { showSkeletonState() }
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await DiscoveryStore.shared.chart(self.chart, kind: self.kind, page: 1, limit: Self.pageSize)
                guard !Task.isCancelled, self.generation == current else { return }
                self.applyFirstPage(loaded)
                self.collectionView.refreshControl?.endRefreshing()
            } catch {
                guard !Task.isCancelled, self.generation == current, !(error is CancellationError) else { return }
                if self.rows.isEmpty { self.showFailure(error) }
                self.collectionView.refreshControl?.endRefreshing()
            }
        }
    }

    private func applyFirstPage(_ loaded: TraktPage<DiscoveryEntry>) {
        rows = rankedRows(from: loaded, excluding: [])
        page = loaded.page
        pageCount = loaded.pageCount
        hasMore = Self.canContinue(after: loaded)
        isLoadingPage = false
        guard !rows.isEmpty else { return showEmpty() }
        var snapshot = Snapshot()
        snapshot.appendSections([0])
        snapshot.appendItems(rows.map(Item.entry), toSection: 0)
        dataSource.apply(snapshot, animatingDifferences: false)
        contentUnavailableConfiguration = nil
        collectionView.collectionViewLayout.invalidateLayout()
        resolveVisibleAvailability()
    }

    private func appendPage(_ loaded: TraktPage<DiscoveryEntry>) {
        isLoadingPage = false
        let existing = Set(rows.map(\.entry.id))
        let additions = rankedRows(from: loaded, excluding: existing)
        page = loaded.page
        pageCount = loaded.pageCount
        hasMore = Self.canContinue(after: loaded)
        guard !additions.isEmpty else { return }
        rows.append(contentsOf: additions)
        var snapshot = dataSource.snapshot()
        snapshot.appendItems(additions.map(Item.entry), toSection: 0)
        dataSource.apply(snapshot, animatingDifferences: false)
        resolveVisibleAvailability()
    }

    /// Numbers the titles from the page's place in the chart, so page two starts where page one ended.
    private func rankedRows(from loaded: TraktPage<DiscoveryEntry>, excluding excluded: Set<String>) -> [RankedEntry] {
        let offset = max(loaded.page - 1, 0) * Self.pageSize
        var seen = excluded
        return loaded.items.enumerated().compactMap { index, entry in
            guard seen.insert(entry.id).inserted else { return nil }
            return RankedEntry(entry: entry, rank: offset + index + 1)
        }
    }

    private static func canContinue(after loaded: TraktPage<DiscoveryEntry>) -> Bool {
        guard loaded.page < maximumPages else { return false }
        return loaded.hasMore(limit: pageSize)
    }

    private func loadNextPageIfNeeded(at indexPath: IndexPath) {
        guard !rows.isEmpty, !isLoadingPage, hasMore, page > 0 else { return }
        guard indexPath.item >= max(rows.count - Self.pageSize, 0) else { return }
        let next = page + 1
        guard next <= Self.maximumPages else { return hasMore = false }
        if let pageCount, next > pageCount { return hasMore = false }
        let current = generation
        isLoadingPage = true
        pageTask = Task { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await DiscoveryStore.shared.chart(self.chart, kind: self.kind, page: next, limit: Self.pageSize)
                guard !Task.isCancelled, self.generation == current else { return }
                self.appendPage(loaded)
            } catch {
                guard !Task.isCancelled, self.generation == current else { return }
                self.isLoadingPage = false
                self.hasMore = false
            }
        }
    }

    private func showEmpty() {
        isLoadingPage = false
        var snapshot = Snapshot()
        snapshot.appendSections([0])
        dataSource.apply(snapshot, animatingDifferences: false)
        collectionView.collectionViewLayout.invalidateLayout()
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "chart.bar.xaxis")
        config.text = Self.emptyTitle
        config.secondaryText = Self.emptyText
        contentUnavailableConfiguration = config
    }

    private func showFailure(_ error: Error) {
        isLoadingPage = false
        var snapshot = Snapshot()
        snapshot.appendSections([0])
        dataSource.apply(snapshot, animatingDifferences: false)
        collectionView.collectionViewLayout.invalidateLayout()
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "exclamationmark.triangle")
        config.text = DiscoveryCopy.loadFailed
        config.secondaryText = message(for: error)
        var button = UIButton.Configuration.filled()
        button.title = Self.retry
        button.cornerStyle = .capsule
        button.baseBackgroundColor = DiscoveryPalette.accent
        button.baseForegroundColor = DiscoveryPalette.onAccent
        config.button = button
        config.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.loadFirstPage() }
        contentUnavailableConfiguration = config
    }

    private func message(for error: Error) -> String {
        (error as? TraktError)?.errorDescription ?? error.localizedDescription
    }

    private func reload() {
        loadFirstPage()
        Task { [weak self] in
            await DiscoveryAvailabilityBook.shared.refresh()
            guard let self else { return }
            self.availability.forget()
            self.reloadVisibleCards()
            self.resolveVisibleAvailability()
        }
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

    /// Asks the availability book again after a request changed what the viewer's server has.
    private func refreshAvailability() {
        Task { [weak self] in
            await DiscoveryAvailabilityBook.shared.refresh()
            guard let self else { return }
            self.availability.forget()
            self.reloadVisibleCards()
            self.resolveVisibleAvailability()
        }
    }

    private func resolveVisibleAvailability() {
        let items = collectionView.indexPathsForVisibleItems.compactMap { indexPath -> DiscoveryItem? in
            guard case .entry(let row) = dataSource.itemIdentifier(for: indexPath) else { return nil }
            return row.entry.item
        }
        guard !items.isEmpty else { return }
        availability.resolve(items)
    }

    private func reloadVisibleCards() {
        let cards = collectionView.indexPathsForVisibleItems.compactMap { indexPath -> Item? in
            guard let identifier = dataSource.itemIdentifier(for: indexPath), case .entry = identifier else { return nil }
            return identifier
        }
        guard !cards.isEmpty else { return }
        var snapshot = dataSource.snapshot()
        let present = cards.filter { snapshot.indexOfItem($0) != nil }
        guard !present.isEmpty else { return }
        snapshot.reconfigureItems(present)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func request(_ item: DiscoveryItem) {
        DiscoveryActions.request(item, api: api, from: self) { [weak self] in
            guard let self else { return }
            self.availability.forget()
            self.availability.resolve([item])
        }
    }

    /// Cards learn where they stand on the server one by one as they come on screen; those that did within a moment of each other
    /// are drawn again together, so a fast scroll updates the list a few times a second instead of once a card.
    private func availabilityDidResolve(_ item: DiscoveryItem) {
        resolvedIds.insert(item.id)
        guard resolvedTask == nil else { return }
        resolvedTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, let self else { return }
            resolvedTask = nil
            redrawResolved()
        }
    }

    private func redrawResolved() {
        let ids = resolvedIds
        resolvedIds = []
        var snapshot = dataSource.snapshot()
        let cards = rows.filter { ids.contains($0.entry.id) }.map(Item.entry).filter { snapshot.indexOfItem($0) != nil }
        guard !cards.isEmpty else { return }
        snapshot.reconfigureItems(cards)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func open(_ item: DiscoveryItem) {
        DiscoveryActions.open(item, api: api, from: self)
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard case .entry(let row) = dataSource.itemIdentifier(for: indexPath) else { return }
        open(row.entry.item)
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        guard case .entry(let row) = dataSource.itemIdentifier(for: indexPath) else { return }
        availability.resolve([row.entry.item])
        loadNextPageIfNeeded(at: indexPath)
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first,
              case .entry(let row) = dataSource.itemIdentifier(for: indexPath) else { return nil }
        let item = row.entry.item
        return UIContextMenuConfiguration(identifier: item.id as NSString, previewProvider: nil) { [weak self] _ in
            guard let self else { return nil }
            return DiscoveryActions.menu(
                for: item,
                api: self.api,
                host: self,
                onChange: { [weak self] in self?.refreshAvailability() }
            )
        }
    }
}

/// The chart's subtitle above its grid, in the app's quiet reading text.
private final class DiscoveryBrowseSubtitleHeaderView: UICollectionReusableView {
    private let subtitleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        subtitleLabel.font = DiscoveryType.shelfSubtitle
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.textColor = Theme.Color.labelSecondary
        subtitleLabel.numberOfLines = 0
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(subtitleLabel)
        NSLayoutConstraint.activate([
            subtitleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            subtitleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            subtitleLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        subtitleLabel.text = nil
    }

    func configure(_ subtitle: String) {
        subtitleLabel.text = subtitle
    }
}
