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
    private final class LayoutSource {
        weak var screen: TVHomeViewController?
    }

    private let env: TVAppEnvironment
    private let feed: HomeFeed
    private lazy var actions = TVHomeActions(env: env) { [weak self] in
        self?.reload()
    }

    private let backdrop = TVBackdropView()
    private let homeCollectionView: TVHomeCollectionView
    private let skeleton = UIStackView()
    private var dataSource: UICollectionViewDiffableDataSource<TVHomeSection, TVHomeItem>!

    private lazy var loadSlot = makeTaskSlot()
    private var serverState: ServerStateFollower?
    private lazy var weekSlot = makeTaskSlot()
    private lazy var surpriseSlot = makeTaskSlot()
    private var currentHero: TVHeroInfo?
    private var weekSummary: HomeWeekSummary?
    private var visibilityObserver: UUID?
    private var layoutObserver: UUID?
    private var budgetObserver: UUID?
    /// Where focus goes once a new budget has redrawn Home: the Tonight I have chip, which may now sit on another shelf.
    private weak var pendingFocus: UIView?
    private var ledgerObserver: UUID?
    private lazy var rateFeed = RatingAsksFeed(api: env.api)
    private lazy var asksSlot = makeTaskSlot()
    private var asks: [RatingAsk] = []
    private var pendingRated = Set<String>()
    private var releases: [WatchlistRelease] = []
    private var releasesObserver: UUID?
    private lazy var releasesSlot = makeTaskSlot()
    private var missingNext: [MissingNext] = []
    private var missingNextObserver: UUID?
    /// Shows or hides the What to Watch tile when Midgar learns whether model calls are made where the device connects from.
    nonisolated(unsafe) private var regionObserver: NSObjectProtocol?
    private lazy var missingNextSlot = makeTaskSlot()
    private var topTen = ServerTopTen.Board.empty
    private lazy var topTenSlot = makeTaskSlot()
    private var skipNextAppearanceLoad = true
    private var hasAwaitedFirstSync = false
    private weak var seeAll: TVHomeSeeAllViewController?

    init(env: TVAppEnvironment) {
        self.env = env
        feed = HomeFeed(api: env.api)
        let source = LayoutSource()
        let layout = Self.makeLayout(source)
        homeCollectionView = TVHomeCollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(layout: layout, collectionView: homeCollectionView)
        source.screen = self
        title = String(localized: "Home")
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
        skeleton.addArrangedSubview(TVSkeletonShelfView(style: .landscape, count: 4))
        skeleton.addArrangedSubview(TVSkeletonShelfView(style: .landscape, count: 4))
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

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        loadWeek()
        loadAsks()
        loadReleases()
        loadTopTen()
        _ = serverState?.takeStale()
        if skipNextAppearanceLoad {
            skipNextAppearanceLoad = false
        } else {
            reload()
        }
    }

    override func initialFocusIndexPath() -> IndexPath? {
        let snapshot = dataSource.snapshot()
        for section in [TVHomeSection.nothingFits, .continueWatching, .upNext, .recentlyAdded, .watchlistReleases, .rateWatched, .topTen] {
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

    private static func makeLayout(_ source: LayoutSource) -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [source] index, _ in
            guard let section = source.screen?.dataSource.snapshot().sectionIdentifiers[safe: index] else { return nil }
            switch section {
            case .hero:
                let hero = TVShelf.hero()
                hero.contentInsets = NSDirectionalEdgeInsets(top: TVMetrics.Hero.topClearance, leading: 0, bottom: 0, trailing: 0)
                return hero
            case .continueWatching, .upNext:
                return TVShelf.landscape()
            case .week:
                return Self.weekSection()
            case .nothingFits:
                return TVShelf.tile(TVHomeMetrics.weekTileSize)
            case .recentlyAdded, .watchlistReleases, .rateWatched:
                return TVShelf.poster()
            case .topTen:
                return TVShelf.tile(TVTopTenCell.size)
            }
        }
    }

    private static func weekSection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(
            widthDimension: .absolute(TVHomeMetrics.weekTileSize.width),
            heightDimension: .absolute(TVHomeMetrics.weekTileSize.height)
        )
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(
            top: TVMetrics.shelfTopInset,
            leading: 0,
            bottom: TVMetrics.shelfBottomInset,
            trailing: 0
        )
        return section
    }

    private func configureDataSource() {
        let hero = TVHeroCell.registration { [weak self] info in
            info.configure(self?.currentHero)
        }
        let landscape = TVLandscapeCell.registration()
        let poster = TVPosterCell.registration()
        let topTenCell = TVTopTenCell.registration()
        let weekTile = TVHostCell.registration { [weak self] (_: TVHomeItem) -> UIView in
            self?.makeWeekTile() ?? UIView()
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

    private func makeWeekTile() -> UIView {
        let tile = TVHomeWeekSurface()
        tile.accessibilityIdentifier = "home.week"
        if let model = weekSummary?.cardModel { tile.configure(with: model) }
        tile.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            actions.openStatistics(from: self)
        }, for: .primaryActionTriggered)
        return tile
    }

    /// The Surprise Me tile at poster height, so it lines up with the posters beside it.
    private func makeSurpriseTile() -> UIView {
        let tile = TVHomeSurpriseSurface()
        tile.accessibilityIdentifier = "home.surprise"
        tile.addAction(UIAction { [weak self] _ in self?.presentSurpriseMenu() }, for: .primaryActionTriggered)
        return atPosterHeight(tile)
    }

    /// The Clips tile, first after the posters: Select opens the reel of scenes from the library.
    private func makeClipsTile() -> UIView {
        let tile = TVHomeSurpriseSurface(symbol: "play.rectangle.on.rectangle", title: ClipsCopy.title, subtitle: ClipsCopy.subtitle, hint: ClipsCopy.subtitle)
        tile.accessibilityIdentifier = "home.clips"
        tile.addAction(UIAction { [weak self] _ in self?.openClips() }, for: .primaryActionTriggered)
        return atPosterHeight(tile)
    }

    /// Opens the reel over Home. The reel closes itself before Home plays a title or opens its page, so the player never
    /// rises over a reel still holding its own streams.
    func openClips() {
        let feed = feed
        let clips = TVClipsViewController(
            env: env,
            load: { await feed.clips() },
            onPlay: { [weak self] item, position in
                guard let self else { return }
                actions.play(item, at: position, from: self)
            },
            onDetails: { [weak self] item in
                guard let self else { return }
                actions.openDetail(item, from: self)
            }
        )
        clips.modalPresentationStyle = .fullScreen
        present(clips, animated: TVMotion.animationsEnabled)
    }

    /// The tiles that end Recently Added: Clips outside the demo, What to Watch where the hosted brain answers, Surprise Me.
    private var recentTiles: [TVHomeItem] {
        (DemoMode.shared.isActive ? [] : [.clips]) + (HostedBrain.isAvailable ? [.whatToWatch, .surprise] : [.surprise])
    }

    /// The What to Watch tile beside it: Select asks what the person feels like and picks from their library.
    private func makeWhatToWatchTile() -> UIView {
        let tile = TVHomeSurpriseSurface(symbol: "wand.and.stars", title: WatchCopy.title, subtitle: WatchCopy.tileSubtitle, hint: WatchCopy.tileSubtitle)
        tile.accessibilityIdentifier = "home.whatToWatch"
        tile.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            TVNavigation.push(TVScreens.whatToWatchAsk(env), from: self)
        }, for: .primaryActionTriggered)
        return atPosterHeight(tile)
    }

    /// The wide tile under "Nothing Here Fits": how many titles need longer, and Select drops the budget.
    private func makeShowEverythingTile() -> UIView {
        let tile = TVHomeSurpriseSurface(
            symbol: "moon.zzz",
            title: TonightCopy.showEverything,
            subtitle: TonightCopy.hint(.any),
            hint: TonightCopy.hint(.any)
        )
        tile.accessibilityIdentifier = "home.showEverything"
        tile.addAction(UIAction { _ in TonightBudgetStore.set(.any) }, for: .primaryActionTriggered)
        return tile
    }

    private func atPosterHeight(_ tile: UIView) -> UIView {
        let captionHeight = TVCardStyle.poster.itemSize.height - TVMetrics.Card.posterSize.height
        let host = UIView()
        host.addSubview(tile)
        tile.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tile.topAnchor.constraint(equalTo: host.topAnchor),
            tile.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            tile.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            tile.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -captionHeight),
        ])
        return host
    }

    private func sectionHeader(at indexPath: IndexPath) -> TVSectionHeader? {
        guard var header = plainHeader(at: indexPath) else { return nil }
        guard indexPath.section == firstHeaderSectionIndex else { return header }
        let budget = feed.arrangement.budget
        header.choice = TVSectionHeader.Choice(
            title: TonightCopy.choiceTitle(budget),
            isOn: budget != .any,
            menu: Self.tonightMenu(current: budget),
            identifier: "home.tonight"
        )
        if section(at: indexPath) != .nothingFits {
            header.secondaryText = TonightCopy.endsBy(budget)
        }
        return header
    }

    private func section(at indexPath: IndexPath) -> TVHomeSection? {
        dataSource.snapshot().sectionIdentifiers[safe: indexPath.section]
    }

    private func plainHeader(at indexPath: IndexPath) -> TVSectionHeader? {
        guard let section = section(at: indexPath) else { return nil }
        if section == .nothingFits { return TVSectionHeader(title: "") }
        if section == .rateWatched { return TVSectionHeader(title: RatingAskCopy.rowTitle) }
        if section == .watchlistReleases { return TVSectionHeader(title: WatchlistReleaseCopy.rowTitle) }
        if section == .topTen { return TVSectionHeader(title: TopTenCopy.rowTitle(server: ServerBootstrap.connection()?.serverName)) }
        guard let bucket = section.bucket else { return nil }
        let title = feed.arrangement.title(for: bucket)
        guard bucket != .continueWatching, !feed.arrangement.shelf(for: bucket).isEmpty else { return TVSectionHeader(title: title) }
        return TVSectionHeader(title: title, seeAllAction: { [weak self] in self?.showAll(bucket) })
    }

    /// The first shelf with a header carries Tonight I have, so the choice sits right under the hero whatever rows are on.
    private var firstHeaderSectionIndex: Int? {
        dataSource.snapshot().sectionIdentifiers.firstIndex { ![.hero, .week].contains($0) }
    }

    /// One entry per time, the current one checked; choosing one keeps it for the night and redraws Home.
    private static func tonightMenu(current: TonightBudget) -> UIMenu {
        UIMenu(title: TonightCopy.prompt, options: .singleSelection, children: TonightBudget.allCases.map { budget in
            UIAction(title: budget.title, discoverabilityTitle: TonightCopy.hint(budget), state: budget == current ? .on : .off) { _ in
                TonightBudgetStore.set(budget)
            }
        })
    }

    /// A new budget re-sorts what is loaded; focus returns to the Tonight I have chip wherever the redraw put it. The cards
    /// that stay show the same titles, so they are not drawn again, and nothing is fetched.
    private func budgetChanged() {
        feed.reapplyLibraryVisibility()
        render(animated: true, redrawingCards: false)
        guard viewIfLoaded?.window != nil, let index = firstHeaderSectionIndex else { return }
        collectionView.layoutIfNeeded()
        let header = collectionView.supplementaryView(forElementKind: TVShelf.headerKind, at: IndexPath(item: 0, section: index)) as? TVSectionHeaderView
        guard let chip = header?.choiceButton, !chip.isHidden else { return }
        pendingFocus = chip
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        pendingFocus = nil
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        if let pendingFocus { return [pendingFocus] }
        return super.preferredFocusEnvironments
    }

    /// Headers are not items, so a redraw that keeps a shelf leaves its header as it was; this brings each one up to date.
    private func refreshHeaders() {
        for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: TVShelf.headerKind) {
            (collectionView.supplementaryView(forElementKind: TVShelf.headerKind, at: indexPath) as? TVSectionHeaderView)?
                .configure(sectionHeader(at: indexPath))
        }
    }

    /// Rebuilds the shelves from the arrangement; `redrawingCards` draws every card still on screen again, for content that
    /// may have changed under it.
    private func applySnapshot(animated: Bool, redrawingCards: Bool = true) {
        let arrangement = feed.arrangement
        var snapshot = NSDiffableDataSourceSnapshot<TVHomeSection, TVHomeItem>()
        if arrangement.hero != nil || arrangement.nothingFits {
            snapshot.appendSections([.hero])
            snapshot.appendItems([.hero], toSection: .hero)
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

    private func cardTarget(at indexPath: IndexPath) -> (media: PlexMetadata, bucket: HomeBucket)? {
        guard case .card(let id, let bucket)? = dataSource.itemIdentifier(for: indexPath),
              let media = feed.item(id: id) else { return nil }
        return (media, bucket)
    }

    /// Paints the feed: the grid and hero when there is content, the empty state otherwise.
    private func render(animated: Bool, redrawingCards: Bool = true) {
        guard !feed.isEmpty else {
            showEmpty()
            return
        }
        skeleton.isHidden = true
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
    }

    /// Instant Start for the first Continue Watching card, when the app has just been opened and a click on it plays.
    private func warmLead() {
        guard viewIfLoaded?.window != nil, presentedViewController == nil,
              let media = feed.arrangement.shelf(for: .continueWatching).first,
              HomeTapPolicy.action(for: media, in: .continueWatching) == .play else { return }
        TVInstantStart.warmOnOpening(env, request: TVPlaybackRequest(item: media))
    }

    private func showEmpty() {
        let copy = HomeStateCopy.empty(librariesAreFiltered: LibraryVisibility.isCustomized, rowsAreHidden: HomeLayout.contentRowsAreOff)
        skeleton.isHidden = true
        applySnapshot(animated: false)
        backdrop.show(path: nil)
        show(state: .empty(
            title: copy.title,
            message: copy.message,
            symbol: "play.rectangle",
            action: TVStateView.Action(title: String(localized: "Refresh", comment: "Button that retries loading the home screen")) { [weak self] in self?.retry() }
        ))
    }

    private func showLoadError(_ error: Error) {
        let copy = HomeStateCopy.loadFailed(error)
        skeleton.isHidden = true
        backdrop.show(path: nil)
        show(state: .error(title: copy.title, message: copy.message, retryTitle: String(localized: "Retry")) { [weak self] in self?.retry() })
    }

    /// The skeleton stands in for the content while a refresh from the empty or error state runs;
    /// focus waits on the host's anchor, so Menu still pops and the content takes focus back.
    private func showLoading() {
        let hadFocus = holdsFocus
        collectionView.isHidden = true
        stateView.isHidden = true
        skeleton.isHidden = false
        if hadFocus {
            view.layoutIfNeeded()
            setNeedsFocusUpdate()
            updateFocusIfNeeded()
        }
    }

    private var holdsFocus: Bool {
        guard let focused = UIFocusSystem.focusSystem(for: view)?.focusedItem as? UIView else { return false }
        return focused.isDescendant(of: view)
    }

    private func retry() {
        showLoading()
        reload()
    }

    /// The hero follows the focused card, or the arrangement's hero when focus is elsewhere.
    private func syncHero(animated: Bool) {
        let remembered = focusMemory.preferredIndexPath { [dataSource] identifier in
            (identifier.base as? TVHomeItem).flatMap { dataSource?.indexPath(for: $0) }
        }
        if let remembered, let target = cardTarget(at: remembered) {
            showHero(for: target.media, bucket: target.bucket, animated: animated)
        } else if let hero = feed.arrangement.hero {
            showHero(for: hero, bucket: .hero, animated: animated)
        } else {
            showNothingFitsHero(animated: animated)
        }
    }

    /// With every title set aside the hero says so, over a bare backdrop, and the shelf under it offers everything back.
    private func showNothingFitsHero(animated: Bool) {
        let arrangement = feed.arrangement
        currentHero = arrangement.nothingFits ? TVHeroInfo(
            eyebrow: TonightCopy.prompt,
            title: TonightCopy.nothingFitsTitle(arrangement.budget),
            synopsis: TonightCopy.nothingFitsMessage(hidden: arrangement.setAside)
        ) : nil
        backdrop.show(path: nil)
        guard let currentHero, let sectionIndex = dataSource.snapshot().indexOfSection(.hero),
              let cell = collectionView.cellForItem(at: IndexPath(item: 0, section: sectionIndex)) as? TVHeroCell else { return }
        cell.infoView.configure(currentHero, animated: animated)
    }

    private func showHero(for media: PlexMetadata, bucket: HomeBucket, animated: Bool) {
        let continuing = bucket == .continueWatching || (bucket == .hero && feed.arrangement.heroIsContinue)
        let model = feed.heroModel(for: media, bucket: bucket, continuing: continuing)
        let info = TVHomeContent.heroInfo(for: media, model: model)
        currentHero = info
        backdrop.show(path: model.backdropPath)
        guard let sectionIndex = dataSource.snapshot().indexOfSection(.hero),
              let cell = collectionView.cellForItem(at: IndexPath(item: 0, section: sectionIndex)) as? TVHeroCell else { return }
        cell.infoView.configure(info, animated: animated)
    }

    /// Reads Home from the server, trying again while the server cannot be reached: a Home that comes back from sleep before
    /// its network does keeps the positions from before the sleep otherwise, and those are what the viewer then watches from.
    /// A refresh that keeps failing leaves the content already on screen, and only an empty Home shows the failure.
    private func reload() {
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

    private func presentSurpriseMenu() {
        guard presentedViewController == nil else { return }
        let menu = UIAlertController(title: String(localized: "Surprise Me"), message: nil, preferredStyle: .alert)
        for kind in [SurpriseMe.Kind.any, .movie, .show] {
            menu.addAction(UIAlertAction(title: kind.menuTitle, style: .default) { [weak self] _ in self?.surprise(kind) })
        }
        menu.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(menu, animated: TVMotion.animationsEnabled)
    }

    private func surprise(_ kind: SurpriseMe.Kind) {
        surpriseSlot.run { [weak self] in
            guard let self else { return }
            let pick: SurpriseMe.Target?
            do {
                pick = try await feed.surprise(kind)
            } catch let failure as SurpriseMe.LookupFailure {
                presentAlert(title: SurpriseMe.lookupFailedTitle, message: failure.message)
                return
            } catch {
                return
            }
            guard let pick else {
                presentAlert(title: SurpriseMe.nothingToPickTitle, message: SurpriseMe.nothingToPickMessage(for: kind))
                return
            }
            actions.open(pick, from: self)
        }
    }

    private func showAll(_ bucket: HomeBucket) {
        let grid = TVHomeSeeAllViewController(
            env: env,
            bucket: bucket,
            title: feed.arrangement.title(for: bucket),
            items: feed.arrangement.shelf(for: bucket)
        ) { [weak self] in self?.reload() }
        grid.onAppear = { [weak self] in
            guard let self, serverState?.takeStale() == true else { return }
            reload()
        }
        if TVNavigation.push(grid, from: self) { seeAll = grid }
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

    // MARK: - Top 10 on Your Server

    private func topTenItem(at indexPath: IndexPath) -> PlexMetadata? {
        guard case .top(let id)? = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return topTen.entries.first { $0.id == id }?.item
    }

    /// Ranks what the people on the server watched this week while the shelf is on Home; a board under a quarter of an hour
    /// old stands unless the libraries Home leaves out changed.
    private func loadTopTen() {
        guard HomeLayout.isOn(.topTen), let viewer = ServerTopTenStore.currentViewer() else { return }
        let api = env.api
        let excluded = LibraryVisibility.excluded
        topTenSlot.run { [weak self] in
            let board = await ServerTopTenStore.shared.refresh(api: api, viewer: viewer, excluded: excluded)
            guard !Task.isCancelled, let self, board != topTen else { return }
            topTen = board
            if !collectionView.isHidden { applySnapshot(animated: true) }
        }
    }

    // MARK: - Out Now on Your Watchlist

    private func release(at indexPath: IndexPath) -> WatchlistRelease? {
        guard case .release(let id)? = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return releases.first { $0.id == id }
    }

    /// Looks for new seasons and episodes of watchlisted shows while their row is on Home; a look under six hours old stands.
    private func loadReleases() {
        guard HomeLayout.isOn(.watchlistReleases) else { return }
        let api = env.api
        releasesSlot.run {
            await WatchlistReleases.shared.refresh(api: api)
        }
    }

    /// Looks for the next episode, aired but not on the server, of the shows the viewer is caught up on, once Home's own
    /// rows have said which shows the server has a next episode for.
    private func loadMissingNext() {
        guard HomeLayout.isOn(.upNext) else { return }
        let api = env.api
        let candidates = UpNextGaps.candidates(followed: FollowedShows.recentlyFinished(), nextUp: feed.nextUpItems)
        missingNextSlot.run {
            await UpNextGaps.shared.refresh(api: api, candidates: candidates)
        }
    }

    private func missingNextChanged() {
        let current = UpNextGaps.shared.entries(nextUp: feed.nextUpItems)
        guard current != missingNext else { return }
        missingNext = current
        if !collectionView.isHidden { applySnapshot(animated: true) }
    }

    private func releasesChanged() {
        let current = WatchlistReleases.shared.releases()
        guard current != releases else { return }
        releases = current
        if !collectionView.isHidden { applySnapshot(animated: true) }
    }

    private func releaseMenu(for release: WatchlistRelease) -> UIMenu {
        let entry = release.asMetadata
        let token = env.api.token
        var children: [UIMenuElement] = []
        if SeerrAccount.shared.isConnected {
            children.append(UIAction(title: SeerrCopy.request, image: UIImage(systemName: "plus.circle")) { [weak self] _ in
                guard let self else { return }
                TVSeerrRequestViewController.open(entry, env: env, isOnServer: false, from: self)
            })
        }
        children.append(UIAction(title: WatchlistService.remove, image: UIImage(systemName: "bookmark.slash"), attributes: .destructive) { [weak self] _ in
            Task { @MainActor in
                do {
                    try await WatchlistService.remove(guid: release.guid, token: token)
                } catch {
                    self?.presentAlert(title: String(localized: "Couldn\u{2019}t Update"), message: error.localizedDescription)
                }
            }
        })
        return UIMenu(title: release.title, children: children)
    }

    // MARK: - Rate What You Watched

    private var visibleAsks: [RatingAsk] {
        asks.filter { !pendingRated.contains($0.id) }
    }

    private func ask(at indexPath: IndexPath) -> RatingAsk? {
        guard case .rate(let id)? = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return asks.first { $0.id == id }
    }

    private func loadAsks() {
        asksSlot.run { [weak self] in
            guard let self else { return }
            let loaded = await rateFeed.load()
            guard !Task.isCancelled else { return }
            adoptAsks(loaded)
        }
    }

    private func adoptAsks(_ loaded: [RatingAsk]) {
        pendingRated = pendingRated.filter { key in loaded.contains { $0.id == key } }
        guard loaded != asks else { return }
        asks = loaded
        if !collectionView.isHidden { applySnapshot(animated: true) }
    }

    private func markPicked(_ ask: RatingAsk, _ picked: Bool) {
        if picked { pendingRated.insert(ask.id) } else { pendingRated.remove(ask.id) }
        if !collectionView.isHidden { applySnapshot(animated: true) }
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
        guard let indexPath = indexPaths.first else { return nil }
        if let ask = ask(at: indexPath) {
            return TVContextMenu.configuration(menu: actions.menu(for: ask, from: self) { [weak self] picked in self?.markPicked(ask, picked) })
        }
        if let release = release(at: indexPath) {
            return TVContextMenu.configuration(menu: releaseMenu(for: release))
        }
        if let media = topTenItem(at: indexPath) {
            return TVContextMenu.configuration(menu: actions.menu(for: media, from: self))
        }
        if case .missingNext(let id)? = dataSource.itemIdentifier(for: indexPath), let entry = missingNext.first(where: { $0.id == id }), SeerrAccount.shared.isConnected {
            return TVContextMenu.configuration(menu: UIMenu(title: entry.showTitle, children: [
                UIAction(title: SeerrCopy.request, image: UIImage(systemName: "plus.circle")) { [weak self] _ in
                    guard let self else { return }
                    TVSeerrRequestViewController.open(entry.showMetadata, env: env, isOnServer: true, from: self)
                },
            ]))
        }
        guard let target = cardTarget(at: indexPath) else { return nil }
        return TVContextMenu.configuration(menu: actions.menu(for: target.media, in: target.bucket, from: self))
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        backdrop.dimming = scrollView.contentOffset.y / TVHomeMetrics.backdropDimmingDistance
    }
}

/// The Home collection view. The first rail always fits below the hero at the top, but tvOS still
/// scrolls a focused row into view: a nudge that slides the hero text up under the tab bar, or,
/// when focus climbs back from a lower rail, a scroll that stops with that rail at the top of the
/// screen and the hero out of sight. While the first rail holds focus the system's scrolling is
/// therefore ignored and `bringHeroBack()` is the only thing that moves the view; focus on a
/// lower rail scrolls normally.
final class TVHomeCollectionView: TVCollectionView {
    var holdsHeroInPlace = true
    private var isPlacingHero = false

    override var contentOffset: CGPoint {
        get { super.contentOffset }
        set {
            guard !holdsHeroInPlace || isPlacingHero else { return }
            super.contentOffset = newValue
        }
    }

    override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
        guard !holdsHeroInPlace || isPlacingHero else { return }
        super.setContentOffset(contentOffset, animated: animated)
    }

    /// Scrolls to the top, where the hero is fully in view.
    func bringHeroBack() {
        guard contentOffset.y != 0 else { return }
        isPlacingHero = true
        defer { isPlacingHero = false }
        TVMotion.animate(TVMetrics.Duration.heroReturn, options: [.beginFromCurrentState, .curveEaseInOut, .allowUserInteraction]) { [self] in
            contentOffset = CGPoint(x: contentOffset.x, y: 0)
        }
    }
}
