import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

@MainActor
protocol LibraryGridHosting: AnyObject {
    func libraryGridDidUpdateOptions(_ grid: LibraryGridViewController)
}

/// One library section as a poster grid: filter chips, a Continue banner, paged posters and an
/// A–Z scrubber. Hosted by `LibraryViewController`, or pushed on its own (from Settings), in which
/// case it installs its own navigation-bar controls.
class LibraryGridViewController: UIViewController {
    enum Section: Hashable {
        case header, recentlyWatched, grid
    }

    enum Item: Hashable {
        case header
        case recent(String)
        case media(String)
    }

    let collectionView: UICollectionView
    let kind: LibraryGridKind
    let sectionId: String
    private let api: APIClient
    private let model: LibraryGridModel
    private let scrubber = AlphabetScrubberView()
    private var showsIndex = false
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var coverWatch: CoverWatch?

    private var downloadObserver: UUID?
    private var serverState: ServerStateFollower?
    private var playerCoordinator: PlayerCoordinator?
    private lazy var mediaDrag = MediaDragSource { [weak self] indexPath in self?.media(at: indexPath) }
    private lazy var selection = LibrarySelection(api: api, host: self)
    /// What Library Research made of each file, by rating key, once the paired Crucible Server said; empty for a library it
    /// does not research.
    private var research: [String: ResearchState] = [:]
    private var researchTask: Task<Void, Never>?

    private lazy var optionsItem: UIBarButtonItem = {
        let item = UIBarButtonItem(image: LibraryGridOptions.optionsImage(filtering: false), menu: nil)
        item.accessibilityLabel = String(localized: "Sort and Filter")
        return item
    }()

    private lazy var gridSizeItem = LibraryGridSizeMenu.barButtonItem { [weak self] in
        self?.gridWidth ?? 0
    } aspect: { [weak self] in
        self?.artworkAspect ?? Theme.Size.posterAspect
    } onChange: { [weak self] in
        self?.reloadGridLayout()
    }
    private lazy var foldersItem = LibraryFoldersButton.barButtonItem { [weak self] in
        self?.openFolderBrowser()
    }
    private var appliedColumns = Preferences.libraryColumns

    private lazy var artworkShape = ArtworkShapeTracker { [weak self] in
        self?.artworkSamples() ?? []
    } onChange: { [weak self] in
        self?.artworkShapeDidChange()
    }

    /// The shape of the cards: the shape most of the grid's artwork really has, so a library whose titles have no posters lays
    /// out their frames at the videos' own shape instead of cropping them to posters. The Recently Watched rail shares it, since
    /// it shows the same titles' artwork.
    var artworkAspect: CGFloat { CGFloat(artworkShape.aspect) }

    /// The width the poster grid lays out in, inside the safe area.
    var gridWidth: CGFloat {
        guard isViewLoaded else { return 0 }
        return collectionView.bounds.inset(by: collectionView.safeAreaInsets).width
    }

    init(api: APIClient, sectionId: String, kind: LibraryGridKind) {
        self.api = api
        self.sectionId = sectionId
        self.kind = kind
        self.model = LibraryGridModel(api: api, sectionId: sectionId, kind: kind, store: DefaultsLibraryOptionsStore())
        self.collectionView = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewLayout())
        super.init(nibName: nil, bundle: nil)
        model.onUpdate = { [weak self] update in
            self?.modelDidUpdate(update)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let downloadObserver {
            Task { @MainActor in DownloadManager.shared.removeObserver(downloadObserver) }
        }
    }

    var isFiltering: Bool { model.options.isFiltering }

