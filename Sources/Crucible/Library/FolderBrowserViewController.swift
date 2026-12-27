import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

final class FolderBrowserViewController: CardCollectionViewController {
    enum SectionKind: Int, Hashable {
        case folders, media
    }

    enum Item: Hashable {
        case folder(key: String, title: String)
        case media(PlexMetadata)

        static func == (lhs: Item, rhs: Item) -> Bool {
            switch (lhs, rhs) {
            case (.folder(let a, _), .folder(let b, _)): return a == b
            case (.media(let a), .media(let b)): return a.id == b.id
            default: return false
            }
        }

        func hash(into hasher: inout Hasher) {
            switch self {
            case .folder(let key, _): hasher.combine("f"); hasher.combine(key)
            case .media(let m): hasher.combine("m"); hasher.combine(m.id)
            }
        }
    }

    private let api: APIClient
    private let source: LibraryFolderListing.Source
    private let folderTitle: String?
    private let sectionId: String
    private var sortable: SortableList { .folders(section: sectionId) }
    private var dataSource: UICollectionViewDiffableDataSource<SectionKind, Item>!
    private var coverWatch: CoverWatch?
    private var listing: LibraryFolderListing?
    private lazy var artworkShape = ArtworkShapeTracker { [weak self] limit in
        (self?.listing?.media ?? []).prefix(limit).map { item in
            let poster = LibraryPoster(folderItem: item)
            return ArtworkAspect.Sample(path: poster.posterPath, guess: poster.aspect)
        }
    } isScrolled: { [weak self] in
        self?.collectionView.isScrolledDown ?? false
    } onChange: { [weak self] in
        self?.artworkShapeDidChange()
    }
    private var artworkAspect: CGFloat { CGFloat(artworkShape.aspect) }
    private var loadTask: Task<Void, Never>?
    private var serverState: ServerStateFollower?
    private var playerCoordinator: PlayerCoordinator?

    init(api: APIClient, source: LibraryFolderListing.Source, sectionId: String, folderTitle: String? = nil) {
        self.api = api
        self.source = source
        self.folderTitle = folderTitle
        self.sectionId = sectionId
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = folderTitle ?? String(localized: "Browse", comment: "Navigation title of the folder browser when no folder name is known")
        navigationItem.largeTitleDisplayMode = .never
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.allowsKeyboardFocus()
        navigationItem.rightBarButtonItem = SortMenu.barButtonItem(sortable, items: { [weak self] in self?.listing?.media ?? [] }, onChange: { [weak self] in
            Task { await self?.show() }
        })
        configureDataSource()
        coverWatch = .redrawing { [weak self] in self?.dataSource }
        collectionView.collectionViewLayout = createLayout()
        collectionView.refreshControl = UIRefreshControl(frame: .zero, primaryAction: UIAction { [weak self] _ in self?.loadData() })
        serverState = ServerStateFollower(every: .seconds(5), matching: { $0.everything || !$0.sectionIDs.isEmpty }, isOnScreen: { [weak self] in
            self?.viewIfLoaded?.window != nil
        }, refresh: { [weak self] in
            self?.loadData()
        })
    }

    /// A folder whose library gained or lost titles while the screen was away lists them again when it comes back.
    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        if serverState?.takeStale() == true || dataSource.snapshot().numberOfItems == 0 {
            loadData()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        loadTask?.cancel()
    }

    private func createLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            guard let self else { return nil }
            let identifiers = dataSource.snapshot().sectionIdentifiers
            guard sectionIndex < identifiers.count else { return nil }
            let sectionIdentifier = identifiers[sectionIndex]

            if sectionIdentifier == .folders {
                var listConfig = UICollectionLayoutListConfiguration(appearance: .plain)
                listConfig.showsSeparators = true
                listConfig.backgroundColor = Theme.Color.canvas
                let listSection = NSCollectionLayoutSection.list(using: listConfig, layoutEnvironment: environment)
                Theme.centerReadable(listSection, environment)
                return listSection
            }

