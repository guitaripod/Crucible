import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// A poster grid of whatever `load` brings: a library's collections, a collection's titles, the viewer's playlists, a playlist's entries.
/// The screen owns loading, the empty and failed states and the focus rules; its owner says what a card shows, what Select does and what
/// a long press offers.
final class TVMediaGridViewController: TVScreenViewController {
    struct Empty {
        var symbol = "rectangle.stack"
        var title = String(localized: "Nothing Here")
        var message = String(localized: "This list is empty right now.")
    }

    var onSelect: ((PlexMetadata) -> Void)?
    var contextMenu: ((PlexMetadata) -> UIMenu?)?
    var summary: (([PlexMetadata]) -> String?) = { items in
        items.count == 1 ? String(localized: "1 title") : String(localized: "\(items.count) titles")
    }
    var onLoaded: (([PlexMetadata]) -> Void)?
    var onPlayPause: ((PlexMetadata) -> Bool)?
    var refreshInterval: Duration?
    /// The order the viewer keeps this list in, chosen with a Sort chip beside the title; nil for a list with only its own.
    var sortable: SortableList?
    /// Puts the titles in the chosen order in place of `sortable`, for a grid whose cards stand for more than their title.
    var sorting: (([PlexMetadata]) -> [PlexMetadata])?
    /// Reloads as soon as the server announces an event that matters to this list, besides the regular refresh.
    var liveRefresh: (api: APIClient, matches: @Sendable (ServerEvent) -> Bool)?

    private let screenTitle: String
    private let empty: Empty
    private let showsStills: Bool
    private var cardStyle: TVCardStyle { showsStills ? .landscape : .grid(aspect: artworkShape.aspect) }
    private lazy var artworkShape = ArtworkShapeTracker { [weak self] limit in
        guard let self else { return [] }
        return items.prefix(limit).map { item in
            let path = self.card(item).artworkPath
            return ArtworkAspect.Sample(path: path, guess: ArtworkAspect.of(item, path: path))
        }
    } isScrolled: { [weak self] in
        self?.collectionView.isScrolledDown ?? false
    } onChange: { [weak self] in
        self?.artworkShapeDidChange()
    }
    private let card: (PlexMetadata) -> TVCardItem
    private let load: () async throws -> [PlexMetadata]
    private var loaded: [PlexMetadata] = []
    private var items: [PlexMetadata] = []
    private var mediaByID: [String: PlexMetadata] = [:]
    private var hasLoaded = false
    private var serverState: ServerStateFollower?
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private lazy var loadSlot = makeTaskSlot()
    private lazy var refreshSlot = makeTaskSlot()
    private lazy var liveSlot = makeTaskSlot()

    /// `showsStills` lays out 16:9 pictures; by default the cards take whatever shape most of their artwork has (posters, square
    /// playlist covers, a collection of personal videos at their own shape).
    init(title: String, empty: Empty = Empty(), showsStills: Bool = false, card: @escaping (PlexMetadata) -> TVCardItem, load: @escaping () async throws -> [PlexMetadata]) {
        screenTitle = title
        self.empty = empty
        self.showsStills = showsStills
        self.card = card
        self.load = load
        super.init(layout: UICollectionViewLayout())
        self.title = title
        collectionView.collectionViewLayout = makeLayout()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureDataSource()
        show(state: .skeleton(skeletonLayout))
        serverState = ServerStateFollower(every: .seconds(5), isOnScreen: { [weak self] in
            self?.viewIfLoaded?.window != nil
        }, refresh: { [weak self] in
            self?.reload()
        })
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
        startRefreshing()
        listenForLiveEvents()
    }

    private func listenForLiveEvents() {
        guard let liveRefresh else { return }
        liveSlot.run { [weak self] in
            await ServerEventHub.shared.listen(api: liveRefresh.api, every: .seconds(1), matching: liveRefresh.matches) {
                self?.reload()
            }.hold()
        }
    }

