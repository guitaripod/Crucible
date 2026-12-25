import CrucibleCore
import CrucibleDesign
import UIKit

/// "See All" for a Home rail: every card of the rail in a grid of posters or 16:9 cards under
/// the screen title. It stays live: Home pushes its refreshed rail into `update(items:)`.
final class TVHomeSeeAllViewController: TVScreenViewController {
    let bucket: HomeBucket
    private let actions: TVHomeActions
    private let screenTitle: String
    private var items: [PlexMetadata]
    private var mediaByID: [String: PlexMetadata] = [:]
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var posterStyle: TVCardStyle { .grid(aspect: artworkShape.aspect) }
    private lazy var artworkShape = ArtworkShapeTracker { [weak self] limit in
        guard let self else { return [] }
        let bucket = bucket
        return items.prefix(limit).map { item in
            let path = TVHomeContent.card(for: item, bucket: bucket).artworkPath
            return ArtworkAspect.Sample(path: path, guess: ArtworkAspect.of(item, path: path))
        }
    } isScrolled: { [weak self] in
        self?.collectionView.isScrolledDown ?? false
    } onChange: { [weak self] in
        self?.artworkShapeDidChange()
    }

    init(env: TVAppEnvironment, bucket: HomeBucket, title: String, items: [PlexMetadata], onChange: @escaping @MainActor () -> Void) {
        self.bucket = bucket
        self.items = items
        screenTitle = title
        actions = TVHomeActions(env: env, onChange: onChange)
        super.init(layout: UICollectionViewLayout())
        self.title = title
        collectionView.collectionViewLayout = makeLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Runs each time the grid comes back on screen, so Home can read again what changed while a title covered it.
    var onAppear: (@MainActor () -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        configureDataSource()
        update(items: items)
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        onAppear?()
    }

    override func playFocused(at indexPath: IndexPath) -> Bool {
        guard let media = media(at: indexPath) else { return false }
        actions.playPause(media, from: self)
        return true
    }

    func update(items newItems: [PlexMetadata]) {
        items = newItems
        guard isViewLoaded else { return }
        mediaByID = Dictionary(newItems.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        let ids = sortable.sorted(newItems).map(\.id)
        adoptArtworkStyle()
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(ids, toSection: 0)
        dataSource.applyReconfiguringExisting(snapshot, animated: view.window != nil)
        collectionView.refreshScreenTitle(titleContent)
        if ids.isEmpty {
            showEmptyState()
        } else if isShowingState {
            showContent()
        }
    }

    private func showEmptyState() {
        show(state: .empty(
            title: String(localized: "Nothing Here"),
            message: String(localized: "This list is empty right now."),
            symbol: "rectangle.stack",
            action: TVStateView.Action(title: String(localized: "Back")) { [weak self] in
                guard let self else { return }
                TVNavigation.pop(from: self)
            }
        ))
    }

    private var sortable: SortableList { .homeRow(bucket) }

    private var titleContent: TVScreenTitleContent {
        TVScreenTitleContent(title: screenTitle, summary: Self.countText(items.count), sort: TVSortChoice(sortable, items: items) { [weak self] in
            guard let self else { return }
            update(items: items)
        })
    }

    override func initialFocusIndexPath() -> IndexPath? {
        items.isEmpty ? nil : IndexPath(item: 0, section: 0)
    }

    private var isPoster: Bool { bucket == .recentlyAdded }

    /// Recently Added lays its cards out in the shape most of their artwork has (posters, or the frames of videos without
    /// posters); the snapshot that follows redraws the cards on screen in it.
    private func adoptArtworkStyle() {
        guard isPoster, artworkShape.update() else { return }
        collectionView.collectionViewLayout.invalidateLayout()
    }

    /// Artwork that loaded since showed the grid's real shape: re-lays it out and redraws its cards in it.
    private func artworkShapeDidChange() {
        guard isPoster, isViewLoaded else { return }
        collectionView.collectionViewLayout.invalidateLayout()
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func makeLayout() -> UICollectionViewLayout {
        let poster = isPoster
        return UICollectionViewCompositionalLayout { [weak self] _, _ in
            let section = poster
                ? TVShelf.grid(self?.posterStyle ?? .poster)
                : TVShelf.stills()
            section.boundarySupplementaryItems = [TVScreenTitleView.headerItem()]
            return section
        }
    }

    private func configureDataSource() {
        let bucket = bucket
        let poster = TVPosterCell.registration { [weak self] in self?.posterStyle ?? .poster }
        let landscape = TVLandscapeCell.registration()
        let header = TVScreenTitleView.headerRegistration { [weak self] _ in self?.titleContent }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, id in
            let data = self?.mediaByID[id].map { TVHomeContent.card(for: $0, bucket: bucket) } ?? TVCardItem(id: id, title: "")
            let cell: UICollectionViewCell
            if bucket == .recentlyAdded {
                cell = collectionView.dequeueConfiguredReusableCell(using: poster, for: indexPath, item: data)
            } else {
                cell = collectionView.dequeueConfiguredReusableCell(using: landscape, for: indexPath, item: data)
            }
            cell.accessibilityIdentifier = "home.seeAll.\(id)"
            return cell
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
        adopt(dataSource)
    }

    private static func countText(_ count: Int) -> String {
        count == 1 ? String(localized: "1 title") : String(localized: "\(count) titles")
    }

    private func media(at indexPath: IndexPath) -> PlexMetadata? {
        dataSource.itemIdentifier(for: indexPath).flatMap { mediaByID[$0] }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let media = media(at: indexPath) else { return }
        actions.openDetail(media, from: self)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let media = media(at: indexPath) else { return nil }
        return TVContextMenu.configuration(menu: actions.menu(for: media, in: bucket, from: self))
    }
}