    private var host: LibraryGridHosting? { parent as? LibraryGridHosting }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.Color.canvas
        navigationItem.largeTitleDisplayMode = .always
        setupCollectionView()
        setupScrubber()
        configureDataSource()
        coverWatch = .redrawing { [weak self] in self?.dataSource }
        collectionView.collectionViewLayout = makeLayout()
        applySnapshot()
        model.loadGenres()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (controller: LibraryGridViewController, _: UITraitCollection) in
            controller.reloadGridLayout()
        }
        serverState = ServerStateFollower(every: .seconds(5), matching: { [sectionId] in $0.touchesLibrary(sectionId) }, isOnScreen: { [weak self] in
            self?.viewIfLoaded?.window != nil
        }, refresh: { [weak self] in
            guard let self else { return }
            model.serverChanged(anchor: firstVisibleGridIndex)
        })
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        MidgarLog.info("\(kind.logName) appeared section=\(sectionId)", category: .ui)
        if appliedColumns != Preferences.libraryColumns { reloadGridLayout() }
        installControls()
        observeDownloads()
        model.appear(visibleGridIndex: firstVisibleGridIndex)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        recordBrowseIfShowingItems()
        loadResearch()
        if ServerOwnership.isOwner() {
            CleanupReports.shared.warm(sectionId: sectionId, matchesTitles: matchesTitles, api: api, research: CompanionClient.paired())
        }
    }

    /// Asks the paired Crucible Server what research made of this library, for the owner only, once per visit unless
    /// `again`; a server that does not research it leaves research's tools out.
    private func loadResearch(again: Bool = false) {
        guard ServerOwnership.isOwner(), researchTask == nil, again || research.isEmpty, let client = CompanionClient.paired() else { return }
        let section = sectionId
        researchTask = Task { [weak self] in
            let states = (try? await client.researchStates(library: section)) ?? []
            guard let self else { return }
            research = Dictionary(states.map { ($0.ratingKey, $0) }) { first, _ in first }
            researchTask = nil
        }
    }

    var isSelecting: Bool { selection.isActive }

    /// Whether an agent matches the library's titles, which its host sets; Clean Up then lists those it could not.
    var matchesTitles = true

    /// Starts picking titles, from a menu.
    func beginSelection() {
        selection.begin()
    }

    /// Opens the owner's Clean Up of this library.
    func openCleanUp() {
        navigationController?.pushViewController(CleanupViewController(api: api, sectionId: sectionId, title: title ?? "", kind: kind,
                                                                       matchesTitles: matchesTitles) { [weak self] in
            self?.libraryChanged()
        }, animated: true)
    }

    /// Something changed the library on the server: the loaded pages and research are read again.
    private func libraryChanged() {
        model.reloadLoadedPages(anchor: firstVisibleGridIndex)
        loadResearch(again: true)
    }

    /// The tour's "Browse a library" step: a grid with titles in it is on screen.
    private func recordBrowseIfShowingItems() {
        guard view.window != nil, case .content = model.contentState else { return }
        DemoTour.shared.record(.browse)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        selection.end()
        model.disappear()
        if let downloadObserver {
            DownloadManager.shared.removeObserver(downloadObserver)
            self.downloadObserver = nil
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateScrubberVisibility()
    }

    /// The grid position the user is at, so a deeply scrolled grid refreshes around it.
    private var firstVisibleGridIndex: Int {
        guard let section = dataSource.snapshot().indexOfSection(.grid) else { return 0 }
        return collectionView.indexPathsForVisibleItems.filter { $0.section == section }.map(\.item).min() ?? 0
    }

    private func setupCollectionView() {
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.allowsKeyboardFocus()
        collectionView.dragDelegate = mediaDrag
        collectionView.alwaysBounceVertical = true
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in
            self?.model.refreshAll()
        }, for: .valueChanged)
        collectionView.refreshControl = refresh
    }

    private func setupScrubber() {
        scrubber.translatesAutoresizingMaskIntoConstraints = false
        scrubber.isHidden = true
        scrubber.alpha = 0
        scrubber.onLetter = { [weak self] letter in
            self?.jump(to: letter)
        }
        view.addSubview(scrubber)
        let safe = view.safeAreaLayoutGuide
        let centered = scrubber.centerYAnchor.constraint(equalTo: safe.centerYAnchor)
        centered.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scrubber.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: 2),
            scrubber.topAnchor.constraint(greaterThanOrEqualTo: safe.topAnchor, constant: Theme.Space.xs),
            scrubber.bottomAnchor.constraint(lessThanOrEqualTo: safe.bottomAnchor, constant: -Theme.Space.xs),
            centered,
        ])
    }


    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            guard let self else { return nil }
            let sections = dataSource.snapshot().sectionIdentifiers
            guard sections.indices.contains(sectionIndex) else { return nil }
            switch sections[sectionIndex] {
            case .header:
                return Self.headerSection(environment)
            case .recentlyWatched:
                return recentSection(environment: environment, aspect: artworkAspect)
            case .grid:
                return clearingIndex(Theme.gridLayout(environment: environment, aspect: artworkAspect, captions: !Preferences.libraryGridIsDense), environment)
            }
        }
    }


    /// A bar that moves to the other edge on the fold changes the room beside it, so the grid is laid out again.
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        collectionView.collectionViewLayout.invalidateLayout()
    }

    /// Ends the grid's posters short of the A–Z index wherever the library offers it, so it never sits on the last column.
    private func clearingIndex(_ section: NSCollectionLayoutSection, _ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        guard showsIndex else { return section }
        let reach = AlphabetScrubberView.width + Theme.Space.xs
        section.contentInsets.trailing = max(section.contentInsets.trailing, reach)
        return section
    }

    /// The chips and banner inset themselves by 16 points; on a large screen the section adds the rest of the gutter.
    private static func headerSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(120))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        let extra = Theme.Room(environment).gutter - Theme.Space.m
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: extra, bottom: 0, trailing: extra)
        return section
    }

    private func recentSection(environment: NSCollectionLayoutEnvironment, aspect: CGFloat) -> NSCollectionLayoutSection {
        let room = Theme.Room(environment)
        let preferred = (room.posterRailWidth * Theme.artworkWidthFactor(aspect)).rounded()
        let available = environment.container.effectiveContentSize.width - room.gutter * 2
        let width = Theme.railWidth(preferred: preferred, minimum: 96, available: available, gap: Theme.Space.s)
        return Theme.railSection(
            width: width,
            estimatedHeight: width * aspect + Theme.Size.captionBlockHeight,
            columns: environment.traitCollection.preferredContentSizeCategory >= .accessibilityExtraLarge ? 2 : nil,
            gutter: room.gutter
        )
    }

    /// Re-flows the grid after the column preference changes; the layout reads the preference on
    /// every pass, so a fresh layout is all it takes.
    func refresh() {
        model.refreshAll()
    }

    func reloadGridLayout() {
        guard isViewLoaded else { return }
        let captionsChanged = (appliedColumns == 4) != Preferences.libraryGridIsDense
        appliedColumns = Preferences.libraryColumns
        if captionsChanged { reconfigureGridPosters() }
        let animated = view.window != nil && !UIAccessibility.isReduceMotionEnabled
        collectionView.setCollectionViewLayout(makeLayout(), animated: animated)
        updateScrubberVisibility()
    }

    /// Redraws the grid's cards after the dense grid is turned on or off, which shows or hides their captions.
    private func reconfigureGridPosters() {
        var snapshot = dataSource.snapshot()
        guard snapshot.sectionIdentifiers.contains(.grid) else { return }
        snapshot.reconfigureItems(snapshot.itemIdentifiers(inSection: .grid))
        dataSource.apply(snapshot, animatingDifferences: false)
    }


    private func configureDataSource() {
        let posterRegistration = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let self, let item = model.item(withId: id) else {
                cell.contentConfiguration = PosterContentConfiguration()
                return
            }
            cell.contentConfiguration = posterConfiguration(for: item)
        }

        let recentRegistration = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let self, let item = model.recentItem(withId: id) else {
                cell.contentConfiguration = PosterContentConfiguration()
                return
            }
            var config = RecentlyWatchedActions.posterConfiguration(for: item, kind: kind)
            config.artworkAspect = artworkAspect
            config.isPickable = false
            cell.contentConfiguration = config
        }

        let headerRegistration = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = headerConfiguration()
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .header:
                return collectionView.dequeueConfiguredReusableCell(using: headerRegistration, for: indexPath, item: item)
            case .recent(let id):
                return collectionView.dequeueConfiguredReusableCell(using: recentRegistration, for: indexPath, item: id)
            case .media(let id):
                return collectionView.dequeueConfiguredReusableCell(using: posterRegistration, for: indexPath, item: id)
            }
        }

        let railHeaderRegistration = UICollectionView.SupplementaryRegistration<UICollectionViewCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, _ in
            var config = SectionHeaderConfiguration()
            config.title = String(localized: "Recently Watched")
            config.actionTitle = String(localized: "See All")
            config.onAction = { [weak self] in self?.showAllRecent() }
            cell.contentConfiguration = config
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: railHeaderRegistration, for: indexPath)
        }
    }

    private func posterConfiguration(for item: PlexMetadata) -> PosterContentConfiguration {
        var config = LibraryPoster(grid: item, kind: kind).configuration
        config.artworkAspect = artworkAspect
        config.showsCaption = !Preferences.libraryGridIsDense
        if kind == .movie {
            config.isDownloaded = DownloadManager.shared.item(for: item.id)?.state == .completed
        }
        return config
    }

    private func headerConfiguration() -> LibraryHeaderConfiguration {
        var config = LibraryHeaderConfiguration()
        config.chips = chips()
        config.onChipSelect = { [weak self] id in
            self?.selectChip(id)
        }
        if let item = model.continueItem {
            config.banner = ContinueBannerModel(item: item)
            config.onBannerPlay = { [weak self] in
                self?.quickPlay(item)
            }
            config.onBannerDetails = { [weak self] in
                self?.openDetail(item)
            }
        }
        return config
    }

    private func applySnapshot() {
        adoptArtworkAspect()
        let previous = Set(dataSource.snapshot().itemIdentifiers)
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.header])
        snapshot.appendItems([.header], toSection: .header)
        let recents = model.visibleRecents
        if !recents.isEmpty {
            snapshot.appendSections([.recentlyWatched])
            snapshot.appendItems(recents.map { Item.recent($0.id) }, toSection: .recentlyWatched)
        }
        snapshot.appendSections([.grid])
        snapshot.appendItems(model.gridIds.map(Item.media), toSection: .grid)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { $0 != .header && previous.contains($0) })
        dataSource.apply(snapshot, animatingDifferences: false)
        updateScrubberVisibility()
        updateCurrentLetter()
    }

    /// Re-lays the grid and the rail out once the items loaded so far change the shape most of their artwork has; the snapshot
    /// that follows reconfigures the cards already on screen to it.
    private func adoptArtworkAspect() {
        guard artworkShape.update() else { return }
        MidgarLog.info("\(kind.logName) artwork aspect section=\(sectionId) aspect=\(artworkAspect)", category: .ui)
        collectionView.collectionViewLayout.invalidateLayout()
    }

    private func artworkSamples() -> [ArtworkAspect.Sample] {
        let kind = kind
        return model.gridIds.compactMap(model.item(withId:)).map { item in
            let poster = LibraryPoster(grid: item, kind: kind)
            return ArtworkAspect.Sample(path: poster.posterPath, guess: poster.aspect)
        }
    }

    /// Artwork that loaded since showed the grid's real shape: re-lays it out and reshapes the cards already on screen.
    private func artworkShapeDidChange() {
        guard isViewLoaded else { return }
        MidgarLog.info("\(kind.logName) artwork aspect measured section=\(sectionId) aspect=\(artworkAspect)", category: .ui)
        collectionView.collectionViewLayout.invalidateLayout()
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { $0 != .header })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func reconfigureHeader() {
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(.header) != nil else { return }
        snapshot.reconfigureItems([.header])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func reconfigureVisiblePosters() {
        let visible = collectionView.indexPathsForVisibleItems.compactMap { dataSource.itemIdentifier(for: $0) }
            .filter { if case .media = $0 { return true } else { return false } }
        guard !visible.isEmpty else { return }
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(visible)
        dataSource.apply(snapshot, animatingDifferences: false)
    }


    private func modelDidUpdate(_ update: LibraryGridModel.Update) {
        switch update {
        case .optionsChanged:
            optionsDidChange()
            scrollToTop()
        case .contentState:
            applyContentState()
        case .pageLoaded:
            endRefreshing()
            applyContentState()
            applySnapshot()
        case .pageFailed:
            endRefreshing()
            applyContentState()
        case .continueItem:
            reconfigureHeader()
            applySnapshot()
        case .recents:
            applySnapshot()
        case .genres, .facets:
            optionsDidChange()
        case .alphabet:
            updateScrubberVisibility()
            updateCurrentLetter()
        }
    }

    private func endRefreshing() {
        guard let refresh = collectionView.refreshControl, refresh.isRefreshing else { return }
        refresh.endRefreshing()
        Haptics.soft()
    }

    private func applyContentState() {
        switch model.contentState {
        case .content:
            contentUnavailableConfiguration = nil
            recordBrowseIfShowingItems()
        case .loading:
            contentUnavailableConfiguration = UIContentUnavailableConfiguration.loading()
        case .failed(let message):
            var config = UIContentUnavailableConfiguration.empty()
            config.image = UIImage(systemName: "exclamationmark.triangle")
            config.text = String(localized: "Couldn’t Load Library")
            config.secondaryText = message
            config.button = ThemeButton.primaryConfiguration(title: String(localized: "Retry"))
            config.buttonProperties.primaryAction = UIAction { [weak self] _ in
                self?.contentUnavailableConfiguration = nil
                self?.model.refreshAll()
            }
            contentUnavailableConfiguration = config
        case .noMatches:
            var config = UIContentUnavailableConfiguration.empty()
            config.image = UIImage(systemName: "line.3.horizontal.decrease.circle")
            config.text = String(localized: "No Matches")
            config.secondaryText = String(localized: "Nothing in this library matches the current filters.")
            config.button = ThemeButton.primaryConfiguration(title: String(localized: "Clear Filters"))
            config.buttonProperties.primaryAction = UIAction { [weak self] _ in
                self?.clearFilters()
            }
            contentUnavailableConfiguration = config
        case .empty:
            var config = UIContentUnavailableConfiguration.empty()
            config.image = UIImage(systemName: kind.placeholderIcon)
            config.text = kind.emptyTitle
            config.secondaryText = String(localized: "Add media to this library on your Plex server to see it here.")
            contentUnavailableConfiguration = config
        }
    }

    private func clearFilters() {
        Haptics.selection()
        model.clearFilters()
    }

    private func optionsDidChange() {
        reconfigureHeader()
        if let host {
            host.libraryGridDidUpdateOptions(self)
        } else {
            refreshOwnControls()
        }
        updateScrubberVisibility()
    }

    private func selectChip(_ id: String) {
        if id == Self.collectionsChip {
            openCollections()
            return
        }
        guard let filter = LibraryWatchFilter(rawValue: id) else { return }
        model.selectChip(filter)
    }

    private func chips() -> [FilterChipsView.Chip] {
        let options = model.options
        var chips = LibraryWatchFilter.allCases.map { filter in
            FilterChipsView.Chip(id: filter.rawValue, title: filter.title, isSelected: options.isChipSelected(filter))
        }
        if !model.genres.isEmpty {
            chips.append(FilterChipsView.Chip(id: "genre", title: options.genreTitle(in: model.genres), isSelected: options.genre != nil, menu: genreMenu(title: String(localized: "Genre"))))
        }
        for facet in model.availableFacets {
            let choices = model.facetChoices[facet] ?? []
            chips.append(FilterChipsView.Chip(
                id: "facet.\(facet.rawValue)",
                title: options.facetTitle(facet, in: choices),
                isSelected: options.facets[facet] != nil,
                menu: facetMenu(facet, title: facet.title)
            ))
        }
        chips.append(FilterChipsView.Chip(id: Self.collectionsChip, title: String(localized: "Collections")))
        chips.append(FilterChipsView.Chip(id: "sort", title: String(localized: "Sort: \(options.sortTitle(for: kind, sources: model.ratingSources))"), menu: sortMenu(title: String(localized: "Sort By"), inline: false)))
        return chips
    }

    func optionsMenu() -> UIMenu {
        var children: [UIMenuElement] = [
            sortMenu(title: String(localized: "Sort By"), inline: true),
            UIMenu(title: String(localized: "Show"), options: .displayInline, children: LibraryWatchFilter.allCases.map { filter in
                UIAction(title: filter.title, image: UIImage(systemName: filter.symbol), state: model.options.watch == filter ? .on : .off) { [weak self] _ in
                    Haptics.selection()
                    self?.model.setWatch(filter)
                }
            }),
        ]
        if !model.genres.isEmpty {
            children.append(genreMenu(title: model.options.genreTitle(in: model.genres), image: UIImage(systemName: "tag")))
        }
        for facet in model.availableFacets {
            children.append(facetMenu(facet, title: model.options.facetTitle(facet, in: model.facetChoices[facet] ?? []), image: UIImage(systemName: facet.symbol)))
        }
        if host == nil {
            children.append(UIMenu(options: .displayInline, children: [
                UIAction(title: String(localized: "Collections"), image: UIImage(systemName: "rectangle.stack")) { [weak self] _ in
                    self?.openCollections()
                },
                UIAction(title: String(localized: "Browse Folders"), image: UIImage(systemName: "folder")) { [weak self] _ in
                    self?.openFolderBrowser()
                },
            ]))
        }
        return UIMenu(children: children)
    }

    private func sortMenu(title: String, inline: Bool) -> UIMenu {
        UIMenu(title: title, options: inline ? .displayInline : [], children: kind.sortOptions(sources: model.ratingSources).map { option in
            UIAction(title: option.title, image: option.source.flatMap(BrandMark.init(source:))?.menuImage, state: model.options.sort == option.key ? .on : .off) { [weak self] _ in
                Haptics.selection()
                self?.model.setSort(option.key)
            }
        })
    }

    private func genreMenu(title: String, image: UIImage? = nil) -> UIMenu {
        var actions = [UIAction(title: String(localized: "All Genres"), state: model.options.genre == nil ? .on : .off) { [weak self] _ in
            Haptics.selection()
            self?.model.setGenre(nil)
        }]
        actions += model.genres.map { genre in
            UIAction(title: genre.title, state: model.options.genre == genre.key ? .on : .off) { [weak self] _ in
                Haptics.selection()
                self?.model.setGenre(genre.key)
            }
        }
        return UIMenu(title: title, image: image, children: actions)
    }

    private func facetMenu(_ facet: LibraryFacet, title: String, image: UIImage? = nil) -> UIMenu {
        var actions = [UIAction(title: facet.allTitle, state: model.options.facets[facet] == nil ? .on : .off) { [weak self] _ in
            Haptics.selection()
            self?.model.setFacet(facet, nil)
        }]
        actions += (model.facetChoices[facet] ?? []).map { choice in
            UIAction(title: facet.display(choice.title), state: model.options.facets[facet] == choice.key ? .on : .off) { [weak self] _ in
                Haptics.selection()
                self?.model.setFacet(facet, choice.key)
            }
        }
        return UIMenu(title: title, image: image, children: actions)
    }

    /// Stand-alone grids (pushed from Settings) have no library host, so they carry the options, grid-size and
    /// folders buttons themselves.
    private func installControls() {
        guard host == nil else {
            host?.libraryGridDidUpdateOptions(self)
            return
        }
        refreshOwnControls()
        navigationItem.rightBarButtonItems = [optionsItem, gridSizeItem, foldersItem]
    }

    private func refreshOwnControls() {
        optionsItem.menu = optionsMenu()
        optionsItem.image = LibraryGridOptions.optionsImage(filtering: model.options.isFiltering)
    }


    /// Whether Recently Watched is in view: its row runs to the trailing edge, so the A–Z index waits until the grid
    /// it jumps through fills the screen.
    private var railIsOnScreen: Bool {
        guard let section = dataSource.snapshot().sectionIdentifiers.firstIndex(of: .recentlyWatched),
              collectionView.numberOfSections > section, collectionView.numberOfItems(inSection: section) > 0,
              let first = collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: section)) else { return false }
        let visible = collectionView.bounds.inset(by: collectionView.adjustedContentInset)
        return first.frame.maxY > visible.minY && first.frame.minY < visible.maxY
    }

    private func updateScrubberVisibility() {
        guard isViewLoaded else { return }
        let available = view.safeAreaLayoutGuide.layoutFrame.height - Theme.Space.m
        let needed = scrubber.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height
        let offered = model.offersAlphabetJump
            && contentUnavailableConfiguration == nil
            && needed <= available
        let visible = offered && !railIsOnScreen
        collectionView.showsVerticalScrollIndicator = !visible
        if offered != showsIndex {
            showsIndex = offered
            collectionView.collectionViewLayout.invalidateLayout()
        }
        guard visible == scrubber.isHidden else { return }
        if visible { scrubber.isHidden = false }
        let animations = { self.scrubber.alpha = visible ? 1 : 0 }
        let completion: (Bool) -> Void = { [weak self] _ in
            guard let self, !visible, self.scrubber.alpha == 0 else { return }
            self.scrubber.isHidden = true
        }
        if view.window == nil || UIAccessibility.isReduceMotionEnabled {
            animations()
            completion(true)
        } else {
            UIView.animate(withDuration: 0.2, animations: animations, completion: completion)
        }
    }

    private func jump(to letter: String) {
        model.jump(to: letter) { [weak self] index in
            self?.scrollToGridIndex(index)
        }
    }

    /// Estimated cell heights make one long jump land slightly off, so the scroll is repeated after
    /// the layout has measured the cells around the target.
    private func scrollToGridIndex(_ index: Int) {
        let count = model.gridIds.count
        guard count > 0, let section = dataSource.snapshot().indexOfSection(.grid) else { return }
        let target = IndexPath(item: min(max(index, 0), count - 1), section: section)
        collectionView.scrollToItem(at: target, at: .top, animated: false)
        collectionView.layoutIfNeeded()
        collectionView.scrollToItem(at: target, at: .top, animated: false)
    }

    private func scrollToTop() {
        let top = -collectionView.adjustedContentInset.top
        guard collectionView.contentOffset.y > top else { return }
        collectionView.setContentOffset(CGPoint(x: collectionView.contentOffset.x, y: top), animated: false)
    }

    private func updateCurrentLetter() {
        guard !scrubber.isHidden, !scrubber.isTracking, model.alphabet != nil,
              let section = dataSource.snapshot().indexOfSection(.grid) else { return }
        let first = collectionView.indexPathsForVisibleItems.filter { $0.section == section }.min()
        scrubber.setCurrentLetter(first.flatMap { model.letter(atGridIndex: $0.item) })
    }


    private func observeDownloads() {
        guard kind == .movie, downloadObserver == nil else { return }
        downloadObserver = DownloadManager.shared.addObserver { [weak self] event in
            switch event {
            case .changed, .finished, .failed:
                self?.reconfigureVisiblePosters()
            case .progress:
                break
            }
        }
    }


    private static let collectionsChip = "collections"

    func openCollections() {
        MidgarLog.info("Collections tapped section=\(sectionId)", category: .ui)
        navigationController?.pushViewController(CollectionScreens.collections(api: api, sectionId: sectionId, title: title ?? ""), animated: true)
    }

    func openFolderBrowser() {
        MidgarLog.info("Folder browse tapped section=\(sectionId)", category: .ui)
        navigationController?.pushViewController(FolderBrowserViewController(api: api, source: .section(sectionId), folderTitle: String(localized: "Browse Folders")), animated: true)
    }

    private func showAllRecent() {
        Haptics.selection()
        let grid = RecentlyWatchedGridViewController(api: api, sectionId: sectionId, kind: kind, items: model.recentItems, artworkAspect: artworkAspect)
        navigationController?.pushViewController(grid, animated: true)
    }

    private func openDetail(_ item: PlexMetadata, zoomingFrom source: Item? = nil) {
        guard let destination = LibraryDestination(browsing: item) else { return }
        push(destination.viewController(api: api), zoomingFrom: source)
    }

    private func push(_ detail: UIViewController, zoomingFrom source: Item?) {
        if #available(iOS 18.0, *), let source {
            detail.preferredTransition = .zoom { [weak self] _ in
                self?.posterCell(for: source)
            }
        }
        navigationController?.pushViewController(detail, animated: true)
    }

    private func media(at indexPath: IndexPath) -> PlexMetadata? {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .media(let id): return model.item(withId: id)
        case .recent(let id): return model.recentItem(withId: id)
        case .header, nil: return nil
        }
    }

    private func posterCell(for item: Item) -> UIView? {
        guard let indexPath = dataSource.indexPath(for: item) else { return nil }
        return collectionView.cellForItem(at: indexPath)
    }

    private func quickPlay(_ item: PlexMetadata, fromBeginning: Bool = false) {
        Haptics.light()
        Theme.playTitle(api: api, item: item, from: self, resumePosition: fromBeginning ? 0 : nil) { [weak self] in self?.playerCoordinator = $0 }
    }

    private func setWatched(_ item: PlexMetadata, watched: Bool) {
        Haptics.light()
        model.setWatched(ratingKey: item.id, watched: watched)
    }

    /// A poster's menu in sections: what plays it, what saves it, what marks it, where it goes, and the owner's tools.
    private func contextMenu(for item: PlexMetadata, at indexPath: IndexPath) -> UIMenu {
        var plays = [UIMenuElement]()
        var marks = [UIMenuElement]()
        var goes = [UIMenuElement]()
        for action in LibraryItemAction.grid(for: item, kind: kind) {
            let element = action.menuAction { [weak self] in
                self?.perform(action, on: item)
            }
            switch action.kind {
            case .play, .playFromBeginning: plays.append(element)
            case .setWatched: marks.append(element)
            default: goes.append(element)
            }
        }
        marks.append(contentsOf: CoverMenu.elements(for: item))
        var saves = [UIMenuElement]()
        if let watchlist = WatchlistMenu.element(for: item, api: api, host: self) {
            saves.append(watchlist)
        }
        if item.isPlaylistable {
            saves.append(PlaylistMenu.addMenu(for: [item], api: api, host: self))
        }
        if kind == .movie {
            saves.append(DownloadMenu.action(for: item))
        }
        goes.append(contentsOf: ShareActions.elements(WatchCardOrigin(item: item), api: api, host: self))
        var manage: [UIMenuElement] = [UIAction(title: SelectionCopy.select, image: UIImage(systemName: "checkmark.circle")) { [weak self] _ in
            self?.selection.begin(with: indexPath)
        }]
        if let menu = ManageMenus.itemMenu(for: item, api: api, host: self, researched: research[item.id] != nil, leavesScreenWhenDeleted: false,
                                           reload: { [weak self] in self?.libraryChanged() }) {
            manage.append(menu)
        }
        return MenuSections.menu([plays, saves, marks, goes, manage])
    }

    private func perform(_ action: LibraryItemAction, on item: PlexMetadata) {
        switch action.kind {
        case .play:
            quickPlay(item)
        case .playFromBeginning:
            quickPlay(item, fromBeginning: true)
        case .setWatched(let watched):
            setWatched(item, watched: watched)
        case .viewDetails:
            openDetail(item)
        case .goToShow:
            return
        }
    }
}

