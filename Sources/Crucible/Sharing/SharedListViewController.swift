import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// The titles someone sent together, as posters that say which of them the viewer's own server has.
final class SharedListViewController: CardCollectionViewController {
    private struct Row: Hashable, ListSortable {
        let item: DiscoveryItem
        let rank: Int?

        func sortValue(_ field: ListSortField) -> ListSortValue? { item.sortValue(field) }
    }

    private enum Item: Hashable {
        case title(Row)
        case skeleton(Int)
    }

    private let api: APIClient
    private let address: String
    private var list: SharedList?
    private var rows: [Row] = []
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!
    private var coverWatch: CoverWatch?
    private var sideSafeArea = SideSafeAreaWatch()
    private lazy var availability = DiscoveryCardAvailabilityLoader(api: api)
    private var loadTask: Task<Void, Never>?

    init(api: APIClient, address: String) {
        self.api = api
        self.address = address
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        loadTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = SharingCopy.sharedWithYou
        navigationItem.largeTitleDisplayMode = .always
        view.backgroundColor = Theme.Color.canvas
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.accessibilityIdentifier = "shared.list"
        collectionView.allowsKeyboardFocus()
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout { [weak self] _, environment in
            self?.section(environment)
        }
        let share = UIBarButtonItem(systemItem: .action, primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            ShareActions.present([SharedLink.list(address).url], from: self)
        })
        navigationItem.rightBarButtonItems = [share, SortMenu.barButtonItem(.sharedList, items: { [weak self] in self?.rows ?? [] }, onChange: { [weak self] in
            self?.showRows()
        })]
        configureDataSource()
        coverWatch = .redrawing { [weak self] in self?.dataSource }
        availability.onResolved = { [weak self] item in self?.redraw(item) }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (controller: SharedListViewController, _: UITraitCollection) in
            controller.collectionView.collectionViewLayout.invalidateLayout()
        }
        load()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        if sideSafeArea.moved(in: view) { collectionView.collectionViewLayout.invalidateLayout() }
    }

    /// The page is called "Shared with you" until the list's own name is known, and that line then stands under the name.
    private func section(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let section = Theme.gridLayout(environment: environment, fitsCards: true)
        guard list != nil else { return section }
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(28))
        section.boundarySupplementaryItems = [
            NSCollectionLayoutBoundarySupplementaryItem(layoutSize: size, elementKind: UICollectionView.elementKindSectionHeader, alignment: .top),
        ]
        return section
    }

    private func configureDataSource() {
        let titleReg = UICollectionView.CellRegistration<DiscoveryPosterCell, Row> { [weak self] cell, _, row in
            guard let self else { return }
            cell.configure(DiscoveryCardConfiguration(
                item: row.item,
                availability: availability.state(for: row.item),
                rank: row.rank,
                onQuickRequest: SeerrAccount.shared.isConnected ? { [weak self] in
                    guard let self else { return }
                    DiscoveryActions.request(row.item, api: api, from: self) { [weak self] in self?.askAgain(row.item) }
                } : nil
            ))
        }
        let skeletonReg = UICollectionView.CellRegistration<DiscoverySkeletonCell, Int> { _, _, _ in }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .title(let row): return collectionView.dequeueConfiguredReusableCell(using: titleReg, for: indexPath, item: row)
            case .skeleton(let index): return collectionView.dequeueConfiguredReusableCell(using: skeletonReg, for: indexPath, item: index)
            }
        }
        let headerReg = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { cell, _, _ in
            var content = UIListContentConfiguration.plainHeader()
            content.text = SharingCopy.sharedWithYou
            content.textProperties.font = Theme.Font.subheadline
            content.textProperties.color = Theme.Color.labelSecondary
            content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: Theme.Space.s, trailing: 0)
            content.axesPreservingSuperviewLayoutMargins = []
            cell.contentConfiguration = content
            cell.backgroundConfiguration = .clear()
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerReg, for: indexPath)
        }
    }

    private func load() {
        contentUnavailableConfiguration = nil
        show((0..<9).map(Item.skeleton))
        loadTask?.cancel()
        loadTask = Task { [weak self, address] in
            let list = await SharedTitles.shared.list(at: address)
            guard !Task.isCancelled, let self else { return }
            guard let list else { return showFailure() }
            self.list = list
            title = list.name
            rows = list.entries.enumerated().map { index, entry in Row(item: entry.discovery, rank: list.kind == .top ? index + 1 : nil) }
            showRows()
            availability.resolve(list.entries.map(\.discovery))
        }
    }

    private func showRows() {
        guard !rows.isEmpty else { return }
        show(SortableList.sharedList.sorted(rows).map(Item.title))
    }

    private func show(_ items: [Item]) {
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([list == nil ? 0 : 1])
        snapshot.appendItems(items)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func showFailure() {
        var empty = NSDiffableDataSourceSnapshot<Int, Item>()
        empty.appendSections([])
        dataSource.apply(empty, animatingDifferences: false)
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "link")
        config.text = SharingCopy.cannotOpen
        config.secondaryText = SharingCopy.listGone
        var button = UIButton.Configuration.filled()
        button.title = String(localized: "Try Again")
        button.cornerStyle = .capsule
        button.baseBackgroundColor = Theme.Color.accent
        button.baseForegroundColor = Theme.Color.onAccent
        config.button = button
        config.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.load() }
        contentUnavailableConfiguration = config
    }

    private func redraw(_ item: DiscoveryItem) {
        let changed = dataSource.snapshot().itemIdentifiers.filter {
            if case .title(let row) = $0 { return row.item.id == item.id }
            return false
        }
        guard !changed.isEmpty else { return }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(changed)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func askAgain(_ item: DiscoveryItem) {
        DiscoveryAvailabilityBook.shared.invalidate(item)
        availability.forget()
        availability.resolve([item])
    }

    private func item(at indexPath: IndexPath) -> DiscoveryItem? {
        guard case .title(let row) = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return row.item
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = item(at: indexPath), let link = SharedTitles.link(for: item) else { return }
        SharedLinkOpener.open(link, api: api, from: self)
    }

    override func collectionView(
        _ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let item = item(at: indexPath) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            guard let self else { return nil }
            var actions: [UIMenuElement] = []
            if SeerrAccount.shared.isConnected, !availability.state(for: item).isOnServer {
                actions.append(UIAction(title: SeerrCopy.request, image: UIImage(systemName: "plus.circle")) { [weak self] _ in
                    guard let self else { return }
                    DiscoveryActions.request(item, api: api, from: self) { [weak self] in self?.askAgain(item) }
                })
            }
            actions.append(UIAction(title: SharingCopy.share, image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
                guard let self else { return }
                ShareActions.share(item, from: self)
            })
            return UIMenu(children: actions)
        })
    }
}