    private func startRefreshing() {
        guard let interval = refreshInterval else { return }
        refreshSlot.run { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                self?.reload()
            }
        }
    }

    func reload() {
        loadSlot.run { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await load()
                guard !Task.isCancelled else { return }
                hasLoaded = true
                display(loaded)
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.error("Grid load failed for \(screenTitle): \(error.localizedDescription)", category: .networking)
                if !hasLoaded {
                    show(state: .error(title: String(localized: "Couldn\u{2019}t Load"), message: error.localizedDescription, retryTitle: String(localized: "Retry")) { [weak self] in
                        guard let self else { return }
                        show(state: .skeleton(skeletonLayout))
                        reload()
                    })
                }
            }
        }
    }

    /// Redraws the cards of `ids` after something they show changed outside the grid.
    func reconfigure(_ ids: [String]) {
        var snapshot = dataSource.snapshot()
        let present = ids.filter { snapshot.indexOfItem($0) != nil }
        guard !present.isEmpty else { return }
        snapshot.reconfigureItems(present)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// The titles in the order they are shown, which is the order a playlist plays in.
    var shownItems: [PlexMetadata] { items }

    private func sortChanged() {
        display(loaded)
        collectionView.setContentOffset(.zero, animated: false)
    }

    private func display(_ loaded: [PlexMetadata]) {
        self.loaded = loaded
        items = sorting?(loaded) ?? sortable?.sorted(loaded) ?? loaded
        onLoaded?(items)
        mediaByID = Dictionary(items.map { ($0.entryID, $0) }, uniquingKeysWith: { _, latest in latest })
        var seen = Set<String>()
        let ids = items.map(\.entryID).filter { seen.insert($0).inserted }
        adoptArtworkStyle()
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(ids, toSection: 0)
        dataSource.applyReconfiguringExisting(snapshot, animated: view.window != nil)
        collectionView.refreshScreenTitle(titleContent)
        if ids.isEmpty {
            show(state: .empty(
                title: empty.title,
                message: empty.message,
                symbol: empty.symbol,
                action: TVStateView.Action(title: String(localized: "Back")) { [weak self] in
                    guard let self else { return }
                    TVNavigation.pop(from: self)
                }
            ))
        } else {
            showContent()
        }
    }

    /// The loading state in the grid's own shape: its title over cards laid out as the grid will lay them.
    private var skeletonLayout: TVSkeletonLayout {
        .grid(title: screenTitle, style: cardStyle, columns: cardStyle.gridColumns)
    }

    /// Lays a grid that follows its artwork out in the shape most of the cards' artwork has; the snapshot that follows redraws
    /// the cards on screen in it.
    private func adoptArtworkStyle() {
        guard !showsStills, artworkShape.update() else { return }
        collectionView.collectionViewLayout.invalidateLayout()
    }

    /// Artwork that loaded since showed the grid's real shape (square playlist covers, a collection of videos without posters):
    /// re-lays it out and redraws its cards in it.
    private func artworkShapeDidChange() {
        guard !showsStills else { return }
        collectionView.collectionViewLayout.invalidateLayout()
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] _, _ in
            let section = TVShelf.grid(self?.cardStyle ?? .poster)
            section.boundarySupplementaryItems = [TVScreenTitleView.headerItem()]
            return section
        }
    }

    private var titleContent: TVScreenTitleContent {
        TVScreenTitleContent(
            title: screenTitle,
            summary: items.isEmpty ? nil : summary(items),
            sort: sortable.flatMap { TVSortChoice($0, items: loaded) { [weak self] in self?.sortChanged() } }
        )
    }

    override func initialFocusIndexPath() -> IndexPath? {
        items.isEmpty ? nil : IndexPath(item: 0, section: 0)
    }

    private func configureDataSource() {
        let poster = TVPosterCell.registration { [weak self] in self?.cardStyle ?? .poster }
        let landscape = TVLandscapeCell.registration()
        let header = TVScreenTitleView.headerRegistration { [weak self] _ in self?.titleContent }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, id in
            let data = (self?.mediaByID[id].map { self?.card($0) } ?? nil) ?? TVCardItem(id: id, title: "")
            let cell: UICollectionViewCell = self?.showsStills == true
                ? collectionView.dequeueConfiguredReusableCell(using: landscape, for: indexPath, item: data)
                : collectionView.dequeueConfiguredReusableCell(using: poster, for: indexPath, item: data)
            cell.accessibilityIdentifier = "grid.\(id)"
            return cell
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
        adopt(dataSource)
    }

    override func playFocused(at indexPath: IndexPath) -> Bool {
        guard let media = media(at: indexPath) else { return false }
        return onPlayPause?(media) ?? false
    }

    private func media(at indexPath: IndexPath) -> PlexMetadata? {
        dataSource.itemIdentifier(for: indexPath).flatMap { mediaByID[$0] }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let media = media(at: indexPath) else { return }
        onSelect?(media)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let media = media(at: indexPath) else { return nil }
        return TVContextMenu.configuration(menu: contextMenu?(media))
    }
}