extension LibraryGridViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath) != .header
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard collectionView.isEditing else { return dataSource.itemIdentifier(for: indexPath) != .header }
        return selectableItem(at: indexPath) != nil
    }

    func collectionView(_ collectionView: UICollectionView, shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath) -> Bool {
        selectableItem(at: indexPath) != nil
    }

    func collectionView(_ collectionView: UICollectionView, didBeginMultipleSelectionInteractionAt indexPath: IndexPath) {
        selection.begin()
    }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        if selection.isActive { selection.update() }
    }

    func collectionView(_ collectionView: UICollectionView, canFocusItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath) != .header
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if selection.isActive {
            Haptics.selection()
            selection.update()
            return
        }
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .media(let id):
            guard let item = model.item(withId: id) else { return }
            openDetail(item, zoomingFrom: .media(id))
        case .recent(let id):
            guard let item = model.recentItem(withId: id) else { return }
            push(RecentlyWatchedActions.destination(for: item, kind: kind, api: api), zoomingFrom: .recent(id))
        case .header, nil:
            return
        }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard case .media = dataSource.itemIdentifier(for: indexPath) else { return }
        model.loadNextPageIfNeeded(near: indexPath.item)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard !selection.isActive, let indexPath = indexPaths.first else { return nil }
        switch dataSource.itemIdentifier(for: indexPath) {
        case .media(let id):
            guard let item = model.item(withId: id) else { return nil }
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
                self?.contextMenu(for: item, at: indexPath).addingNewWindow(for: item)
            })
        case .recent(let id):
            guard let item = model.recentItem(withId: id) else { return nil }
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
                guard let self else { return nil }
                return RecentlyWatchedActions.contextMenu(
                    for: item,
                    kind: kind,
                    api: api,
                    host: self,
                    open: { [weak self] in self?.navigationController?.pushViewController($0, animated: true) },
                    play: { [weak self] item, fromBeginning in self?.quickPlay(item, fromBeginning: fromBeginning) },
                    setWatched: { [weak self] item, watched in self?.setWatched(item, watched: watched) }
                ).addingNewWindow(for: item)
            })
        case .header, nil:
            return nil
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateCurrentLetter()
        guard showsIndex, railIsOnScreen != scrubber.isHidden else { return }
        updateScrubberVisibility()
    }
}

