import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarCore
import os
@preconcurrency import UIKit

final class HomeViewController: CardCollectionViewController {
    enum Section: Hashable {
        case skeleton, stage, invitations, tonight, nothingFits, clipMarks, continueWatching, upNext, serverInvite, week, recentlyAdded, watchlistReleases, rateWatched, topTen
    }

    enum Item: Hashable {
        case stage
        case media(String, HomeBucket)
        case rate(String)
        case release(String)
        case top(String)
        case missingNext(String)
        case invitation(String)
        case clipMark(String)
        case week
        case skeleton
        case tonight
        case nothingFits
        case serverInvite(ServerInvite)
    }

    let api: APIClient
    let feed: HomeFeed
    private var loadTask: Task<Void, Never>?
    var serverState: ServerStateFollower?
    private var weekTask: Task<Void, Never>?
    var invitations: [TogetherGroup] = []
    var invitationsTask: Task<Void, Never>?
    private lazy var companionWatch = CompanionWatch { [weak self] in
        guard let self, !isShowingSkeleton else { return }
        rebuildSnapshot(animated: true) { _ in false }
    }
    var surpriseTask: Task<Void, Never>?
    let surpriseMenuItem = UIBarButtonItem()
    let serverMenuItem = UIBarButtonItem()
    lazy var whatToWatchItem: UIBarButtonItem = {
        let item = UIBarButtonItem(image: UIImage(systemName: "wand.and.stars"), primaryAction: UIAction { [weak self] _ in
            guard let self else { return }
            self.openWhatToWatch()
        })
        item.title = WatchCopy.title
        item.accessibilityLabel = WatchCopy.title
        item.accessibilityIdentifier = "home.whatToWatch"
        VerticalBar.rank(item, .keep)
        return item
    }()
    lazy var sidebarItem: UIBarButtonItem? = (tabBarController as? TabBarController)?.homeSidebar.barButtonItem(identifier: "home.sidebar")
    lazy var clipsItem: UIBarButtonItem = {
        let item = VerticalBar.item(title: ClipsCopy.title, symbol: "play.rectangle.on.rectangle") { [weak self] in
            self?.openClips()
        }
        item.accessibilityIdentifier = "home.bar.clips"
        return item
    }()
    lazy var resumeItem: UIBarButtonItem = {
        let item = VerticalBar.item(title: String(localized: "Resume"), symbol: "play.fill") { [weak self] in
            self?.playHighlightedTitle()
        }
        VerticalBar.rank(item, .keep)
        return item
    }()
    var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var coverWatch: CoverWatch?
    private var preloaded: PlexMediaContainer?
    private var visibilityObserver: UUID?
    var weekSummary: HomeWeekSummary?
    var isShowingSkeleton = false
    private var skipNextAppearanceLoad = false
    var playerCoordinator: PlayerCoordinator?
    private var playback: PlaybackFollower?
    private var pointerRest: PointerRest?
    let leadRest = RestWatch { InstantStart.cool($0) }
    /// Whether the title Home leads with has been made ready since Home last appeared (`warmLead`).
    var hasWarmedLead = false
    private lazy var mediaDrag = MediaDragSource { [weak self] indexPath in self?.media(at: indexPath) }
    weak var sectionGrid: HomeSectionGridViewController?
    let stageBackdrop = HomeStageBackdrop()
    let homeTitle = UILabel()
    var stageGeometry = HomeStageGeometry(window: .zero)
    var stageBar: CGFloat = 0
    var stageTop: CGFloat = 0
    /// The title the viewer turned the stage to.
    var stageRest: String?
    private var sideSafeArea = SideSafeAreaWatch()
    lazy var rateFeed = RatingAsksFeed(api: api)
    var asks: [RatingAsk] = []
    var pendingRated = Set<String>()
    var asksTask: Task<Void, Never>?
    private var ledgerObserver: UUID?
    private var layoutObserver: UUID?
    private var budgetObserver: UUID?
    var releases: [WatchlistRelease] = []
    private var releasesObserver: UUID?
    var releasesTask: Task<Void, Never>?
    var missingNext: [MissingNext] = []
    private var missingNextObserver: UUID?
    private var clipMarksObserver: UUID?
    var topTen = ServerTopTen.Board.empty
    var topTenTask: Task<Void, Never>?
    /// Shows or hides What to Watch when Midgar learns whether model calls are made where the device connects from.
    nonisolated(unsafe) private var regionObserver: NSObjectProtocol?
    var missingNextTask: Task<Void, Never>?
    /// A pull to refresh also looks again for the next episodes the server lacks, once Home has reloaded.
    private var forceGaps = false

