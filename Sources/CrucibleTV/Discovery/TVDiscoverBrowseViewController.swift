import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// The whole of one Trakt chart on Apple TV: the same poster cards as the feed, numbered from the chart's start, paged to
/// its end.
final class TVDiscoverBrowseViewController: TVScreenViewController {
    private struct Row: Hashable, Sendable {
        let entry: DiscoveryEntry
        let rank: Int
        var id: String { entry.id }
    }

    private typealias DataSource = UICollectionViewDiffableDataSource<Int, Row>
    private typealias Snapshot = NSDiffableDataSourceSnapshot<Int, Row>

    private static let pageSize = 24
    private static let maximumPages = 20

    private let env: TVAppEnvironment
    private let chart: DiscoveryChart
    private let kind: DiscoveryKind
    private var dataSource: DataSource!
    private lazy var availability = TVDiscoveryAvailabilityLoader(api: env.api)
    private var rows: [Row] = []
    private var page = 0
    private var pageCount: Int?
    private var hasMore = false
    private var isLoadingFirst = false
    private var isLoadingPage = false
    private var hasLoaded = false
    private var loadFailed = false
    private var generation = 0
    private lazy var loadSlot = makeTaskSlot()
    private lazy var pageSlot = makeTaskSlot()
    private lazy var availabilitySlot = makeTaskSlot()
    nonisolated(unsafe) private var requestsObserver: (any NSObjectProtocol)?

    init(env: TVAppEnvironment, chart: DiscoveryChart, kind: DiscoveryKind) {
        self.env = env
        self.chart = chart
        self.kind = kind
        super.init(layout: UICollectionViewLayout())
        title = chart.title
        collectionView.collectionViewLayout = makeLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let requestsObserver { NotificationCenter.default.removeObserver(requestsObserver) }
    }

