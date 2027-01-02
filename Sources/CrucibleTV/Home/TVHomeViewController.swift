import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarCore
import UIKit

/// The cinematic Home: a full-screen backdrop and a hero block that follow the focused card, then
/// Continue Watching, Up Next, the This Week tile and Recently Added. The hero is information only
/// (it never takes focus), so every card, including the one the hero starts on, lives in its rail.
/// Content comes from the shared `HomeFeed`; the launch payload paints the first frame and every
/// later appearance refreshes it, keeping what is on screen when a refresh fails.
final class TVHomeViewController: TVScreenViewController {
    private let focusWatch = TVInstantStart.focusWatch()
    final class LayoutSource {
        weak var screen: TVHomeViewController?
    }

    let env: TVAppEnvironment
    let feed: HomeFeed
    lazy var actions = TVHomeActions(env: env) { [weak self] in
        self?.reload()
    }

    let backdrop = TVStageBackdrop()
    private let homeCollectionView: TVHomeCollectionView
    let skeleton = UIStackView()
    var dataSource: UICollectionViewDiffableDataSource<TVHomeSection, TVHomeItem>!

    private lazy var loadSlot = makeTaskSlot()
    var serverState: ServerStateFollower?
    private lazy var weekSlot = makeTaskSlot()
    lazy var surpriseSlot = makeTaskSlot()
    var currentHero: TVHeroInfo?
    var weekSummary: HomeWeekSummary?
    var invitations: [TogetherGroup] = []
    var invitationsTask: Task<Void, Never>?
    private var visibilityObserver: UUID?
    private var layoutObserver: UUID?
    private var budgetObserver: UUID?
    /// Where focus goes once a new budget has redrawn Home: the Tonight I have chip, which may now sit on another shelf.
    weak var pendingFocus: UIView?
    private var ledgerObserver: UUID?
    lazy var rateFeed = RatingAsksFeed(api: env.api)
    lazy var asksSlot = makeTaskSlot()
    var asks: [RatingAsk] = []
    var pendingRated = Set<String>()
    var releases: [WatchlistRelease] = []
    private var releasesObserver: UUID?
    lazy var releasesSlot = makeTaskSlot()
    var missingNext: [MissingNext] = []
    private var missingNextObserver: UUID?
    /// Shows or hides the What to Watch tile when Midgar learns whether model calls are made where the device connects from.
    nonisolated(unsafe) private var regionObserver: NSObjectProtocol?
    lazy var missingNextSlot = makeTaskSlot()
    var topTen = ServerTopTen.Board.empty
    lazy var topTenSlot = makeTaskSlot()
    private var skipNextAppearanceLoad = true
    /// How much of what the viewer watched on this Apple TV Home has drawn.
    private var playbackBookmark = PlaybackBookmark()
    private var hasAwaitedFirstSync = false
    weak var seeAll: TVHomeSeeAllViewController?

    init(env: TVAppEnvironment) {
        self.env = env
        feed = HomeFeed(api: env.api)
        let source = LayoutSource()
        let layout = Self.makeLayout(source)
        homeCollectionView = TVHomeCollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(layout: layout, collectionView: homeCollectionView)
        source.screen = self
        title = String(localized: "Home")
        feed.onRows = { if !DemoMode.shared.isActive { OutsideTitles.shared.homeChanged($0) } }
        feed.apply(container: env.hubs)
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
        if let layoutObserver {
            Task { @MainActor in HomeLayout.removeObserver(layoutObserver) }
        }
        if let budgetObserver {
            Task { @MainActor in TonightBudgetStore.removeObserver(budgetObserver) }
        }
        if let ledgerObserver {
            Task { @MainActor in FinishedTitlesLedger.shared.removeObserver(ledgerObserver) }
        }
        if let releasesObserver {
            Task { @MainActor in WatchlistReleases.shared.removeObserver(releasesObserver) }
        }
        if let missingNextObserver {
            Task { @MainActor in UpNextGaps.shared.removeObserver(missingNextObserver) }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureDataSource()
        softenTopEdge()
        visibilityObserver = LibraryVisibility.addObserver { [weak self] in
            self?.libraryVisibilityChanged()
        }
        layoutObserver = HomeLayout.addObserver { [weak self] in
            self?.libraryVisibilityChanged()
        }
        budgetObserver = TonightBudgetStore.addObserver { [weak self] in
            self?.budgetChanged()
        }
        ledgerObserver = FinishedTitlesLedger.shared.addObserver { [weak self] in
            guard let self else { return }
            adoptAsks(rateFeed.current())
        }
        asks = rateFeed.current()
        releasesObserver = WatchlistReleases.shared.addObserver { [weak self] in
            self?.releasesChanged()
        }
        releases = WatchlistReleases.shared.releases()
        topTen = ServerTopTenStore.currentViewer().map { ServerTopTenStore.shared.board(viewer: $0, excluded: LibraryVisibility.excluded) } ?? .empty
        missingNextObserver = UpNextGaps.shared.addObserver { [weak self] in
            self?.missingNextChanged()
        }
        regionObserver = NotificationCenter.default.addObserver(forName: MidgarModelRegion.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.applySnapshot(animated: true) }
        }
        render(animated: false)
        followServerState()
    }

