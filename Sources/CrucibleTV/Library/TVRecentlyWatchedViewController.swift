import CrucibleCore
import CrucibleDesign
import UIKit

/// "See All" for a library's Recently Watched shelf: the same play history as a poster grid with far
/// more titles than the shelf holds. It opens on the shelf's items and fills in once the longer
/// history arrives. Its cards keep the `aspect` of the library grid's, since play history says nothing about
/// the shape of a title's artwork.
final class TVRecentlyWatchedViewController: TVScreenViewController {
    enum Section: Hashable {
        case title, grid
    }

    enum Item: Hashable {
        case title
        case recent(String)
    }

    private let env: TVAppEnvironment
    private let section: LibrarySection
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var loaded: [PlexMetadata]
    private var itemsById: [String: PlexMetadata] = [:]
    private let aspect: Double
    private lazy var loadSlot = makeTaskSlot()
    private lazy var actions = TVLibraryItemActions(env: env, kind: section.kind, presenter: self, changed: { [weak self] in self?.loadHistory() }) { [weak self] item, watched in
        self?.markWatched(item, watched)
    }

    init(env: TVAppEnvironment, section: LibrarySection, items: [PlexMetadata], aspect: Double) {
        self.env = env
        self.section = section
        loaded = items
        self.aspect = aspect
        super.init(layout: UICollectionViewLayout())
        title = String(localized: "Recently Watched")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureDataSource()
        collectionView.collectionViewLayout = makeLayout()
        apply(loaded)
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        loadHistory()
    }

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, _ in
            guard let self, dataSource.snapshot().sectionIdentifiers.indices.contains(index) else { return TVShelf.grid() }
            return dataSource.snapshot().sectionIdentifiers[index] == .title ? TVScreenTitleView.section() : TVShelf.grid(.grid(aspect: aspect))
        }
    }

    private func configureDataSource() {
        let titleRegistration = TVScreenTitleView.registration()
        let aspect = aspect
        let posterRegistration = TVPosterCell.registration { .grid(aspect: aspect) }
        let kind = section.kind
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            switch item {
            case .title:
                let content = self?.titleContent ?? TVScreenTitleContent(title: "")
                return collectionView.dequeueConfiguredReusableCell(using: titleRegistration, for: indexPath, item: content)
            case .recent(let id):
                let card = self?.itemsById[id].map { TVCardItem(recentItem: $0, kind: kind) } ?? TVCardItem(id: id, title: "")
                return collectionView.dequeueConfiguredReusableCell(using: posterRegistration, for: indexPath, item: card)
            }
        }
        adopt(dataSource)
    }

    private func markWatched(_ item: PlexMetadata, _ watched: Bool) {
        Task { @MainActor in
            try? await WatchedService.setWatched(watched, ratingKey: item.id, api: env.api)
            loadHistory()
        }
    }

    private func loadHistory() {
        loadSlot.run { [weak self] in
            guard let self else { return }
            let loaded = await RecentlyWatched.load(
                api: env.api,
                sectionId: section.id,
                groupingByShow: section.kind.groupsHistoryByShow,
                limit: RecentlyWatched.gridLimit
            )
            guard !Task.isCancelled, !loaded.isEmpty else { return }
            apply(loaded)
        }
    }

    private var sortable: SortableList { .recentlyWatched(section: section.id) }

    private var titleContent: TVScreenTitleContent {
        TVScreenTitleContent(title: String(localized: "Recently Watched"), sort: TVSortChoice(sortable, items: loaded) { [weak self] in
            guard let self else { return }
            apply(loaded)
        })
    }

    override func initialFocusIndexPath() -> IndexPath? {
        dataSource.snapshot().numberOfSections > 1 ? IndexPath(item: 0, section: 1) : nil
    }

    private func apply(_ newItems: [PlexMetadata]) {
        loaded = newItems
        itemsById = Dictionary(newItems.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        var seen = Set<String>()
        let ids = sortable.sorted(newItems).map(\.id).filter { seen.insert($0).inserted }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.title])
        snapshot.appendItems([.title], toSection: .title)
        snapshot.appendSections([.grid])
        snapshot.appendItems(ids.map(Item.recent), toSection: .grid)
        dataSource.applyReconfiguringExisting(snapshot)
    }

    override func playFocused(at indexPath: IndexPath) -> Bool {
        guard case .recent(let id) = dataSource.itemIdentifier(for: indexPath), let item = itemsById[id] else { return false }
        return actions.play(item, isRecent: true)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard case .recent(let id) = dataSource.itemIdentifier(for: indexPath), let item = itemsById[id] else { return }
        actions.select(item, isRecent: true)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first,
              case .recent(let id) = dataSource.itemIdentifier(for: indexPath),
              let item = itemsById[id]
        else { return nil }
        return TVContextMenu.configuration(menu: actions.menu(for: item, isRecent: true))
    }
}