    init(api: APIClient, preloaded: PlexMediaContainer? = nil) {
        self.api = api
        self.feed = HomeFeed(api: api)
        feed.onRows = { WidgetShelfKeeper.shared.homeChanged($0) }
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
        if let clipMarksObserver {
            Task { @MainActor in ClipMarks.shared.removeObserver(clipMarksObserver) }
        }
        asksTask?.cancel()
        invitationsTask?.cancel()
        releasesTask?.cancel()
        missingNextTask?.cancel()
        topTenTask?.cancel()
    }

    /// White over the stage, which is dark in either appearance; the page's own colour once the rows are under it.
    override var preferredStatusBarStyle: UIStatusBarStyle { homeTitle.alpha < 0.5 ? .lightContent : .default }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Home", comment: "Navigation title of the Home tab")
        navigationController?.navigationBar.prefersLargeTitles = true
        view.backgroundColor = Theme.Color.canvas
        installStage()
        collectionView.allowsKeyboardFocus()
        collectionView.dragDelegate = mediaDrag
        pointerRest = PointerRest(on: collectionView, api: api) { [weak self] in self?.playedByTap(at: $0) }
        collectionView.showsVerticalScrollIndicator = false
        configureNavButtons()
        configureDataSource()
        coverWatch = .redrawing { [weak self] in self?.dataSource }
        _ = companionWatch
        collectionView.collectionViewLayout = createLayout()

        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in
            self?.forceGaps = true
            self?.loadData()
            self?.loadWeek()
            self?.loadReleases(force: true)
            self?.loadTopTen(force: true)
            ClipMarks.shared.refresh()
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
        clipMarksObserver = ClipMarks.shared.addObserver { [weak self] in
            self?.clipMarksChanged()
        }
        ledgerObserver = FinishedTitlesLedger.shared.addObserver { [weak self] in
            self?.asksChanged()
        }
        regionObserver = NotificationCenter.default.addObserver(forName: MidgarModelRegion.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.configureNavButtons() }
        }
        asks = rateFeed.current()
        followServerState()
        followPlayback()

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
        let asksServer = playback?.settle() != false
        if skipNextAppearanceLoad {
            skipNextAppearanceLoad = false
        } else if asksServer {
            loadData()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("home")
        warmLead()
        watchInvitations()
        (tabBarController as? TabBarController)?.homeSidebar.peekWhenDue()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        loadTask?.cancel()
        invitationsTask?.cancel()
        leadRest.moved(onto: nil)
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        if sideSafeArea.moved(in: view) { collectionView.collectionViewLayout.invalidateLayout() }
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

    /// Continue Watching and Up Next move on past what the viewer just watched before the player has left the screen, and the
    /// server is read again once it has heard of it.
    private func followPlayback() {
        playback = PlaybackFollower(isOnScreen: { [weak self] in
            self?.isUncovered ?? false
        }, catchUp: { [weak self] news in
            guard let self, !news.titles.isEmpty, !isShowingSkeleton, !feed.isEmpty else { return }
            feed.apply(left: news.titles)
            presentLoadedContent(animated: false)
        })
    }

    /// Home is in the window and not under Clips, which leaves it there while covering it whole.
    private var isUncovered: Bool {
        viewIfLoaded?.window != nil && !(presentedViewController is ClipsViewController)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        measureStage()
    }

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        stageScrolled()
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
        leadChanged()
        loadWeek()
        loadTopTen(force: false)
    }

    /// A new Tonight I have budget re-sorts what is already loaded, and the title Home now leads with is made ready to play.
    /// The cards that stay show the same titles as before, so only the row of times and the nothing-fits message are drawn
    /// again: redrawing every card on screen held an iPhone XS for 58 ms at each tap.
    private func budgetChanged() {
        guard !isShowingSkeleton else { return }
        feed.reapplyLibraryVisibility()
        rebuildSnapshot(animated: true) { $0 == .stage || $0 == .tonight || $0 == .nothingFits }
        contentUnavailableConfiguration = feed.isEmpty ? Self.emptyHomeConfiguration() : nil
        sectionGrid.map { $0.update(items: feed.arrangement.items(for: $0.bucket)) }
        hasWarmedLead = false
        warmLead()
        leadChanged()
    }

    // MARK: - Content

    func showSkeleton() {
        isShowingSkeleton = true
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.skeleton])
        snapshot.appendItems([.skeleton], toSection: .skeleton)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// Puts the invitation to Crucible Server below what the viewer came for, Continue Watching and Up Next, and above
    /// the rows they browse; once placed there is none left to place.
    private static func place(_ invite: inout ServerInvite?, in snapshot: inout NSDiffableDataSourceSnapshot<Section, Item>) {
        guard let due = invite else { return }
        snapshot.appendSections([.serverInvite])
        snapshot.appendItems([.serverInvite(due)], toSection: .serverInvite)
        invite = nil
    }

    /// Rebuilds Home from the arrangement. Every item still on screen is drawn again unless `redraws` names the ones whose
    /// content changed.
    func rebuildSnapshot(animated: Bool, redraws: ((Item) -> Bool)? = nil) {
        let layout = feed.arrangement
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        if !feed.stage.pages.isEmpty {
            snapshot.appendSections([.stage])
            snapshot.appendItems([.stage], toSection: .stage)
        }
        if layout.hasContent, !invitations.isEmpty {
            snapshot.appendSections([.invitations])
            snapshot.appendItems(invitations.map { .invitation($0.id) }, toSection: .invitations)
        }
        if layout.hasContent {
            snapshot.appendSections([.tonight])
            snapshot.appendItems([.tonight], toSection: .tonight)
        }
        if layout.nothingFits {
            snapshot.appendSections([.nothingFits])
            snapshot.appendItems([.nothingFits], toSection: .nothingFits)
        }
        let marked = ClipMarks.shared.waiting
        if layout.hasContent, !marked.isEmpty {
            snapshot.appendSections([.clipMarks])
            snapshot.appendItems(marked.map { .clipMark($0.id) }, toSection: .clipMarks)
        }
        var invite = layout.hasContent ? ServerInvite.current(.home) : nil
        for row in HomeLayout.visibleRows() {
            if row != .continueWatching, row != .upNext { Self.place(&invite, in: &snapshot) }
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
        Self.place(&invite, in: &snapshot)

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
        refreshBackdrop()
    }

    private func refreshSectionGrid() {
        guard let sectionGrid else { return }
        sectionGrid.update(items: feed.arrangement.items(for: sectionGrid.bucket))
    }

    // MARK: - Loading

    /// Reads Home from the server, trying again while the server cannot be reached: Home that comes back from the background
    /// before its network does keeps the positions from before otherwise, and those are what the viewer then watches from.
    /// Content already on screen stays through a failed refresh, and only an empty Home shows the failure.
    func loadData() {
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

    func loadWeek() {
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

    func apply(container: PlexMediaContainer, animated: Bool) {
        feed.apply(container: container)
        presentLoadedContent(animated: animated)
    }

    private func presentLoadedContent(animated: Bool) {
        rebuildSnapshot(animated: animated)
        endRefreshing()
        warmLead()
        leadChanged()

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
    func warmLead() {
        guard !hasWarmedLead, viewIfLoaded?.window != nil, presentedViewController == nil,
              let lead = feed.arrangement.hero ?? feed.arrangement.continueRail.first else { return }
        hasWarmedLead = true
        let api = api
        if InstantStart.opensTheApp() { InstantStart.warm(api: api, item: lead, intent: .poised) }
        leadRest.moved(onto: lead.id) { intent in InstantStart.warm(api: api, item: lead, intent: intent) }
    }

    func warm(id: String, intent: PlayIntent) {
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
        case .clipMark(let id):
            openClipMark(id)
        case .week:
            navigationController?.pushViewController(StatisticsViewController(api: api, entry: .homeWeek), animated: true)
        case .invitation(let id): join(id)
        case .stage:
            stagedID.map(openDetail(id:))
        case .skeleton, .tonight, .nothingFits, .serverInvite:
            break
        }
    }

    /// The Tonight I have row and its nothing-fits message hold their own buttons; the cell around them is not a target.
    override func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .tonight, .nothingFits, .serverInvite: false
        default: true
        }
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let item = dataSource.itemIdentifier(for: indexPath) else { return nil }
        if case .clipMark(let id) = item {
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.clipMarkMenu(id) })
        }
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
                    play: { [weak self] item, fromBeginning in self?.play(item, fromBeginning: fromBeginning) },
                    didChange: { [weak self] in self?.loadData() }
                ).addingNewWindow(for: media)
            })
        }
        guard case .media(let id, let bucket) = item, let media = feed.item(id: id) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.cardMenu(for: media, in: bucket) })
    }

    func cardMenu(for media: PlexMetadata, in bucket: HomeBucket) -> UIMenu {
        HomeMediaActions.contextMenu(
            for: media,
            in: bucket,
            api: api,
            navigation: { [weak self] in self?.navigationController },
            play: { [weak self] item, fromBeginning in self?.play(item, fromBeginning: fromBeginning) },
            didChange: { [weak self] in self?.loadData() }
        ).addingNewWindow(for: media)
    }

    func media(at indexPath: IndexPath) -> PlexMetadata? {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .stage: stagedID.flatMap { feed.item(id: $0) }
        case .media(let id, _): feed.item(id: id)
        case .top(let id): topTenItem(id)
        default: nil
        }
    }
}