    /// Anything that moves Continue Watching, Up Next or Recently Added, on this Apple TV or another device, reloads Home while
    /// it or its See All grid is on screen; otherwise Home reloads when it next appears, as it always does.
    private func followServerState() {
        serverState = ServerStateFollower(isOnScreen: { [weak self] in
            guard let self else { return false }
            return viewIfLoaded?.window != nil || seeAll?.viewIfLoaded?.window != nil
        }, refresh: { [weak self] in
            self?.reload()
            self?.loadWeek()
        })
    }

    override func installViews() {
        super.installViews()
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(backdrop, at: 0)
        skeleton.axis = .vertical
        skeleton.alignment = .fill
        skeleton.spacing = TVMetrics.sectionSpacing
        skeleton.isHidden = true
        skeleton.addArrangedSubview(TVSkeletonShelfView(style: .landscape, count: TVCardStyle.stillColumns))
        skeleton.addArrangedSubview(TVSkeletonShelfView(style: .landscape, count: TVCardStyle.stillColumns))
        skeleton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(skeleton)
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            skeleton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: TVMetrics.topInset + 20),
            skeleton.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            skeleton.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let hero = dataSource.indexPath(for: .hero), let frame = collectionView.layoutAttributesForItem(at: hero)?.frame else { return }
        backdrop.heroFoot = frame.maxY + collectionView.adjustedContentInset.top - 12
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        loadWeek()
        loadAsks()
        loadReleases()
        loadTopTen()
        _ = serverState?.takeStale()
        let news = playbackBookmark.take()
        if !news.isEmpty { catchUp(with: news) }
        if skipNextAppearanceLoad {
            skipNextAppearanceLoad = false
        } else if news.isEmpty || !news.awaitsServer() {
            reload()
        }
    }

    /// Moves Continue Watching and Up Next on past what the viewer just watched, and with them the cursor when it was on the
    /// card they started from: that card is now the show's next episode, wherever it stands. The server is read again once it
    /// has heard of it.
    private func catchUp(with news: PlaybackBookmark.News) {
        let startedHere = news.landing.map { wasOnCard(of: $0) } ?? false
        feed.apply(left: news.titles)
        render(animated: false)
        guard startedHere, let left = news.landing, let place = feed.place(of: left) else { return }
        MidgarLog.notice("Back from the player: Home's cursor to \(place.id), left \(left.ratingKey) finished=\(left.finished)", category: .playback)
        landFocus(on: TVHomeItem.card(place.id, place.bucket))
    }

    /// Whether focus was last on the card, in Continue Watching or Up Next, that stands for `left`.
    private func wasOnCard(of left: LeftTitle) -> Bool {
        guard case .card(let id, let bucket)? = focusMemory.identifier?.base as? TVHomeItem, bucket != .recentlyAdded,
              let media = feed.item(id: id) else { return false }
        return HomeBuckets.stands(media, for: left)
    }

    /// The first rail sits under the hero without scrolling (`TVHomeCollectionView`); any other is scrolled to.
    override func reveal(_ path: IndexPath) {
        homeCollectionView.holdsHeroInPlace = path.section == firstRailSectionIndex
        guard homeCollectionView.holdsHeroInPlace else {
            super.reveal(path)
            return
        }
        homeCollectionView.bringHeroBack()
        collectionView.layoutIfNeeded()
        revealInShelf(path)
    }

    override func initialFocusIndexPath() -> IndexPath? {
        let snapshot = dataSource.snapshot()
        for section in [TVHomeSection.invitations, .nothingFits, .continueWatching, .upNext, .recentlyAdded, .watchlistReleases, .rateWatched, .topTen] {
            guard let sectionIndex = snapshot.indexOfSection(section),
                  !snapshot.itemIdentifiers(inSection: section).isEmpty else { continue }
            return IndexPath(item: 0, section: sectionIndex)
        }
        return nil
    }

    override func playFocused(at indexPath: IndexPath) -> Bool {
        if let media = topTenItem(at: indexPath) {
            actions.playPause(media, from: self)
            return true
        }
        guard let target = cardTarget(at: indexPath) else { return false }
        actions.playPause(target.media, from: self)
        return true
    }

    /// Content that scrolls up under the tab bar fades out instead of being cut off by it.
    private func softenTopEdge() {
        guard #available(tvOS 26.0, *) else { return }
        collectionView.topEdgeEffect.isHidden = false
        collectionView.topEdgeEffect.style = .soft
    }

    private func configureDataSource() {
        let hero = TVHeroCell.registration { [weak self] info in
            info.overrideUserInterfaceStyle = .dark
            info.configure(self?.currentHero)
        }
        let landscape = TVLandscapeCell.registration()
        let poster = TVPosterCell.registration()
        let topTenCell = TVTopTenCell.registration()
        let weekTile = TVHostCell.registration { [weak self] (_: TVHomeItem) -> UIView in
            self?.makeWeekTile() ?? UIView()
        }
        let invitationTile = TVHostCell.registration { [weak self] (item: TVHomeItem) -> UIView in
            self?.makeInvitationTile(for: item) ?? UIView()
        }
        let surpriseTile = TVHostCell.registration { [weak self] (_: TVHomeItem) -> UIView in
            self?.makeSurpriseTile() ?? UIView()
        }
        let clipsTile = TVHostCell.registration { [weak self] (_: TVHomeItem) -> UIView in
            self?.makeClipsTile() ?? UIView()
        }
        let whatToWatchTile = TVHostCell.registration { [weak self] (_: TVHomeItem) -> UIView in
            self?.makeWhatToWatchTile() ?? UIView()
        }
        let showEverythingTile = TVHostCell.registration { [weak self] (_: TVHomeItem) -> UIView in
            self?.makeShowEverythingTile() ?? UIView()
        }
        let header = TVSectionHeaderView.registration { [weak self] indexPath in
            self?.sectionHeader(at: indexPath)
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            let cell: UICollectionViewCell
            switch item {
            case .hero:
                cell = collectionView.dequeueConfiguredReusableCell(using: hero, for: indexPath, item: 0)
            case .card(let id, let bucket):
                let data = self?.feed.item(id: id).map { TVHomeContent.card(for: $0, bucket: bucket) }
                    ?? TVCardItem(id: id, title: "")
                if bucket == .recentlyAdded {
                    cell = collectionView.dequeueConfiguredReusableCell(using: poster, for: indexPath, item: data)
                } else {
                    cell = collectionView.dequeueConfiguredReusableCell(using: landscape, for: indexPath, item: data)
                }
                cell.accessibilityIdentifier = "home.card.\(bucket.rawValue).\(id)"
            case .rate(let id):
                let data = self?.asks.first { $0.id == id }.map { TVHomeContent.card(for: $0) } ?? TVCardItem(id: id, title: "")
                cell = collectionView.dequeueConfiguredReusableCell(using: poster, for: indexPath, item: data)
                cell.accessibilityIdentifier = "home.rate.\(id)"
            case .missingNext(let id):
                let data = self?.missingNext.first { $0.id == id }.map { TVHomeContent.card(for: $0) } ?? TVCardItem(id: id, title: "")
                cell = collectionView.dequeueConfiguredReusableCell(using: landscape, for: indexPath, item: data)
                cell.accessibilityIdentifier = "home.missingNext.\(id)"
            case .release(let id):
                let release = self?.releases.first { $0.id == id }
                let data = release.map { TVHomeContent.card(for: $0) } ?? TVCardItem(id: id, title: "")
                cell = collectionView.dequeueConfiguredReusableCell(using: poster, for: indexPath, item: data)
                cell.accessibilityIdentifier = "home.release.\(release?.discoverKey ?? id)"
            case .top(let id):
                let entry = self?.topTen.entries.first { $0.id == id }
                let data = entry.flatMap { entry in entry.item.map { TVHomeContent.topTen(entry, item: $0) } }
                    ?? TVTopTenCard(rank: 0, card: TVCardItem(id: id, title: ""), spokenLabel: "")
                cell = collectionView.dequeueConfiguredReusableCell(using: topTenCell, for: indexPath, item: data)
                cell.accessibilityIdentifier = "home.top10.\(entry?.rank ?? 0)"
            case .invitation:
                cell = collectionView.dequeueConfiguredReusableCell(using: invitationTile, for: indexPath, item: item)
            case .week:
                cell = collectionView.dequeueConfiguredReusableCell(using: weekTile, for: indexPath, item: item)
            case .clips:
                cell = collectionView.dequeueConfiguredReusableCell(using: clipsTile, for: indexPath, item: item)
            case .whatToWatch:
                cell = collectionView.dequeueConfiguredReusableCell(using: whatToWatchTile, for: indexPath, item: item)
            case .surprise:
                cell = collectionView.dequeueConfiguredReusableCell(using: surpriseTile, for: indexPath, item: item)
            case .showEverything:
                cell = collectionView.dequeueConfiguredReusableCell(using: showEverythingTile, for: indexPath, item: item)
            }
            return cell
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
        adopt(dataSource)
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        if let pendingFocus { return [pendingFocus] }
        return super.preferredFocusEnvironments
    }

    /// Rebuilds the shelves from the arrangement; `redrawingCards` draws every card still on screen again, for content that
    /// may have changed under it.
    func applySnapshot(animated: Bool, redrawingCards: Bool = true) {
        let arrangement = feed.arrangement
        var snapshot = NSDiffableDataSourceSnapshot<TVHomeSection, TVHomeItem>()
        if arrangement.hero != nil || arrangement.nothingFits {
            snapshot.appendSections([.hero])
            snapshot.appendItems([.hero], toSection: .hero)
        }
        if arrangement.hasContent, !invitations.isEmpty {
            snapshot.appendSections([.invitations])
            snapshot.appendItems(invitations.map { .invitation($0.id) }, toSection: .invitations)
        }
        if arrangement.nothingFits {
            snapshot.appendSections([.nothingFits])
            snapshot.appendItems([.showEverything], toSection: .nothingFits)
        }
        for row in HomeLayout.visibleRows() {
            switch row {
            case .continueWatching, .upNext:
                let section: TVHomeSection = row == .continueWatching ? .continueWatching : .upNext
                guard let bucket = section.bucket else { continue }
                let items = arrangement.shelf(for: bucket).map { TVHomeItem.card($0.id, bucket) }
                    + (section == .upNext && !arrangement.isEmpty ? missingNext.map { TVHomeItem.missingNext($0.id) } : [])
                guard !items.isEmpty else { continue }
                snapshot.appendSections([section])
                snapshot.appendItems(items, toSection: section)
            case .thisWeek where arrangement.showsWeekCard(hasWeekActivity: weekSummary?.isEmpty == false):
                snapshot.appendSections([.week])
                snapshot.appendItems([.week], toSection: .week)
            case .recentlyAdded where !arrangement.recent.isEmpty:
                snapshot.appendSections([.recentlyAdded])
                snapshot.appendItems(arrangement.recent.map { .card($0.id, .recentlyAdded) } + recentTiles, toSection: .recentlyAdded)
            case .watchlistReleases where arrangement.hasContent && !releases.isEmpty:
                snapshot.appendSections([.watchlistReleases])
                snapshot.appendItems(releases.map { .release($0.id) }, toSection: .watchlistReleases)
            case .rateWatched where arrangement.hasContent && !visibleAsks.isEmpty:
                snapshot.appendSections([.rateWatched])
                snapshot.appendItems(visibleAsks.map { .rate($0.id) }, toSection: .rateWatched)
            case .topTen where arrangement.hasContent && topTen.isShown:
                snapshot.appendSections([.topTen])
                snapshot.appendItems(topTen.entries.map { .top($0.id) }, toSection: .topTen)
            default:
                break
            }
        }
        if redrawingCards {
            dataSource.applyReconfiguringExisting(snapshot, animated: animated)
        } else {
            dataSource.apply(snapshot, animatingDifferences: animated && TVMotion.animationsEnabled)
        }
        refreshHeaders()
    }

    private var firstRailSectionIndex: Int? {
        dataSource.snapshot().sectionIdentifiers.firstIndex { $0 != .hero }
    }

    func cardTarget(at indexPath: IndexPath) -> (media: PlexMetadata, bucket: HomeBucket)? {
        guard case .card(let id, let bucket)? = dataSource.itemIdentifier(for: indexPath),
              let media = feed.item(id: id) else { return nil }
        return (media, bucket)
    }

    override func coversChanged() {
        super.coversChanged()
        guard !feed.isEmpty, dataSource.snapshot().indexOfSection(.hero) != nil else { return }
        syncHero(animated: true)
    }

    /// Paints the feed: the grid and hero when there is content, the empty state otherwise.
    func render(animated: Bool, redrawingCards: Bool = true) {
        guard !feed.isEmpty else {
            showEmpty()
            return
        }
        skeleton.isHidden = true
        backdrop.hasHero = true
        let wasHidden = isShowingState || collectionView.isHidden
        applySnapshot(animated: animated && !wasHidden, redrawingCards: redrawingCards)
        if wasHidden { showContent() }
        syncHero(animated: false)
        seeAll?.update(items: feed.arrangement.shelf(for: seeAll?.bucket ?? .upNext))
        warmLead()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("home")
        warmLead()
        watchInvitations()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        invitationsTask?.cancel()
    }

    /// Instant Start for the first Continue Watching card, when the app has just been opened and a click on it plays.
    private func warmLead() {
        guard viewIfLoaded?.window != nil, presentedViewController == nil,
              let media = feed.arrangement.shelf(for: .continueWatching).first,
              HomeTapPolicy.action(for: media, in: .continueWatching) == .play else { return }
        TVInstantStart.warmOnOpening(env, request: TVPlaybackRequest(item: media))
    }

    /// Reads Home from the server, trying again while the server cannot be reached: a Home that comes back from sleep before
    /// its network does keeps the positions from before the sleep otherwise, and those are what the viewer then watches from.
    /// A refresh that keeps failing leaves the content already on screen, and only an empty Home shows the failure.
    func reload() {
        loadSlot.run { [weak self] in
            for (index, wait) in RefreshRetry.waits.enumerated() {
                if index > 0 { try? await Task.sleep(for: wait) }
                guard let self, !Task.isCancelled else { return }
                do {
                    try await feed.refresh()
                    WatchlistReleases.shared.noteOnServer(feed.fetchedItems)
                    missingNext = UpNextGaps.shared.entries(nextUp: feed.nextUpItems)
                    render(animated: true)
                    loadMissingNext()
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    MidgarLog.error("Home load failed: \(error.localizedDescription)", category: .networking)
                    guard !feed.isEmpty else {
                        showLoadError(error)
                        return
                    }
                    if collectionView.isHidden { render(animated: false) }
                    guard RefreshRetry.isTransport(error) else { return }
                    MidgarLog.notice("Home tries again in \(wait) after \(error.localizedDescription)", category: .networking)
                }
            }
        }
    }

    private func loadWeek() {
        guard let store = StatsManager.shared.store else {
            if weekSummary != nil {
                weekSummary = nil
                if !collectionView.isHidden { applySnapshot(animated: true) }
            }
            return
        }
        weekSlot.run { [weak self] in
            var summary = await store.homeWeekSummaryOrNil()
            if let self, !hasAwaitedFirstSync {
                hasAwaitedFirstSync = true
                if summary?.isEmpty != false {
                    await StatsManager.shared.refreshNow()
                    summary = await store.homeWeekSummaryOrNil()
                }
            }
            guard !Task.isCancelled, let self, summary != weekSummary else { return }
            weekSummary = summary
            if !collectionView.isHidden { applySnapshot(animated: true) }
        }
    }

    private func libraryVisibilityChanged() {
        feed.reapplyLibraryVisibility()
        asks = rateFeed.current()
        render(animated: true)
        loadWeek()
        loadReleases()
        loadTopTen()
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if let ask = ask(at: indexPath) {
            actions.rate(ask, from: self) { [weak self] picked in self?.markPicked(ask, picked) }
            return
        }
        if let release = release(at: indexPath) {
            TVSeerrRequestViewController.open(release.asMetadata, env: env, isOnServer: false, from: self)
            return
        }
        if let media = topTenItem(at: indexPath) {
            actions.openDetail(media, from: self)
            return
        }
        if case .missingNext(let id)? = dataSource.itemIdentifier(for: indexPath), let entry = missingNext.first(where: { $0.id == id }) {
            TVNavigation.push(TVScreens.showDetail(env, ratingKey: entry.showRatingKey, initialSeasonKey: entry.initialSeasonKey), from: self)
            return
        }
        guard let target = cardTarget(at: indexPath) else { return }
        actions.select(target.media, in: target.bucket, from: self)
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
        with coordinator: UIFocusAnimationCoordinator
    ) {
        super.collectionView(collectionView, didUpdateFocusIn: context, with: coordinator)
        focusRested(on: context.nextFocusedIndexPath.flatMap { cardTarget(at: $0) })
        guard let next = context.nextFocusedIndexPath else { return }
        if next.section == firstRailSectionIndex {
            homeCollectionView.bringHeroBack()
        }
        guard let target = cardTarget(at: next) else { return }
        showHero(for: target.media, bucket: target.bucket, animated: true)
    }

    #if DEBUG
    /// For a debug walk, which cannot move focus: has the first Continue Watching card count as the one focus came to rest
    /// on, as it does once a viewer presses Down from the tab bar. False when there is none.
    func landOnFirstCard() -> Bool {
        guard let media = feed.arrangement.shelf(for: .continueWatching).first else { return false }
        focusRested(on: (media, .continueWatching))
        return true
    }

    /// Clicks the first Continue Watching card, as Select on the remote does with focus on it.
    func selectFirstCard() -> Bool {
        guard let media = feed.arrangement.shelf(for: .continueWatching).first else { return false }
        actions.select(media, in: .continueWatching, from: self)
        return true
    }
    #endif

    /// Instant Start: focus that stops on a card a click plays makes that title ready; anywhere else gives it back.
    private func focusRested(on target: (media: PlexMetadata, bucket: HomeBucket)?) {
        guard let target, HomeTapPolicy.action(for: target.media, in: target.bucket) == .play else {
            focusWatch.moved(onto: nil)
            return
        }
        let env = env
        focusWatch.moved(onto: target.media.id) { intent in
            TVInstantStart.warm(env, request: TVPlaybackRequest(item: target.media), intent: intent)
        }
    }

    func collectionView(_ collectionView: UICollectionView, shouldUpdateFocusIn context: UICollectionViewFocusUpdateContext) -> Bool {
        if let next = context.nextFocusedIndexPath {
            homeCollectionView.holdsHeroInPlace = next.section == firstRailSectionIndex
        }
        return true
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let menu = cardMenu(at: indexPath) else { return nil }
        return TVContextMenu.configuration(menu: menu.replacingChildren(menu.children + [arrangeRowsElement(at: indexPath)]))
    }

    private func cardMenu(at indexPath: IndexPath) -> UIMenu? {
        if let ask = ask(at: indexPath) {
            return actions.menu(for: ask, from: self) { [weak self] picked in self?.markPicked(ask, picked) }
        }
        if let release = release(at: indexPath) {
            return releaseMenu(for: release)
        }
        if let media = topTenItem(at: indexPath) {
            let menu = actions.menu(for: media, from: self)
            return menu.replacingChildren(menu.children + [shareTopTenAction].compactMap { $0 })
        }
        if case .missingNext(let id)? = dataSource.itemIdentifier(for: indexPath), let entry = missingNext.first(where: { $0.id == id }), SeerrAccount.shared.isConnected {
            return UIMenu(title: entry.showTitle, children: [
                UIAction(title: SeerrCopy.request, image: UIImage(systemName: "plus.circle")) { [weak self] _ in
                    guard let self else { return }
                    TVSeerrRequestViewController.open(entry.showMetadata, env: env, isOnServer: true, from: self)
                },
            ])
        }
        guard let target = cardTarget(at: indexPath) else { return nil }
        return actions.menu(for: target.media, in: target.bucket, from: self)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        backdrop.scrolled = scrollView.contentOffset.y
    }
}
