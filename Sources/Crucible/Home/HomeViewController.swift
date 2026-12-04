import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarCore
import os
@preconcurrency import UIKit

final class HomeViewController: UICollectionViewController {
    enum Section: Hashable {
        case skeleton, tonight, hero, nothingFits, continueWatching, upNext, week, recentlyAdded, watchlistReleases, rateWatched, topTen
    }

    enum Item: Hashable {
        case media(String, HomeBucket)
        case rate(String)
        case release(String)
        case top(String)
        case missingNext(String)
        case week
        case skeleton
        case tonight
        case nothingFits
    }

    private let api: APIClient
    private let feed: HomeFeed
    private var loadTask: Task<Void, Never>?
    private var serverState: ServerStateFollower?
    private var weekTask: Task<Void, Never>?
    private var surpriseTask: Task<Void, Never>?
    private let surpriseMenuItem = UIBarButtonItem()
    private let serverMenuItem = UIBarButtonItem()
    private lazy var whatToWatchItem: UIBarButtonItem = {
        let item = UIBarButtonItem(image: UIImage(systemName: "wand.and.stars"), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.openWhatToWatch()
        })
        item.title = WatchCopy.title
        item.accessibilityLabel = WatchCopy.title
        item.accessibilityIdentifier = "home.whatToWatch"
        return item
    }()
    private lazy var clipsItem: UIBarButtonItem = {
        let item = VerticalBar.item(title: ClipsCopy.title, symbol: "play.rectangle.on.rectangle") { [weak self] in
            self?.openClips()
        }
        item.accessibilityIdentifier = "home.bar.clips"
        return item
    }()
    private lazy var resumeItem: UIBarButtonItem = {
        let item = VerticalBar.item(title: String(localized: "Resume"), symbol: "play.fill") { [weak self] in
            self?.playHighlightedTitle()
        }
        VerticalBar.rank(item, .keep)
        return item
    }()
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var preloaded: PlexMediaContainer?
    private var visibilityObserver: UUID?
    private var weekSummary: HomeWeekSummary?
    private var isShowingSkeleton = false
    private var skipNextAppearanceLoad = false
    private var playerCoordinator: PlayerCoordinator?
    private var pointerRest: PointerRest?
    private let leadRest = RestWatch { InstantStart.cool($0) }
    /// Whether the title Home leads with has been made ready since Home last appeared (`warmLead`).
    private var hasWarmedLead = false
    private lazy var mediaDrag = MediaDragSource { [weak self] indexPath in self?.media(at: indexPath) }
    private weak var sectionGrid: HomeSectionGridViewController?
    private var heroHeight: CGFloat = 0
    private lazy var rateFeed = RatingAsksFeed(api: api)
    private var asks: [RatingAsk] = []
    private var pendingRated = Set<String>()
    private var asksTask: Task<Void, Never>?
    private var ledgerObserver: UUID?
    private var layoutObserver: UUID?
    private var budgetObserver: UUID?
    private var releases: [WatchlistRelease] = []
    private var releasesObserver: UUID?
    private var releasesTask: Task<Void, Never>?
    private var missingNext: [MissingNext] = []
    private var missingNextObserver: UUID?
    private var topTen = ServerTopTen.Board.empty
    private var topTenTask: Task<Void, Never>?
    /// Shows or hides What to Watch when Midgar learns whether model calls are made where the device connects from.
    nonisolated(unsafe) private var regionObserver: NSObjectProtocol?
    private var missingNextTask: Task<Void, Never>?
    /// A pull to refresh also looks again for the next episodes the server lacks, once Home has reloaded.
    private var forceGaps = false

    init(api: APIClient, preloaded: PlexMediaContainer? = nil) {
        self.api = api
        self.feed = HomeFeed(api: api)
        self.preloaded = preloaded
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let regionObserver {
            NotificationCenter.default.removeObserver(regionObserver)
        }
        if let visibilityObserver {
            Task { @MainActor in LibraryVisibility.removeObserver(visibilityObserver) }
        }
        if let ledgerObserver {
            Task { @MainActor in FinishedTitlesLedger.shared.removeObserver(ledgerObserver) }
        }
        if let layoutObserver {
            Task { @MainActor in HomeLayout.removeObserver(layoutObserver) }
        }
        if let budgetObserver {
            Task { @MainActor in TonightBudgetStore.removeObserver(budgetObserver) }
        }
        if let releasesObserver {
            Task { @MainActor in WatchlistReleases.shared.removeObserver(releasesObserver) }
        }
        if let missingNextObserver {
            Task { @MainActor in UpNextGaps.shared.removeObserver(missingNextObserver) }
        }
        asksTask?.cancel()
        releasesTask?.cancel()
        missingNextTask?.cancel()
        topTenTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Home", comment: "Navigation title of the Home tab")
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always
        view.backgroundColor = Theme.Color.canvas
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.allowsKeyboardFocus()
        collectionView.dragDelegate = mediaDrag
        pointerRest = PointerRest(on: collectionView, api: api) { [weak self] in self?.playedByTap(at: $0) }
        collectionView.showsVerticalScrollIndicator = false
        configureNavButtons()
        configureDataSource()
        collectionView.collectionViewLayout = createLayout()

        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in
            self?.forceGaps = true
            self?.loadData()
            self?.loadWeek()
            self?.loadReleases(force: true)
            self?.loadTopTen(force: true)
        }, for: .valueChanged)
        collectionView.refreshControl = refresh
        visibilityObserver = LibraryVisibility.addObserver { [weak self] in
            self?.libraryVisibilityChanged()
        }
        layoutObserver = HomeLayout.addObserver { [weak self] in
            self?.libraryVisibilityChanged()
            self?.loadReleases(force: false)
            self?.loadTopTen(force: false)
        }
        budgetObserver = TonightBudgetStore.addObserver { [weak self] in
            self?.budgetChanged()
        }
        releasesObserver = WatchlistReleases.shared.addObserver { [weak self] in
            self?.releasesChanged()
        }
        releases = WatchlistReleases.shared.releases()
        topTen = ServerTopTenStore.currentViewer().map { ServerTopTenStore.shared.board(viewer: $0, excluded: LibraryVisibility.excluded) } ?? .empty
        missingNextObserver = UpNextGaps.shared.addObserver { [weak self] in
            self?.missingNextChanged()
        }
        ledgerObserver = FinishedTitlesLedger.shared.addObserver { [weak self] in
            self?.asksChanged()
        }
        regionObserver = NotificationCenter.default.addObserver(forName: MidgarModelRegion.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.configureNavButtons() }
        }
        asks = rateFeed.current()
        followServerState()

        if let preloaded {
            self.preloaded = nil
            skipNextAppearanceLoad = true
            apply(container: preloaded, animated: false)
        } else if !hydrateFromSnapshot() {
            showSkeleton()
        }
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        updateBarChrome()
        updateServerMenu()
        loadWeek()
        loadAsks()
        loadReleases(force: false)
        loadTopTen(force: false)
        _ = serverState?.takeStale()
        hasWarmedLead = false
        if skipNextAppearanceLoad {
            skipNextAppearanceLoad = false
        } else {
            loadData()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("home")
        warmLead()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        loadTask?.cancel()
        leadRest.moved(onto: nil)
    }


    /// A bar that moves to the other edge on the fold changes the room beside it, so the rails are measured again.
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        collectionView.collectionViewLayout.invalidateLayout()
    }

    /// Anything that moves Continue Watching, Up Next or Recently Added, here or on another device, reloads Home while it or its
    /// See All grid is on screen; otherwise Home reloads when it next appears, as it always does, or when Clips closes over it.
    private func followServerState() {
        serverState = ServerStateFollower(isOnScreen: { [weak self] in
            guard let self else { return false }
            return isUncovered || sectionGrid?.viewIfLoaded?.window != nil
        }, refresh: { [weak self] in
            self?.loadData()
            self?.loadWeek()
        })
    }

    /// Home is in the window and not under Clips, which leaves it there while covering it whole.
    private var isUncovered: Bool {
        viewIfLoaded?.window != nil && !(presentedViewController is ClipsViewController)
    }

    /// The hero grows with the window, so a resize or a rotation re-measures it. The pass can run inside a snapshot apply, so the
    /// hero is reconfigured once it is over rather than reentrantly.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let height = Theme.heroHeight(width: collectionView.bounds.width, height: collectionView.bounds.height)
        guard abs(height - heroHeight) > 0.5 else { return }
        heroHeight = height
        Task { @MainActor [weak self] in self?.reconfigureHero() }
    }

    private func reconfigureHero() {
        var snapshot = dataSource.snapshot()
        guard snapshot.sectionIdentifiers.contains(.hero) else { return }
        snapshot.reconfigureItems(snapshot.itemIdentifiers(inSection: .hero))
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: - Snapshot cache

    @discardableResult
    private func hydrateFromSnapshot() -> Bool {
        guard feed.hydrateFromSnapshot() else { return false }
        rebuildSnapshot(animated: false)
        return true
    }

    private func libraryVisibilityChanged() {
        asks = rateFeed.current()
        guard !isShowingSkeleton else { return }
        feed.reapplyLibraryVisibility()
        rebuildSnapshot(animated: true)
        contentUnavailableConfiguration = feed.isEmpty ? Self.emptyHomeConfiguration() : nil
        sectionGrid.map { $0.update(items: feed.arrangement.items(for: $0.bucket)) }
        loadWeek()
        loadTopTen(force: false)
    }

    /// A new Tonight I have budget re-sorts what is already loaded, and the title Home now leads with is made ready to play.
    /// The cards that stay show the same titles as before, so only the row of times and the nothing-fits message are drawn
    /// again: redrawing every card on screen held an iPhone XS for 58 ms at each tap.
    private func budgetChanged() {
        guard !isShowingSkeleton else { return }
        feed.reapplyLibraryVisibility()
        rebuildSnapshot(animated: true) { $0 == .tonight || $0 == .nothingFits }
        contentUnavailableConfiguration = feed.isEmpty ? Self.emptyHomeConfiguration() : nil
        sectionGrid.map { $0.update(items: feed.arrangement.items(for: $0.bucket)) }
        hasWarmedLead = false
        warmLead()
    }

    /// What Home says when tonight's budget sets every title aside, with the way back to all of them.
    private static func nothingFitsConfiguration(for arrangement: HomeArrangement) -> UIContentUnavailableConfiguration {
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "moon.zzz")
        config.text = TonightCopy.nothingFitsTitle(arrangement.budget)
        config.secondaryText = TonightCopy.nothingFitsMessage(hidden: arrangement.setAside)
        var button = UIButton.Configuration.filled()
        button.title = TonightCopy.showEverything
        button.cornerStyle = .capsule
        button.baseBackgroundColor = Theme.Color.accent
        config.button = button
        config.buttonProperties.primaryAction = UIAction { _ in
            Haptics.selection()
            TonightBudgetStore.set(.any)
        }
        return config
    }

    private static func emptyHomeConfiguration() -> UIContentUnavailableConfiguration {
        let copy = HomeStateCopy.empty(librariesAreFiltered: LibraryVisibility.isCustomized, rowsAreHidden: HomeLayout.contentRowsAreOff)
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "play.rectangle")
        config.text = copy.title
        config.secondaryText = copy.message
        return config
    }

    // MARK: - Content

    private func showSkeleton() {
        isShowingSkeleton = true
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.skeleton])
        snapshot.appendItems([.skeleton], toSection: .skeleton)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// Rebuilds Home from the arrangement. Every item still on screen is drawn again unless `redraws` names the ones whose
    /// content changed.
    private func rebuildSnapshot(animated: Bool, redraws: ((Item) -> Bool)? = nil) {
        let layout = feed.arrangement
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if layout.hasContent {
            snapshot.appendSections([.tonight])
            snapshot.appendItems([.tonight], toSection: .tonight)
        }
        if let hero = layout.hero {
            snapshot.appendSections([.hero])
            snapshot.appendItems([.media(hero.id, .hero)], toSection: .hero)
        }
        if layout.nothingFits {
            snapshot.appendSections([.nothingFits])
            snapshot.appendItems([.nothingFits], toSection: .nothingFits)
        }
        for row in HomeLayout.visibleRows() {
            switch row {
            case .continueWatching where !layout.continueRail.isEmpty:
                snapshot.appendSections([.continueWatching])
                snapshot.appendItems(layout.continueRail.map { .media($0.id, .continueWatching) }, toSection: .continueWatching)
            case .upNext where !layout.upNext.isEmpty || (!layout.isEmpty && !missingNext.isEmpty):
                snapshot.appendSections([.upNext])
                snapshot.appendItems(layout.upNext.map { .media($0.id, .upNext) } + missingNext.map { .missingNext($0.id) }, toSection: .upNext)
            case .thisWeek where layout.showsWeekCard(hasWeekActivity: weekSummary?.isEmpty == false):
                snapshot.appendSections([.week])
                snapshot.appendItems([.week], toSection: .week)
            case .recentlyAdded where !layout.recent.isEmpty:
                snapshot.appendSections([.recentlyAdded])
                snapshot.appendItems(layout.recent.map { .media($0.id, .recentlyAdded) }, toSection: .recentlyAdded)
            case .watchlistReleases where layout.hasContent && !releases.isEmpty:
                snapshot.appendSections([.watchlistReleases])
                snapshot.appendItems(releases.map { .release($0.id) }, toSection: .watchlistReleases)
            case .rateWatched where layout.hasContent && !visibleAsks.isEmpty:
                snapshot.appendSections([.rateWatched])
                snapshot.appendItems(visibleAsks.map { .rate($0.id) }, toSection: .rateWatched)
            case .topTen where layout.hasContent && topTen.isShown:
                snapshot.appendSections([.topTen])
                snapshot.appendItems(topTen.entries.map { .top($0.id) }, toSection: .topTen)
            default:
                break
            }
        }

        let current = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { current.indexOfItem($0) != nil && redraws?($0) != false })

        let wasSkeleton = isShowingSkeleton
        isShowingSkeleton = false
        if wasSkeleton, layout.hasContent, view.window != nil, !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: collectionView, duration: 0.25, options: .transitionCrossDissolve) {
                self.dataSource.apply(snapshot, animatingDifferences: false)
            }
        } else {
            dataSource.apply(snapshot, animatingDifferences: animated && !wasSkeleton)
        }
        refreshSectionGrid()
    }

    private func refreshSectionGrid() {
        guard let sectionGrid else { return }
        sectionGrid.update(items: feed.arrangement.items(for: sectionGrid.bucket))
    }

    // MARK: - Layout

    private func createLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            guard let self,
                  let section = dataSource.snapshot().sectionIdentifiers[safe: sectionIndex] else { return nil }
            let hugeType = environment.traitCollection.preferredContentSizeCategory >= .accessibilityExtraLarge
            let room = Theme.Room(environment)
            switch section {
            case .skeleton:
                let layoutSection = Self.fullWidthSection(estimatedHeight: 420)
                layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0)
                return layoutSection
            case .tonight:
                let layoutSection = Self.fullWidthSection(estimatedHeight: 72)
                layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: Theme.Space.xs, trailing: 0)
                return layoutSection
            case .nothingFits:
                let layoutSection = Self.fullWidthSection(estimatedHeight: 280)
                layoutSection.contentInsets = Theme.sideInsets(environment, maxWidth: Theme.readableWidth)
                return layoutSection
            case .hero:
                let layoutSection = Self.fullWidthSection(estimatedHeight: Theme.Size.heroCardHeight)
                layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: room.gutter, bottom: Theme.Space.xs, trailing: room.gutter)
                return layoutSection
            case .week:
                let layoutSection = Self.fullWidthSection(estimatedHeight: 96)
                var insets = Theme.sideInsets(environment)
                insets.top = Theme.Space.m
                insets.bottom = Theme.Space.xs
                layoutSection.contentInsets = insets
                return layoutSection
            case .continueWatching:
                let width = self.railWidth(preferred: room.landscapeCardWidth, minimum: 150, room: room, environment: environment)
                return Theme.railSection(
                    width: width,
                    estimatedHeight: width * 9 / 16 + 52,
                    columns: hugeType ? 1 : nil,
                    gutter: room.gutter
                )
            case .upNext, .recentlyAdded, .watchlistReleases, .rateWatched:
                let width = self.railWidth(preferred: room.posterRailWidth, minimum: 96, room: room, environment: environment)
                return Theme.railSection(
                    width: width,
                    estimatedHeight: width * Theme.Size.posterAspect + Theme.Size.captionBlockHeight,
                    columns: hugeType ? 2 : nil,
                    gutter: room.gutter
                )
            case .topTen:
                let geometry = RankNumeralView.Geometry.self
                let width = self.railWidth(
                    preferred: geometry.cardWidth(poster: room.posterRailWidth),
                    minimum: geometry.cardWidth(poster: 96),
                    room: room,
                    environment: environment
                )
                return Theme.railSection(
                    width: width,
                    estimatedHeight: geometry.posterWidth(card: width) * Theme.Size.posterAspect + Theme.Size.captionBlockHeight,
                    columns: nil,
                    gutter: room.gutter
                )
            }
        }
    }

    /// The width a rail's cards take so a whole number of them fills the screen beside the bar rather than running under it.
    private func railWidth(
        preferred: CGFloat,
        minimum: CGFloat,
        room: Theme.Room,
        environment: NSCollectionLayoutEnvironment
    ) -> CGFloat {
        let available = environment.container.effectiveContentSize.width - room.gutter * 2
        return Theme.railWidth(preferred: preferred, minimum: minimum, available: available, gap: Theme.Space.s)
    }

    private static func fullWidthSection(estimatedHeight: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(estimatedHeight))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
        return NSCollectionLayoutSection(group: group)
    }

    // MARK: - Cells

    private func configureDataSource() {
        let heroReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let self, let item = feed.item(id: id) else { return }
            cell.contentConfiguration = heroConfiguration(for: item)
            cell.accessibilityIdentifier = "home.card.hero.\(id)"
        }

        let landscapeReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let item = self?.feed.item(id: id) else { return }
            cell.contentConfiguration = HomeMediaActions.landscapeConfiguration(for: item)
            cell.accessibilityIdentifier = "home.card.continueWatching.\(id)"
        }

        let posterReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, entry in
            guard case .media(let id, let bucket) = entry, let item = self?.feed.item(id: id) else { return }
            cell.contentConfiguration = HomeMediaActions.posterConfiguration(for: item, bucket: bucket)
            cell.accessibilityIdentifier = "home.card.\(bucket.rawValue).\(id)"
        }

        let rateReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let ask = self?.asks.first(where: { $0.id == id }) else { return }
            cell.contentConfiguration = RateAskActions.posterConfiguration(for: ask)
            cell.accessibilityIdentifier = "home.rate.\(id)"
        }

        let missingNextReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let entry = self?.missingNext.first(where: { $0.id == id }) else { return }
            cell.contentConfiguration = HomeMediaActions.posterConfiguration(for: entry)
            cell.accessibilityIdentifier = "home.missingNext.\(entry.showRatingKey)"
        }

        let releaseReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let release = self?.releases.first(where: { $0.id == id }) else { return }
            cell.contentConfiguration = WatchlistReleaseActions.posterConfiguration(for: release)
            cell.accessibilityIdentifier = "home.release.\(release.discoverKey)"
        }

        let topTenReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let entry = self?.topTen.entries.first(where: { $0.id == id }), let item = entry.item else { return }
            cell.contentConfiguration = TopTenCardConfiguration(entry: entry, item: item)
            cell.accessibilityIdentifier = "home.top10.\(entry.rank)"
        }

        let weekReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            cell.contentConfiguration = HomeWeekConfiguration(model: self?.weekSummary?.cardModel)
        }

        let skeletonReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { cell, _, _ in
            cell.contentConfiguration = HomeSkeletonConfiguration()
        }

        let tonightReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = TonightChoiceConfiguration(
                budget: feed.arrangement.budget,
                onSelect: { TonightBudgetStore.set($0) },
                onClips: DemoMode.shared.isActive ? nil : { [weak self] in self?.openClips() }
            )
        }

        let nothingFitsReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = Self.nothingFitsConfiguration(for: feed.arrangement)
            cell.accessibilityIdentifier = "home.nothingFits"
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .media(let id, .hero):
                return collectionView.dequeueConfiguredReusableCell(using: heroReg, for: indexPath, item: id)
            case .media(let id, .continueWatching):
                return collectionView.dequeueConfiguredReusableCell(using: landscapeReg, for: indexPath, item: id)
            case .media:
                return collectionView.dequeueConfiguredReusableCell(using: posterReg, for: indexPath, item: item)
            case .rate(let id):
                return collectionView.dequeueConfiguredReusableCell(using: rateReg, for: indexPath, item: id)
            case .release(let id):
                return collectionView.dequeueConfiguredReusableCell(using: releaseReg, for: indexPath, item: id)
            case .top(let id):
                return collectionView.dequeueConfiguredReusableCell(using: topTenReg, for: indexPath, item: id)
            case .missingNext(let id):
                return collectionView.dequeueConfiguredReusableCell(using: missingNextReg, for: indexPath, item: id)
            case .week:
                return collectionView.dequeueConfiguredReusableCell(using: weekReg, for: indexPath, item: item)
            case .skeleton:
                return collectionView.dequeueConfiguredReusableCell(using: skeletonReg, for: indexPath, item: item)
            case .tonight:
                return collectionView.dequeueConfiguredReusableCell(using: tonightReg, for: indexPath, item: item)
            case .nothingFits:
                return collectionView.dequeueConfiguredReusableCell(using: nothingFitsReg, for: indexPath, item: item)
            }
        }

        let headerReg = UICollectionView.SupplementaryRegistration<UICollectionViewCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, indexPath in
            guard let self, let section = dataSource.snapshot().sectionIdentifiers[safe: indexPath.section] else { return }
            var config = SectionHeaderConfiguration()
            switch section {
            case .continueWatching:
                config.title = feed.arrangement.title(for: .continueWatching)
            case .upNext:
                config.title = feed.arrangement.title(for: .upNext)
                if !feed.arrangement.upNext.isEmpty {
                    config.actionTitle = String(localized: "See All")
                    config.onAction = { [weak self] in self?.showAll(.upNext) }
                }
            case .recentlyAdded:
                config.title = feed.arrangement.title(for: .recentlyAdded)
                config.actionTitle = String(localized: "See All")
                config.onAction = { [weak self] in self?.showAll(.recentlyAdded) }
            case .watchlistReleases:
                config.title = WatchlistReleaseCopy.rowTitle
            case .topTen:
                config.title = TopTenCopy.rowTitle(server: ServerBootstrap.connection()?.serverName)
            case .rateWatched:
                config.title = RatingAskCopy.rowTitle
                config.actionTitle = String(localized: "See All")
                config.onAction = { [weak self] in self?.showAllAsks() }
            case .skeleton, .tonight, .hero, .nothingFits, .week:
                break
            }
            cell.contentConfiguration = config
        }

        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerReg, for: indexPath)
        }
    }

    private func heroConfiguration(for item: PlexMetadata) -> HomeHeroConfiguration {
        let model = feed.heroModel(for: item)
        var config = HomeHeroConfiguration()
        let id = model.id
        config.artwork = model.backdropPath.map { .backdrop($0) } ?? .none
        config.eyebrow = model.eyebrow
        config.title = model.title
        config.subtitle = model.subtitle
        config.actionTitle = model.actionTitle
        config.trailingText = model.trailingText
        config.progress = model.progress
        config.spokenLabel = model.spokenLabel
        config.minimumHeight = Theme.heroHeight(width: collectionView.bounds.width, height: collectionView.bounds.height)
        config.onPrimary = { [weak self] in self?.play(id: id) }
        config.onPrimaryTouch = { [weak self] in self?.warm(id: id, intent: .poised) }
        config.onDetails = { [weak self] in self?.openDetail(id: id) }
        return config
    }

    // MARK: - Navigation bar

    private func configureNavButtons() {
        surpriseMenuItem.image = UIImage(systemName: "shuffle")
        surpriseMenuItem.accessibilityLabel = String(localized: "Surprise Me")
        let kinds: [(SurpriseMe.Kind, String)] = [
            (.any, "sparkles"),
            (.movie, "film"),
            (.show, "tv"),
        ]
        surpriseMenuItem.menu = UIMenu(title: String(localized: "Surprise Me"), children: kinds.map { kind, symbol in
            UIAction(title: kind.menuTitle, image: UIImage(systemName: symbol)) { [weak self] _ in self?.surprise(kind) }
        })

        serverMenuItem.image = UIImage(systemName: "server.rack")
        updateBarChrome()
        updateServerMenu()
        VerticalBar.observe(self) { (controller: HomeViewController) in controller.updateBarChrome() }
    }

    /// Where Home keeps its one-press actions: at the foot of a vertical bar, beside the server and Surprise Me menus at
    /// the top, and in the navigation bar where the bars run across the screen.
    private func updateBarChrome() {
        let vertical = VerticalBar.isPresent(in: traitCollection)
        let clips = DemoMode.shared.isActive ? [] : [clipsItem]
        var top = [serverMenuItem]
        if HostedBrain.isAvailable, !vertical { top.append(whatToWatchItem) }
        top.append(surpriseMenuItem)
        navigationItem.rightBarButtonItems = top
        let foot = (HostedBrain.isAvailable ? [whatToWatchItem] : []) + clips + [resumeItem]
        VerticalBar.show(vertical ? foot : nil, on: self)
    }

    private func updateServerMenu() {
        let connection = ServerBootstrap.connection()
        let name = connection?.serverName ?? String(localized: "Plex Server")
        let route = connection.map { HomeServerRoute.classify($0.serverURI) }
        let status = UIAction(
            title: String(localized: "Connected to \(name)"),
            image: UIImage(systemName: route?.symbol ?? "checkmark.circle.fill"),
            attributes: [.disabled],
            handler: { _ in }
        )
        status.subtitle = route.map { String(localized: "\($0.title) connection") }
        let switchServer = UIAction(title: String(localized: "Switch Server"), image: UIImage(systemName: "arrow.left.arrow.right")) { [weak self] _ in
            self?.presentServerSwitcher()
        }
        serverMenuItem.menu = UIMenu(children: DemoMode.shared.isActive ? [status] : [status, switchServer])
        serverMenuItem.accessibilityLabel = route.map { String(localized: "Server: \(name), \($0.title.lowercased())") } ?? String(localized: "Server: \(name)")
    }

    private func presentServerSwitcher() {
        Haptics.selection()
        let setup = ServerSetupViewController()
        setup.allowsCancel = true
        setup.onConnected = { [weak self] _ in
            if let scene = self?.view.window?.windowScene?.delegate as? SceneDelegate {
                scene.reconfigureRoot()
            }
        }
        let nav = UINavigationController(rootViewController: setup)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    // MARK: - Surprise Me

    func surprise(_ kind: SurpriseMe.Kind) {
        Haptics.selection()
        guard surpriseTask == nil else { return }
        surpriseTask = Task { [weak self] in
            guard let self else { return }
            defer { surpriseTask = nil }
            let pick: SurpriseMe.Target?
            do {
                pick = try await feed.surprise(kind)
            } catch let failure as SurpriseMe.LookupFailure {
                Haptics.error()
                presentSurpriseFailure(failure)
                return
            } catch {
                return
            }
            guard let pick else {
                Haptics.error()
                presentNothingToPick(kind)
                return
            }
            switch pick {
            case .movie(let ratingKey):
                navigationController?.pushViewController(MediaDetailViewController(api: api, ratingKey: ratingKey, mediaType: "movie"), animated: true)
            case .show(let ratingKey):
                navigationController?.pushViewController(ShowDetailViewController(api: api, showRatingKey: ratingKey), animated: true)
            }
        }
    }

    private func presentSurpriseFailure(_ failure: SurpriseMe.LookupFailure) {
        let alert = UIAlertController(title: SurpriseMe.lookupFailedTitle, message: failure.message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }

    private func presentNothingToPick(_ kind: SurpriseMe.Kind) {
        let alert = UIAlertController(title: SurpriseMe.nothingToPickTitle, message: SurpriseMe.nothingToPickMessage(for: kind), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }

    // MARK: - Loading

    /// Reads Home from the server, trying again while the server cannot be reached: Home that comes back from the background
    /// before its network does keeps the positions from before otherwise, and those are what the viewer then watches from.
    /// Content already on screen stays through a failed refresh, and only an empty Home shows the failure.
    private func loadData() {
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            for (index, wait) in RefreshRetry.waits.enumerated() {
                if index > 0 { try? await Task.sleep(for: wait) }
                guard !Task.isCancelled else { return }
                do {
                    try await feed.refresh()
                    WatchlistReleases.shared.noteOnServer(feed.fetchedItems)
                    missingNext = UpNextGaps.shared.entries(nextUp: feed.nextUpItems)
                    presentLoadedContent(animated: !isShowingSkeleton && dataSource.snapshot().numberOfItems > 0)
                    loadMissingNext(force: forceGaps)
                    forceGaps = false
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    MidgarLog.error("Home load failed: \(error.localizedDescription)", category: .networking)
                    guard feed.isEmpty || !RefreshRetry.isTransport(error) else {
                        MidgarLog.notice("Home tries again in \(wait)", category: .networking)
                        continue
                    }
                    endRefreshing()
                    showLoadError(error)
                    return
                }
            }
            endRefreshing()
        }
    }

    /// Keeps cached content on screen when a refresh fails; only an empty Home shows the error.
    private func showLoadError(_ error: Error) {
        guard feed.isEmpty else { return }
        if isShowingSkeleton {
            isShowingSkeleton = false
            dataSource.apply(NSDiffableDataSourceSnapshot<Section, Item>(), animatingDifferences: false)
        }
        let copy = HomeStateCopy.loadFailed(error)
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "wifi.exclamationmark")
        config.text = copy.title
        config.secondaryText = copy.message
        config.button = ThemeButton.primaryConfiguration(title: String(localized: "Retry"))
        config.buttonProperties.primaryAction = UIAction { [weak self] _ in
            guard let self else { return }
            contentUnavailableConfiguration = nil
            showSkeleton()
            loadData()
        }
        contentUnavailableConfiguration = config
    }

    private func loadWeek() {
        guard let store = StatsManager.shared.store else {
            if weekSummary != nil {
                weekSummary = nil
                if !isShowingSkeleton { rebuildSnapshot(animated: true) }
            }
            return
        }
        weekTask?.cancel()
        weekTask = Task { [weak self] in
            let summary = await store.homeWeekSummaryOrNil()
            guard !Task.isCancelled, let self, summary != weekSummary else { return }
            weekSummary = summary
            if !isShowingSkeleton && !feed.isEmpty {
                rebuildSnapshot(animated: true)
            }
        }
    }

    private func apply(container: PlexMediaContainer, animated: Bool) {
        feed.apply(container: container)
        presentLoadedContent(animated: animated)
    }

    private func presentLoadedContent(animated: Bool) {
        rebuildSnapshot(animated: animated)
        endRefreshing()
        warmLead()

        contentUnavailableConfiguration = feed.isEmpty ? Self.emptyHomeConfiguration() : nil
    }

    private func endRefreshing() {
        guard let refreshControl = collectionView.refreshControl, refreshControl.isRefreshing else { return }
        refreshControl.endRefreshing()
        Haptics.soft()
    }

    // MARK: - Interaction

    /// Instant Start for the title Home leads with, the one a viewer who opened the app to carry on is about to play: once
    /// each time Home appears, and only while it is the screen in front. A viewer still on Home a moment later is taken to
    /// be poised to press it, as one who rests on a card is; one who has just opened the app is taken to be from the start,
    /// since loading a stream takes a second or two (0.9 to 2.3 s on an iPad Pro M1 from a server in the house) and they
    /// press within about that.
    private func warmLead() {
        guard !hasWarmedLead, viewIfLoaded?.window != nil, presentedViewController == nil,
              let lead = feed.arrangement.hero ?? feed.arrangement.continueRail.first else { return }
        hasWarmedLead = true
        let api = api
        if InstantStart.opensTheApp() { InstantStart.warm(api: api, item: lead, intent: .poised) }
        leadRest.moved(onto: lead.id) { intent in InstantStart.warm(api: api, item: lead, intent: intent) }
    }

    private func warm(id: String, intent: PlayIntent) {
        guard let media = feed.item(id: id) else { return }
        InstantStart.warm(api: api, item: media, intent: intent)
    }

    /// What a tap or click on the card at `indexPath` plays, or nil when it opens something instead.
    private func playedByTap(at indexPath: IndexPath) -> PlexMetadata? {
        guard case .media(let id, let bucket) = dataSource.itemIdentifier(for: indexPath), let media = feed.item(id: id),
              HomeTapPolicy.action(for: media, in: bucket) == .play else { return nil }
        return media
    }

    /// A finger that is down on a card that plays is about to play it.
    override func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        guard let media = playedByTap(at: indexPath) else { return }
        InstantStart.warm(api: api, item: media, intent: .poised)
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }

        switch item {
        case .media(let id, let bucket):
            guard let media = feed.item(id: id) else { return }
            switch HomeTapPolicy.action(for: media, in: bucket) {
            case .play: play(id: id)
            case .openDetail: openDetail(id: id)
            }
        case .rate(let id):
            guard let ask = asks.first(where: { $0.id == id }) else { return }
            rate(ask, source: collectionView.cellForItem(at: indexPath) ?? collectionView)
        case .release(let id):
            guard let release = releases.first(where: { $0.id == id }) else { return }
            WatchlistReleaseActions.open(release, api: api, from: self)
        case .top(let id):
            guard let media = topTenItem(id) else { return }
            HomeMediaActions.openDetail(media, api: api, from: navigationController)
        case .missingNext(let id):
            guard let entry = missingNext.first(where: { $0.id == id }) else { return }
            navigationController?.pushViewController(ShowDetailViewController(api: api, showRatingKey: entry.showRatingKey, initialSeasonKey: entry.initialSeasonKey), animated: true)
        case .week:
            navigationController?.pushViewController(StatisticsViewController(api: api), animated: true)
        case .skeleton, .tonight, .nothingFits:
            break
        }
    }

    /// The Tonight I have row and its nothing-fits message hold their own buttons; the cell around them is not a target.
    override func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .tonight, .nothingFits: false
        default: true
        }
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let item = dataSource.itemIdentifier(for: indexPath) else { return nil }
        if case .rate(let id) = item, let ask = asks.first(where: { $0.id == id }) {
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
                guard let self else { return nil }
                return RateAskActions.menu(
                    for: ask,
                    api: api,
                    navigation: { [weak self] in self?.navigationController },
                    rate: { [weak self] in
                        guard let self else { return }
                        rate(ask, source: collectionView.cellForItem(at: indexPath) ?? collectionView)
                    }
                )
            })
        }
        if case .missingNext(let id) = item, let entry = missingNext.first(where: { $0.id == id }), SeerrAccount.shared.isConnected {
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
                guard let self else { return nil }
                return UIMenu(title: entry.showTitle, children: [
                    UIAction(title: SeerrCopy.request, image: UIImage(systemName: "plus.circle")) { [weak self] _ in
                        guard let self else { return }
                        SeerrRequestViewController.present(for: entry.showMetadata, api: api, isOnServer: true, from: self)
                    },
                ])
            })
        }
        if case .release(let id) = item, let release = releases.first(where: { $0.id == id }) {
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
                guard let self else { return nil }
                return WatchlistReleaseActions.menu(for: release, api: api, host: self)
            })
        }
        if case .top(let id) = item, let media = topTenItem(id) {
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
                guard let self else { return nil }
                return HomeMediaActions.contextMenu(
                    for: media,
                    api: api,
                    navigation: { [weak self] in self?.navigationController },
                    play: { [weak self] item in self?.play(item) },
                    didChange: { [weak self] in self?.loadData() }
                ).addingNewWindow(for: media)
            })
        }
        guard case .media(let id, let bucket) = item, let media = feed.item(id: id) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            guard let self else { return nil }
            return HomeMediaActions.contextMenu(
                for: media,
                in: bucket,
                api: api,
                navigation: { [weak self] in self?.navigationController },
                play: { [weak self] item in self?.play(id: item.id) },
                didChange: { [weak self] in self?.loadData() }
            ).addingNewWindow(for: media)
        })
    }

    private func media(at indexPath: IndexPath) -> PlexMetadata? {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .media(let id, _): feed.item(id: id)
        case .top(let id): topTenItem(id)
        default: nil
        }
    }

    // MARK: - Top 10 on Your Server

    private func topTenItem(_ id: String) -> PlexMetadata? {
        topTen.entries.first { $0.id == id }?.item
    }

    /// Ranks what the people on the server watched this week while the row is on Home; a board under a quarter of an hour old
    /// stands unless the viewer pulled to refresh or changed the libraries Home leaves out.
    private func loadTopTen(force: Bool) {
        guard HomeLayout.isOn(.topTen), let viewer = ServerTopTenStore.currentViewer() else { return }
        let excluded = LibraryVisibility.excluded
        topTenTask?.cancel()
        topTenTask = Task { [weak self, api] in
            let board = await ServerTopTenStore.shared.refresh(api: api, viewer: viewer, excluded: excluded, force: force)
            guard !Task.isCancelled, let self, board != topTen else { return }
            topTen = board
            if !isShowingSkeleton { rebuildSnapshot(animated: true) }
        }
    }

    // MARK: - Rate What You Watched

    private var visibleAsks: [RatingAsk] {
        asks.filter { !pendingRated.contains($0.id) }
    }

    private func loadAsks() {
        asksTask?.cancel()
        asksTask = Task { [weak self] in
            guard let self else { return }
            let loaded = await rateFeed.load()
            guard !Task.isCancelled else { return }
            adoptAsks(loaded)
        }
    }

    private func asksChanged() {
        adoptAsks(rateFeed.current())
    }

    private func adoptAsks(_ loaded: [RatingAsk]) {
        pendingRated = pendingRated.filter { key in loaded.contains { $0.id == key } }
        guard loaded != asks else { return }
        asks = loaded
        if !isShowingSkeleton { rebuildSnapshot(animated: true) }
    }

    private func rate(_ ask: RatingAsk, source: UIView) {
        RateAskActions.rate(ask, api: api, from: self, source: source) { [weak self] picked in
            guard let self else { return }
            if picked { pendingRated.insert(ask.id) } else { pendingRated.remove(ask.id) }
            if !isShowingSkeleton { rebuildSnapshot(animated: true) }
        }
    }

    // MARK: - Out Now on Your Watchlist

    /// Looks for new seasons and episodes of watchlisted shows while their row is on Home; a fresh look is reused unless the
    /// viewer pulled to refresh.
    private func loadReleases(force: Bool) {
        guard HomeLayout.isOn(.watchlistReleases), releasesTask == nil || force else { return }
        releasesTask?.cancel()
        releasesTask = Task { [weak self, api] in
            await WatchlistReleases.shared.refresh(api: api, force: force)
            self?.releasesTask = nil
        }
    }

    /// Looks for the next episode, aired but not on the server, of the shows the viewer is caught up on, once Home's own
    /// rows have said which shows the server has a next episode for.
    private func loadMissingNext(force: Bool) {
        guard HomeLayout.isOn(.upNext) else { return }
        let candidates = UpNextGaps.candidates(followed: FollowedShows.recentlyFinished(), nextUp: feed.nextUpItems)
        missingNextTask?.cancel()
        missingNextTask = Task { [api] in
            await UpNextGaps.shared.refresh(api: api, candidates: candidates, force: force)
        }
    }

    private func missingNextChanged() {
        let current = UpNextGaps.shared.entries(nextUp: feed.nextUpItems)
        guard current != missingNext else { return }
        missingNext = current
        if !isShowingSkeleton { rebuildSnapshot(animated: true) }
    }

    private func releasesChanged() {
        let current = WatchlistReleases.shared.releases()
        guard current != releases else { return }
        releases = current
        if !isShowingSkeleton { rebuildSnapshot(animated: true) }
    }

    private func showAllAsks() {
        navigationController?.pushViewController(RateWatchedViewController(api: api), animated: true)
    }

    private func showAll(_ bucket: HomeBucket) {
        let grid = HomeSectionGridViewController(
            api: api,
            title: feed.arrangement.title(for: bucket),
            bucket: bucket,
            items: feed.arrangement.items(for: bucket),
            onChange: { [weak self] in self?.loadData() }
        )
        grid.onAppear = { [weak self] in
            guard let self, serverState?.takeStale() == true else { return }
            loadData()
        }
        sectionGrid = grid
        navigationController?.pushViewController(grid, animated: true)
    }

    private func openDetail(id: String) {
        guard let media = feed.item(id: id) else { return }
        HomeMediaActions.openDetail(media, api: api, from: navigationController)
    }

    /// The title the Home hero offers to resume or start, for the demo tour's "Show me".
    /// Opens What to Watch on top of Home, as its bar button does.
    func openWhatToWatch() {
        guard !(navigationController?.topViewController is WhatToWatchViewController) else { return }
        navigationController?.pushViewController(WhatToWatchViewController(api: api), animated: true)
    }

    /// Opens Clips over Home, cut from what Home holds now and what was just added to the server. A clip's title plays, or
    /// its page opens, here once the feed has closed.
    func openClips() {
        guard presentedViewController == nil else { return }
        leadRest.moved(onto: nil)
        let feed = feed
        let clips = ClipsViewController(
            api: api,
            load: { await feed.clips() },
            onPlay: { [weak self] item, position in
                guard let self else { return }
                playerCoordinator = Theme.quickPlay(api: api, item: item, from: self, resumePosition: position)
            },
            onDetails: { [weak self] item in
                guard let self else { return }
                HomeMediaActions.openDetail(item, api: api, from: navigationController)
            },
            onClose: { [weak self] in
                Task { @MainActor in self?.clipsDidClose() }
            }
        )
        present(clips, animated: true)
    }

    /// Clips covers Home without taking it off the screen, so Home is never told it appeared again: its close counts the visit,
    /// reads a change the server announced meanwhile and warms the title Home leads with, as an appearance does. It runs once
    /// the presentation has ended, so a clip's title starting to play finds Home covered and warms nothing.
    private func clipsDidClose() {
        MidgarSignals.noteScreen("home")
        if serverState?.takeStale() == true {
            loadData()
            loadWeek()
        }
        hasWarmedLead = false
        warmLead()
    }

    func playHighlightedTitle() {
        guard let media = feed.arrangement.hero ?? feed.arrangement.continueRail.first else { return }
        play(id: media.id)
    }

    /// Names from the library on screen, show names first, for a search the demo tour can type.
    var sampleTitles: [String] {
        let arrangement = feed.arrangement
        let items = (arrangement.hero.map { [$0] } ?? []) + arrangement.continueRail + arrangement.upNext + arrangement.recent
        return items.map { $0.grandparentTitle ?? $0.title }
    }

    /// An episode or film on Home that is not downloaded yet, for the demo tour's download step.
    var downloadCandidate: PlexMetadata? {
        let arrangement = feed.arrangement
        let items = (arrangement.hero.map { [$0] } ?? []) + arrangement.upNext + arrangement.continueRail + arrangement.recent
        return items.first { HomeMediaRules.isDownloadable($0) && DownloadManager.shared.item(for: $0.id) == nil }
    }

    private func play(id: String) {
        guard let media = feed.item(id: id) else { return }
        play(media)
    }

    private func play(_ media: PlexMetadata) {
        guard HomeTapPolicy.playOrDetail(for: media) == .play else {
            HomeMediaActions.openDetail(media, api: api, from: navigationController)
            return
        }
        Haptics.light()
        playerCoordinator = Theme.quickPlay(api: api, item: media, from: self)
    }
}

extension HomeViewController: CommandHandling {
    func canPerform(_ command: AppCommand) -> Bool {
        switch command {
        case .refresh: return !isShowingSkeleton
        case .play: return feed.arrangement.hero ?? feed.arrangement.continueRail.first != nil
        default: return false
        }
    }

    func perform(_ command: AppCommand) {
        switch command {
        case .refresh:
            loadData()
            loadWeek()
        case .play: playHighlightedTitle()
        default: break
        }
    }

    /// Space resumes what the Home hero offers, named in the menu bar.
    func title(for command: AppCommand) -> String? {
        guard command == .play, let item = feed.arrangement.hero ?? feed.arrangement.continueRail.first else { return nil }
        return String(localized: "\(feed.heroModel(for: item).actionTitle) \u{201C}\(item.grandparentTitle ?? item.title)\u{201D}")
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