            return Theme.gridLayout(environment: environment, aspect: artworkAspect)
        }
    }

    private func configureDataSource() {
        let folderReg = UICollectionView.CellRegistration<UICollectionViewListCell, (String, String)> { cell, _, item in
            var config = UIListContentConfiguration.cell().textSized()
            config.text = item.1
            config.textProperties.font = Theme.Font.scaled(.callout, 16, .semibold)
            config.textProperties.color = Theme.Color.label
            config.image = UIImage(systemName: "folder.fill")
            config.imageProperties.tintColor = Theme.Color.accentText
            cell.contentConfiguration = config
            cell.accessories = [.disclosureIndicator()]
        }

        let mediaReg = UICollectionView.CellRegistration<UICollectionViewCell, PlexMetadata> { [unowned self] cell, _, item in
            var config = LibraryPoster(folderItem: item).configuration
            config.artworkAspect = artworkAspect
            config.showPlayButton = item.ratingKey != nil
            config.onQuickPlay = { [weak self] in
                self?.quickPlay(item)
            }
            cell.contentConfiguration = config
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, indexPath, item in
            switch item {
            case .folder(let key, let title):
                return cv.dequeueConfiguredReusableCell(using: folderReg, for: indexPath, item: (key, title))
            case .media(let m):
                return cv.dequeueConfiguredReusableCell(using: mediaReg, for: indexPath, item: m)
            }
        }
    }

    /// Lists the folder in the chosen order, its sub-folders first.
    private func show() async {
        guard let listing = listing?.sorted(by: sortable.current()) else { return }
        artworkShape.update()
        var snapshot = NSDiffableDataSourceSnapshot<SectionKind, Item>()
        if !listing.folders.isEmpty {
            snapshot.appendSections([.folders])
            snapshot.appendItems(listing.folders.map { Item.folder(key: $0.key, title: $0.title) }, toSection: .folders)
        }
        if !listing.media.isEmpty {
            snapshot.appendSections([.media])
            snapshot.appendItems(listing.media.map(Item.media), toSection: .media)
        }
        await dataSource.apply(snapshot, animatingDifferences: false)
        collectionView.collectionViewLayout.invalidateLayout()
    }

    private func loadData() {
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let listing = try await LibraryFolderListing.load(source, api: api)
                self.listing = listing
                await show()
                collectionView.refreshControl?.endRefreshing()

                if listing.isEmpty {
                    var config = UIContentUnavailableConfiguration.empty()
                    config.image = UIImage(systemName: "folder")
                    config.text = String(localized: "Empty folder")
                    contentUnavailableConfiguration = config
                } else {
                    contentUnavailableConfiguration = nil
                }
            } catch {
                guard !Task.isCancelled else { return }
                collectionView.refreshControl?.endRefreshing()
                guard dataSource.snapshot().numberOfItems == 0 else {
                    MidgarLog.error("Folder refresh failed: \(error.localizedDescription)", category: .networking)
                    return
                }
                var config = UIContentUnavailableConfiguration.empty()
                config.image = UIImage(systemName: "exclamationmark.triangle")
                config.text = String(localized: "Failed to load")
                config.secondaryText = error.localizedDescription
                contentUnavailableConfiguration = config
            }
        }
    }

    /// Artwork that loaded since showed the grid's real shape: re-lays it out and reshapes the cards already on screen.
    private func artworkShapeDidChange() {
        guard isViewLoaded else { return }
        collectionView.collectionViewLayout.invalidateLayout()
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { if case .media = $0 { true } else { false } })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func quickPlay(_ item: PlexMetadata) {
        playerCoordinator = Theme.quickPlay(api: api, item: item, from: self)
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }

        switch item {
        case .folder(let key, let title):
            let vc = FolderBrowserViewController(api: api, source: .folder(key), sectionId: sectionId, folderTitle: title)
            navigationController?.pushViewController(vc, animated: true)
        case .media(let m):
            guard let destination = LibraryDestination(browsing: m) else { return }
            navigationController?.pushViewController(destination.viewController(api: api), animated: true)
        }
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let item = dataSource.itemIdentifier(for: indexPath) else { return nil }
        switch item {
        case .folder(let key, let title):
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
                UIMenu(children: [UIAction(title: String(localized: "Open"), image: UIImage(systemName: "folder")) { [weak self] _ in
                    guard let self else { return }
                    navigationController?.pushViewController(
                        FolderBrowserViewController(api: api, source: .folder(key), sectionId: sectionId, folderTitle: title),
                        animated: true
                    )
                }])
            })
        case .media(let media):
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
                guard let self else { return nil }
                var plays = [UIMenuElement]()
                if PlaybackQueue.isPlayable(media) {
                    plays.append(UIAction(title: media.isResumable ? String(localized: "Resume") : String(localized: "Play"), image: UIImage(systemName: "play.fill")) { [weak self] _ in
                        guard let self else { return }
                        Haptics.light()
                        playerCoordinator = Theme.quickPlay(api: api, item: media, from: self)
                    })
                }
                var saves = [UIMenuElement]()
                if let watchlist = WatchlistMenu.element(for: media, api: api, host: self) {
                    saves.append(watchlist)
                }
                if media.isPlaylistable {
                    saves.append(PlaylistMenu.addMenu(for: [media], api: api, host: self))
                }
                var goes = [UIMenuElement]()
                if let destination = LibraryDestination(browsing: media) {
                    goes.append(UIAction(title: String(localized: "View Details"), image: UIImage(systemName: "info.circle")) { [weak self] _ in
                        guard let self else { return }
                        navigationController?.pushViewController(destination.viewController(api: api), animated: true)
                    })
                }
                goes.append(contentsOf: ShareActions.elements(WatchCardOrigin(item: media), api: api, host: self))
                let marks = CoverMenu.elements(for: media) + ArtworkMenu.elements(for: media, api: api, host: self) { [weak self] in self?.loadData() }
                return MenuSections.menu([plays, saves, marks, goes]).addingNewWindow(for: media)
            })
        }
    }
}