extension LibraryGridViewController: UICollectionViewDataSourcePrefetching {
    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        guard let section = dataSource.snapshot().indexOfSection(.grid),
              let furthest = indexPaths.filter({ $0.section == section }).map(\.item).max() else { return }
        model.loadNextPageIfNeeded(near: furthest)
    }
}

extension LibraryGridViewController: LibrarySelectionHosting {
    var selectionCollectionView: UICollectionView { collectionView }

    func selectableItem(at indexPath: IndexPath) -> PlexMetadata? {
        guard case .media(let id) = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return model.item(withId: id)
    }

    var selectableTotal: Int { model.pager.titleCount }

    func loadAllSelectable(_ done: @escaping @MainActor ([IndexPath]) -> Void) {
        let pager = model.pager
        guard pager.serverOffset < pager.totalSize else {
            done(gridIndexPaths)
            return
        }
        model.fetchPage(offset: pager.serverOffset, size: pager.totalSize - pager.serverOffset) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                applySnapshot()
                done(gridIndexPaths)
            }
        }
    }

    /// Every title cell's index path.
    private var gridIndexPaths: [IndexPath] {
        guard let section = dataSource.snapshot().indexOfSection(.grid) else { return [] }
        return (0..<collectionView.numberOfItems(inSection: section)).map { IndexPath(item: $0, section: section) }
    }

    var selectionHasResearch: Bool { !research.isEmpty }

    var selectionBarHost: UIViewController { parent as? LibraryViewController ?? self }

    func selectionDidFinish(_ action: LibraryBatchAction, items: [PlexMetadata]) {
        CleanupReports.shared.changed(sectionId: sectionId, api: api, by: action.cleanupChange(for: items))
        libraryChanged()
    }
}