    override func playFocused(at indexPath: IndexPath) -> Bool {
        guard let row = dataSource.itemIdentifier(for: indexPath) else { return false }
        let item = row.entry.item
        guard TVDiscoveryRequestState(availability.state(for: item)).canRequestQuickly else { return false }
        TVDiscoveryActions.request(item, env: env, from: self, onChange: { [weak self] in
            self?.refreshAvailability()
        })
        return true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.accessibilityIdentifier = "discover.browse"
        configureDataSource()
        availability.onResolved = { [weak self] item in self?.availabilityDidResolve(item) }
        observeSeerrRequests()
        loadFirstPage()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !hasLoaded, !isLoadingFirst, !loadFailed {
            loadFirstPage()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isLoadingFirst = false
        isLoadingPage = false
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { _, _ in
            let section = TVShelf.grid(columns: 6)
            section.boundarySupplementaryItems = [TVScreenTitleView.headerItem()]
            return section
        }
    }

    private func configureDataSource() {
        let posters = TVPosterCell.registration()
        dataSource = DataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, row in
            let card = self?.card(for: row) ?? TVCardItem(id: row.id, title: row.entry.item.title)
            let cell = collectionView.dequeueConfiguredReusableCell(using: posters, for: indexPath, item: card)
            cell.accessibilityIdentifier = "discover.browse.\(row.entry.id)"
            return cell
        }
        adopt(dataSource)

        let header = TVScreenTitleView.headerRegistration { [weak self] _ in
            guard let self else { return nil }
            return TVScreenTitleContent(title: self.chart.title, detail: self.chart.subtitle)
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private func card(for row: Row) -> TVCardItem {
        TVDiscoverCards.card(
            for: row.entry.item,
            availability: availability.state(for: row.entry.item),
            rank: row.rank,
            delta: row.entry.delta,
            showsMovement: chart.showsRankMovement
        )
    }

    private func showSkeletonState() {
        show(state: .skeleton(.grid(title: chart.title, style: .poster, columns: 6)))
    }

    private func loadFirstPage() {
        loadSlot.cancel()
        pageSlot.cancel()
        generation += 1
        let current = generation
        isLoadingFirst = true
        isLoadingPage = false
        hasMore = false
        loadFailed = false
        if rows.isEmpty { showSkeletonState() }
        loadSlot.run { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await DiscoveryStore.shared.chart(self.chart, kind: self.kind, page: 1, limit: Self.pageSize)
                guard !Task.isCancelled, self.generation == current else { return }
                self.isLoadingFirst = false
                self.applyFirstPage(loaded)
            } catch {
                guard !Task.isCancelled, self.generation == current, !(error is CancellationError) else { return }
                self.isLoadingFirst = false
                self.loadFailed = true
                if self.rows.isEmpty { self.showFailure(error) }
            }
        }
    }

    private func applyFirstPage(_ loaded: TraktPage<DiscoveryEntry>) {
        rows = rankedRows(from: loaded, excluding: [])
        page = loaded.page
        pageCount = loaded.pageCount
        hasMore = Self.canContinue(after: loaded)
        isLoadingPage = false
        hasLoaded = true
        loadFailed = false
        guard !rows.isEmpty else {
            showEmpty()
            return
        }
        var snapshot = Snapshot()
        snapshot.appendSections([0])
        snapshot.appendItems(rows, toSection: 0)
        dataSource.apply(snapshot, animatingDifferences: false)
        showContent()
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
        guard snapshot.indexOfSection(0) != nil else { return }
        snapshot.appendItems(additions, toSection: 0)
        dataSource.apply(snapshot, animatingDifferences: false)
        resolveVisibleAvailability()
    }

    /// Numbers the titles from the page's place in the chart, so page two starts where page one ended.
    private func rankedRows(from loaded: TraktPage<DiscoveryEntry>, excluding excluded: Set<String>) -> [Row] {
        let offset = max(loaded.page - 1, 0) * Self.pageSize
        var seen = excluded
        return loaded.items.enumerated().compactMap { index, entry in
            guard seen.insert(entry.id).inserted else { return nil }
            return Row(entry: entry, rank: offset + index + 1)
        }
    }

    private static func canContinue(after loaded: TraktPage<DiscoveryEntry>) -> Bool {
        guard loaded.page < maximumPages else { return false }
        return loaded.hasMore(limit: pageSize)
    }

    private func loadNextPageIfNeeded(at indexPath: IndexPath) {
        guard !rows.isEmpty, !isLoadingPage, hasMore, page > 0 else { return }
        guard indexPath.item >= max(rows.count - 6, 0) else { return }
        let next = page + 1
        guard next <= Self.maximumPages else {
            hasMore = false
            return
        }
        if let pageCount, next > pageCount {
            hasMore = false
            return
        }
        let current = generation
        isLoadingPage = true
        pageSlot.run { [weak self] in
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
        hasMore = false
        dataSource.apply(Snapshot(), animatingDifferences: false)
        show(state: .empty(
            title: String(localized: "Nothing on This Chart", comment: "Title of a Trakt chart grid with no titles"),
            message: String(localized: "Trakt has nothing for this chart right now.", comment: "Text of a Trakt chart grid with no titles"),
            symbol: "chart.bar.xaxis",
            action: nil
        ))
    }

    private func showFailure(_ error: Error) {
        isLoadingPage = false
        dataSource.apply(Snapshot(), animatingDifferences: false)
        show(state: .error(
            title: DiscoveryCopy.loadFailed,
            message: message(for: error),
            retryTitle: String(localized: "Retry", comment: "Button that tries loading a Trakt chart again")
        ) { [weak self] in
            self?.loadFirstPage()
        })
    }

    private func message(for error: Error) -> String {
        (error as? TraktError)?.errorDescription ?? error.localizedDescription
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

    private func resolveVisibleAvailability() {
        let items = collectionView.indexPathsForVisibleItems.compactMap { indexPath -> DiscoveryItem? in
            guard let row = dataSource.itemIdentifier(for: indexPath) else { return nil }
            return row.entry.item
        }
        guard !items.isEmpty else { return }
        availability.resolve(items)
    }

    private func reloadVisibleCards() {
        let cards = collectionView.indexPathsForVisibleItems.compactMap { indexPath -> Row? in
            dataSource.itemIdentifier(for: indexPath)
        }
        reconfigure(cards)
    }

    private func availabilityDidResolve(_ item: DiscoveryItem) {
        guard let row = rows.first(where: { $0.entry.id == item.id }) else { return }
        reconfigure([row])
    }

    private func reconfigure(_ rowsToReconfigure: [Row]) {
        guard !rowsToReconfigure.isEmpty, dataSource != nil else { return }
        var snapshot = dataSource.snapshot()
        let present = rowsToReconfigure.filter { snapshot.indexOfItem($0) != nil }
        guard !present.isEmpty else { return }
        snapshot.reconfigureItems(present)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let row = dataSource.itemIdentifier(for: indexPath) else { return }
        TVDiscoveryActions.open(row.entry.item, env: env, from: self)
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let row = dataSource.itemIdentifier(for: indexPath) else { return }
        availability.resolve([row.entry.item])
        loadNextPageIfNeeded(at: indexPath)
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
        with coordinator: UIFocusAnimationCoordinator
    ) {
        super.collectionView(collectionView, didUpdateFocusIn: context, with: coordinator)
        if let indexPath = context.nextFocusedIndexPath {
            loadNextPageIfNeeded(at: indexPath)
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let row = dataSource.itemIdentifier(for: indexPath) else { return nil }
        let menu = TVDiscoveryActions.menu(for: row.entry.item, env: env, host: self, onChange: { [weak self] in
            self?.refreshAvailability()
        })
        return TVContextMenu.configuration(menu: menu)
    }
}
