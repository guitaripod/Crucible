import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

final class ShowDetailViewController: UICollectionViewController {
    enum Section: Int, CaseIterable {
        case hero, actions, offer, overview, serverInvite, essentials, seasonBar, episodes, communityOverview, communityComments, communityActions, related
    }

    enum Item: Hashable {
        case hero
        case actions
        case offer
        case overview
        case essentials
        case seasonBar
        case episode(PlexMetadata)
        case missing(MissingEpisode)
        case related(PlexMetadata)
        case discoveryRelated(DiscoveryItem)
        case community(TraktCommunityDetailBlock.Item)
        case serverInvite(ServerInvite)
    }

    let api: APIClient
    let showRatingKey: String
    let initialSeasonKey: String?
    private var loadTask: Task<Void, Never>?
    private var companionWatch: CompanionWatch?
    /// What Trakt and the sources it collects score this show, once Trakt is connected and the show matched.
    private lazy var scores: [TraktScore] = TraktScores.shared.cached(ratingKey: showRatingKey)
    var seasonTask: Task<Void, Never>?
    var gapsTask: Task<Void, Never>?
    /// Whether the season the screen was opened on, when it is one the server lacks, has been shown once the catalogue answered.
    var openedInitialMissingSeason = false
    /// The viewer chose a season themselves, which a late catalogue answer never overrides.
    var viewerPickedSeason = false
    var model: ShowDetailModel?
    /// The show's "More Like This" rail: the server's related titles woven with the ones only Trakt relates.
    var relatedTitles: [RelatedTitle] = []
    var relatedTask: Task<[RelatedTitle]?, Never>?
    lazy var relatedAvailability = DiscoveryCardAvailabilityLoader(api: api)
    var relatedObserver: NSObjectProtocol?
    private lazy var moreItem: UIBarButtonItem = {
        let item = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: moreMenu())
        item.accessibilityLabel = String(localized: "More")
        return item
    }()
    /// The show's own one press at the foot of a vertical bar; the hero's play control is a custom view, which the bar cannot take.
    private lazy var footPlayItem: UIBarButtonItem = {
        let item = VerticalBar.item(title: String(localized: "Play"), symbol: "play.fill") { [weak self] in
            self?.playUpNext()
        }
        VerticalBar.rank(item, .keep)
        return item
    }()
    private lazy var rating = RatingCoordinator(
        api: api,
        ratingKey: showRatingKey,
        refresh: { [weak self] in self?.reconfigure([.actions]) },
        reload: { [weak self] in self?.loadData() }
    )
    var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var downloadObserver: UUID?
    var serverState: ServerStateFollower?
    var playback: PlaybackFollower?
    /// The episode the viewer is brought back to, pointed out once the page is on screen.
    var landedEpisode: String?
    private var pendingFullReconfigure = false
    private var isOverviewExpanded = false
    var showsSkipped = false
    var highlightsOnly = false
    private var lastLayoutWidth: CGFloat = 0
    private var playerCoordinator: PlayerCoordinator?
    private lazy var mediaDrag = MediaDragSource { [weak self] indexPath in self?.media(at: indexPath) }
    lazy var multiSelect = MultiSelectController(collectionView: collectionView, host: self)
    private static let heroRatio: CGFloat = 1.13
    private lazy var hero = DetailHeroCoordinator(navigationItem: navigationItem, heightRatio: Self.heroRatio) { [weak self] in
        self?.playUpNext()
    }
    /// The show's Trakt community: its pulse, what people say, the comments and Write a Review.
    private lazy var community = TraktCommunityDetailBlock(api: api, ratingKey: showRatingKey, host: self)
    private var coverWatch: CoverWatch?

    init(api: APIClient, showRatingKey: String, initialSeasonKey: String? = nil) {
        self.api = api
        self.showRatingKey = showRatingKey
        self.initialSeasonKey = initialSeasonKey
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.collectionViewLayout = createLayout()
        collectionView.showsVerticalScrollIndicator = false
        collectionView.allowsKeyboardFocus()
        collectionView.dragDelegate = mediaDrag
        hero.install(on: collectionView)
        configureDataSource()
        community.onStructureChange = { [weak self] in
            Task { await self?.applySnapshot(animated: true) }
        }
        community.onReconfigure = { [weak self] items in self?.reconfigure(items.map { .community($0) }) }
        community.onConnected = { [weak self] in self?.loadData() }
        configureMultiSelect()
        updateBarButtons()
        coverWatch = CoverWatch { [weak self] in self?.coversChanged() }
        followServerState()
        followPlayback()
        configureRelated()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (controller: ShowDetailViewController, _: UITraitCollection) in
            controller.reconfigure(controller.dataSource.snapshot().itemIdentifiers)
        }
        VerticalBar.observe(self) { (controller: ShowDetailViewController) in controller.updateBarButtons() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("show")
        pointOutLanding()
    }

    /// Draws the page again with what the viewer has blurred by now; the community follows on its own.
    private func coversChanged() {
        guard let model else { return }
        reconfigure(dataSource.snapshot().itemIdentifiers.filter { if case .community = $0 { false } else { true } })
        refreshChrome(model)
    }

    private func configureMultiSelect() {
        multiSelect.onEnter = { [weak self] in self?.updateBarButtons(); self?.reconfigureEpisodeAccessories() }
        multiSelect.onExit = { [weak self] in self?.updateBarButtons(); self?.reconfigureEpisodeAccessories(); self?.catchUpAfterSelecting() }
        multiSelect.toolbarItemsProvider = { [weak self] count in self?.selectionToolbarItems(count: count) ?? [] }
    }

    private func updateBarButtons() {
        let vertical = VerticalBar.isPresent(in: traitCollection)
        var items: [UIBarButtonItem] = []
        if !multiSelect.isEditing {
            if !vertical { items.append(hero.chrome.playItem) }
            items.append(moreItem)
        }
        if multiSelect.isEditing || !(model?.episodes.isEmpty ?? true) { items.append(multiSelect.barButton) }
        navigationItem.rightBarButtonItems = items
        guard !multiSelect.isEditing else { return }
        VerticalBar.show(vertical ? [footPlayItem] : nil, on: self)
    }

    private func reconfigureEpisodeAccessories() {
        reconfigure(episodeItems())
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        if downloadObserver == nil {
            downloadObserver = DownloadManager.shared.addObserver { [weak self] event in
                self?.handleDownloadEvent(event)
            }
        }
        guard playback?.settle() != false || model == nil else { return }
        loadData()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        multiSelect.setEditing(false)
        InstantStart.cool(model?.upNext?.episode.id)
        loadTask?.cancel()
        seasonTask?.cancel()
        gapsTask?.cancel()
        relatedTask?.cancel()
        community.cancel()
        if let downloadObserver {
            DownloadManager.shared.removeObserver(downloadObserver)
            self.downloadObserver = nil
        }
        if isMovingFromParent || isBeingDismissed {
            userActivity?.resignCurrent()
        }
    }

    deinit {
        if let downloadObserver {
            Task { @MainActor in DownloadManager.shared.removeObserver(downloadObserver) }
        }
        if let relatedObserver { NotificationCenter.default.removeObserver(relatedObserver) }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        var stale: [Item] = []
        if hero.refreshMinimumHeight(collectionView) { stale.append(.hero) }
        if abs(collectionView.bounds.width - lastLayoutWidth) > 0.5 {
            lastLayoutWidth = collectionView.bounds.width
            stale.append(.overview)
        }
        reconfigureAfterLayout(stale)
        hero.scrolled(collectionView)
    }

    /// A layout pass can run inside a snapshot apply (the collection view lays out while it reloads, as in a window that opens on
    /// this screen), and applying again there is reentrant, so what the pass found stale is reconfigured once it is over.
    private func reconfigureAfterLayout(_ items: [Item]) {
        guard !items.isEmpty else { return }
        Task { @MainActor [weak self] in self?.reconfigure(items) }
    }

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        hero.scrolled(collectionView)
    }

    /// Progress fires several times per second per active download; reconfiguring every episode cell
    /// on each tick thrashes the whole list when a season is downloading. Scope progress to the single
    /// episode that changed (plus the season ring), and only rebuild every cell on the rarer state transitions.
    private func handleDownloadEvent(_ event: DownloadEvent) {
        switch event {
        case .progress(let ratingKey, _, _, _):
            reconfigureEpisode(ratingKey)
        case .changed, .finished, .failed:
            reconfigureDownloadItems()
        }
    }

    private func reconfigureEpisode(_ ratingKey: String) {
        guard dataSource != nil else { return }
        let target = dataSource.snapshot().itemIdentifiers.filter { item in
            if case .episode(let episode) = item { return episode.ratingKey == ratingKey }
            return false
        }
        guard !target.isEmpty else { return }
        reconfigure(target + [.actions])
    }

    /// A single episode boundary fires `.finished` + `.changed` and the next item's start fires another
    /// `.changed` — coalesce that burst into one full rebuild per runloop tick.
    private func reconfigureDownloadItems() {
        guard !pendingFullReconfigure else { return }
        pendingFullReconfigure = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.pendingFullReconfigure = false
            self.performFullReconfigure()
        }
    }

    private func performFullReconfigure() {
        reconfigure(episodeItems() + [.actions])
    }

    private func episodeItems() -> [Item] {
        guard dataSource != nil else { return [] }
        return dataSource.snapshot().itemIdentifiers.filter {
            if case .episode = $0 { return true }
            return false
        }
    }

    func reconfigure(_ items: [Item], animated: Bool = false) {
        guard dataSource != nil, !items.isEmpty else { return }
        var snapshot = dataSource.snapshot()
        let present = items.filter { snapshot.indexOfItem($0) != nil }
        guard !present.isEmpty else { return }
        snapshot.reconfigureItems(present)
        dataSource.apply(snapshot, animatingDifferences: animated)
    }

    private func donateActivity(_ show: PlexMetadata) {
        guard !DemoMode.shared.isActive else { return }
        let activity = MediaActivity.make(
            ratingKey: showRatingKey,
            mediaType: "show",
            title: show.title,
            subtitle: show.year.map(String.init),
            summary: show.plainSynopsis,
            thumbPath: show.thumb
        )
        userActivity = activity
        activity.becomeCurrent()
    }

    private func createLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            guard let self, let section = self.dataSource?.sectionIdentifier(for: sectionIndex) else { return nil }
            switch section {
            case .hero: return DetailLayout.fullWidth(top: 0, environment: environment)
            case .actions: return DetailLayout.fullWidth(top: 4, environment: environment)
            case .offer: return DetailLayout.fullWidth(top: 16, environment: environment, maxWidth: Self.episodeListWidth)
            case .overview: return DetailLayout.fullWidth(top: 16, environment: environment)
            case .essentials: return DetailLayout.fullWidth(top: 20, environment: environment, maxWidth: Self.episodeListWidth)
            case .seasonBar: return DetailLayout.fullWidth(top: 20, bottom: 4, environment: environment, maxWidth: Self.episodeListWidth)
            case .episodes: return self.episodesSection(environment)
            case .serverInvite: return DetailLayout.fullWidth(top: Theme.Space.l, environment: environment, maxWidth: Self.episodeListWidth)
            case .communityOverview: return self.community.layout(.overview, environment: environment)
            case .communityComments: return self.community.layout(.comments, environment: environment)
            case .communityActions: return self.community.layout(.actions, environment: environment)
            case .related: return DetailLayout.posterRail(environment)
            }
        }
    }

    private func episodesSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        var config = UICollectionLayoutListConfiguration(appearance: .plain)
        config.showsSeparators = false
        config.backgroundColor = .clear
        #if os(iOS)
        config.leadingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            self?.leadingSwipeActions(at: indexPath)
        }
        config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            self?.trailingSwipeActions(at: indexPath)
        }
        #endif
        let section = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
        section.contentInsets = DetailLayout.rowInsets(top: Theme.Space.xs, environment: environment, maxWidth: Self.episodeListWidth)
        return section
    }

    /// Episode rows carry a thumbnail beside their synopsis, so they run wider than the overview before they stop.
    private static let episodeListWidth: CGFloat = 960

    private func configureDataSource() {
        let heroReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self, let model = self.model else { return }
            cell.contentConfiguration = self.heroConfiguration(model)
        }
        let actionsReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self, let model = self.model else { return }
            cell.contentConfiguration = self.actionsConfiguration(model)
        }
        let overviewReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self, let show = self.model?.show, let synopsis = show.visibleSynopsis else { return }
            let summary = synopsis.text
            let lines = 3
            let width = DetailLayout.textWidth(in: self.collectionView.bounds.size)
            cell.contentConfiguration = DetailOverviewConfiguration(
                text: summary,
                collapsedLines: lines,
                isExpanded: self.isOverviewExpanded,
                isTruncatable: DetailOverviewConfiguration.needsTruncation(summary, width: width, lines: lines),
                onToggle: { [weak self] in self?.toggleOverview() },
                translationKey: show.ratingKey.map { "plex.\($0)" },
                onReveal: synopsis.isCovered ? { CoverBook.shared.open(.synopses, of: show.coverSubject) } : nil
            )
        }
        let seasonBarReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self, let model = self.model else { return }
            cell.contentConfiguration = self.seasonBarConfiguration(model)
        }
        let essentialsReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self, let model = self.model else { return }
            cell.contentConfiguration = self.essentialsBarConfiguration(model)
        }
        let offerReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self, let model = self.model, let plan = model.essentials else { return }
            cell.contentConfiguration = EssentialsOfferConfiguration(
                title: EssentialsCopy.offerTitle(plan, show: model.show.title),
                message: EssentialsCopy.offerMessage(plan),
                onAccept: { [weak self] in self?.answerOffer(accepted: true) },
                onDecline: { [weak self] in self?.answerOffer(accepted: false) }
            )
        }
        let episodeReg = UICollectionView.CellRegistration<UICollectionViewListCell, PlexMetadata> { [weak self] cell, _, item in
            guard let self, let model = self.model else { return }
            let episode = model.episodes.first { $0.id == item.id } ?? item
            cell.contentConfiguration = self.episodeConfiguration(episode, model: model)
            cell.accessibilityIdentifier = "detail.episode.\(episode.id)"
            cell.accessories = self.collectionView.isEditing ? [.multiselect(displayed: .whenEditing)] : []
            cell.hoverStyle = UIHoverStyle(effect: .highlight, shape: .rect(cornerRadius: Theme.Radius.s, cornerCurve: .continuous))
            cell.configurationUpdateHandler = { cell, state in
                var background = UIBackgroundConfiguration.listPlainCell()
                background.backgroundColor = state.isHighlighted || state.isSelected || state.isFocused ? Theme.Color.surface : Theme.Color.canvas
                cell.backgroundConfiguration = background
            }
        }
        let missingReg = UICollectionView.CellRegistration<UICollectionViewListCell, MissingEpisode> { [weak self] cell, _, missing in
            guard let self else { return }
            cell.contentConfiguration = self.missingConfiguration(missing)
            cell.accessories = []
            cell.configurationUpdateHandler = { cell, state in
                var background = UIBackgroundConfiguration.listPlainCell()
                background.backgroundColor = state.isHighlighted || state.isSelected || state.isFocused ? Theme.Color.surface : Theme.Color.canvas
                cell.backgroundConfiguration = background
            }
        }
        let relatedReg = UICollectionView.CellRegistration<UICollectionViewCell, PlexMetadata> { cell, _, related in
            cell.contentConfiguration = DetailLayout.posterConfiguration(for: related)
            cell.accessibilityIdentifier = "detail.related.plex"
        }
        let discoveryRelatedReg = relatedDiscoveryRegistration()
        let communityReg = UICollectionView.CellRegistration<UICollectionViewCell, TraktCommunityDetailBlock.Item> { [weak self] cell, _, item in
            self?.community.configure(cell, item: item)
        }

        let inviteReg = UICollectionView.CellRegistration<UICollectionViewCell, ServerInvite> { [weak self] cell, _, invite in
            guard let self else { return }
            cell.contentConfiguration = ServerInviteCardConfiguration.standard(invite, from: self) { [weak self] in
                Task { await self?.applySnapshot(animated: true) }
            }
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, indexPath, item in
            switch item {
            case .serverInvite(let invite): return cv.dequeueConfiguredReusableCell(using: inviteReg, for: indexPath, item: invite)
            case .hero: return cv.dequeueConfiguredReusableCell(using: heroReg, for: indexPath, item: item)
            case .actions: return cv.dequeueConfiguredReusableCell(using: actionsReg, for: indexPath, item: item)
            case .overview: return cv.dequeueConfiguredReusableCell(using: overviewReg, for: indexPath, item: item)
            case .seasonBar: return cv.dequeueConfiguredReusableCell(using: seasonBarReg, for: indexPath, item: item)
            case .essentials: return cv.dequeueConfiguredReusableCell(using: essentialsReg, for: indexPath, item: item)
            case .offer: return cv.dequeueConfiguredReusableCell(using: offerReg, for: indexPath, item: item)
            case .episode(let e): return cv.dequeueConfiguredReusableCell(using: episodeReg, for: indexPath, item: e)
            case .missing(let m): return cv.dequeueConfiguredReusableCell(using: missingReg, for: indexPath, item: m)
            case .related(let r): return cv.dequeueConfiguredReusableCell(using: relatedReg, for: indexPath, item: r)
            case .discoveryRelated(let entry): return cv.dequeueConfiguredReusableCell(using: discoveryRelatedReg, for: indexPath, item: entry)
            case .community(let c): return cv.dequeueConfiguredReusableCell(using: communityReg, for: indexPath, item: c)
            }
        }

        let headerReg = UICollectionView.SupplementaryRegistration<UICollectionViewCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, indexPath in
            var config = SectionHeaderConfiguration()
            switch self?.dataSource.sectionIdentifier(for: indexPath.section) {
            case .communityOverview, .communityComments, .communityActions: config.title = TraktCommunityCopy.title
            default: config.title = String(localized: "More Like This")
            }
            cell.contentConfiguration = config
        }
        dataSource.supplementaryViewProvider = { cv, _, indexPath in
            cv.dequeueConfiguredReusableSupplementary(using: headerReg, for: indexPath)
        }
    }

    private func heroConfiguration(_ model: ShowDetailModel) -> DetailHeroConfiguration {
        let info = model.heroInfo(trakt: scores)
        return DetailHeroConfiguration(
            eyebrow: info.eyebrow,
            title: info.title,
            meta: info.meta.isEmpty ? nil : DetailFormat.metaLine(info.meta, traits: traitCollection),
            badges: info.badges,
            minimumHeight: hero.minimumHeroCellHeight,
            accessibilityText: info.accessibilityText,
            onReveal: info.meta.coversScores ? { CoverBook.shared.open(.scores, of: model.show.coverSubject) } : nil
        )
    }

    private func actionsConfiguration(_ model: ShowDetailModel) -> DetailActionsConfiguration {
        var config = DetailActionsConfiguration()
        config.primaryTitle = model.primaryTitle
        config.primarySymbol = "play.fill"
        config.primaryAccessibilityLabel = model.primaryAccessibilityLabel
        config.isPrimaryEnabled = model.isPrimaryEnabled
        config.onPrimary = { [weak self] in self?.playUpNext() }
        config.downloadState = seasonDownloadState(model)
        config.downloadMenu = downloadMenu(model)
        config.downloadMenuIsPrimary = true
        config.downloadAccessibilityLabel = downloadAccessibilityLabel(model)
        config.isWatched = model.isWatched
        config.watchedMenu = watchedMenu(model)
        config.watchedAccessibilityLabel = model.watchedAccessibilityLabel
        config.userRating = rating.shown(served: model.userRating)
        config.coversRating = CoverBook.shared.covers(.stars, of: model.show.coverSubject)
        config.onRate = { [weak self] source in self?.rate(from: source) }
        return config
    }

    func refreshEpisodes() {
        Task { [weak self] in await self?.applySnapshot() }
    }

    /// Keeps one episode Essentials would hide, or lets it hide it again.
    private func setKept(_ keep: Bool, episode: PlexMetadata) {
        guard let plan = model?.essentials, let n = plan.number(of: episode.id) else { return }
        var choice = plan.choice
        if keep { choice.kept.insert(n) } else { choice.kept.remove(n) }
        saveEssentials(choice)
    }

    private func seasonBarConfiguration(_ model: ShowDetailModel) -> DetailSeasonBarConfiguration {
        var config = DetailSeasonBarConfiguration()
        config.seasonTitle = model.selectedSeasonTitle
        config.watchedText = model.selectedSeasonWatchedText
        config.menu = seasonMenu(model)
        return config
    }

    private func seasonMenu(_ model: ShowDetailModel) -> UIMenu? {
        guard !model.seasons.isEmpty else { return nil }
        let actions = model.seasonChips.map { chip in
            let action = UIAction(title: chip.title, image: chip.isMissing ? UIImage(systemName: "circle.dashed") : nil, state: chip.isSelected ? .on : .off) { [weak self] _ in
                self?.selectSeason(chip.id)
            }
            action.subtitle = chip.watchedText
            return action
        }
        return UIMenu(title: String(localized: "Seasons"), options: .singleSelection, children: actions)
    }

    private func episodeConfiguration(_ episode: PlexMetadata, model: ShowDetailModel) -> EpisodeContentConfiguration {
        let status = model.status(for: episode, download: DetailDownload.ringState(for: episode.id), highlights: model.highlightKeys)
        var config = EpisodeContentConfiguration(status: status)
        config.summary = episode.visibleSynopsis
        config.thumbPath = episode.visibleThumb
        config.showsDownloadControl = !collectionView.isEditing
        config.downloadMenu = DetailDownload.menu(for: episode, onPlayOffline: { [weak self] in self?.quickPlay(episode) })
        config.onDownloadTap = { [weak self] source in
            guard let self else { return }
            DetailDownload.performTap(for: episode, from: self, sourceView: source)
        }
        config.accessibilityActions = episodeAccessibilityActions(episode, status: status)
        return config
    }

    private func episodeAccessibilityActions(_ episode: PlexMetadata, status: EpisodeStatus) -> [UIAccessibilityCustomAction] {
        let play = UIAccessibilityCustomAction(name: status.playTitle) { [weak self] _ in
            self?.quickPlay(episode)
            return true
        }
        let watched = UIAccessibilityCustomAction(name: status.watchedToggleTitle) { [weak self] _ in
            self?.setWatched(!episode.isWatched, ratingKey: episode.id)
            return true
        }
        let downloadName: String
        switch DownloadManager.shared.item(for: episode.id)?.state {
        case nil: downloadName = String(localized: "Download")
        case .queued?, .waitingForWiFi?: downloadName = String(localized: "Cancel Download")
        case .downloading?: downloadName = String(localized: "Pause Download")
        case .paused?: downloadName = String(localized: "Resume Download")
        case .failed?: downloadName = String(localized: "Retry Download")
        case .completed?: downloadName = String(localized: "Remove Download")
        }
        let download = UIAccessibilityCustomAction(name: downloadName) { [weak self] _ in
            guard let self else { return false }
            DetailDownload.performTap(for: episode, from: self, sourceView: nil)
            return true
        }
        let covers = CoverMenu.momentActions(for: episode.coverSubject).map { action in
            UIAccessibilityCustomAction(name: action.title) { _ in
                action.performWithSender(nil, target: nil)
                return true
            }
        }
        return [play, watched, download] + covers
    }

    private func watchedMenu(_ model: ShowDetailModel) -> UIMenu {
        let options = model.watchedOptions
        var children: [UIMenuElement] = [UIMenu(title: "", options: .displayInline, children: watchedActions(options.show))]
        if !options.season.isEmpty {
            children.append(UIMenu(title: "", options: .displayInline, children: watchedActions(options.season)))
        }
        return UIMenu(title: "", children: children)
    }

    private func watchedActions(_ options: [ShowDetailModel.WatchedOption]) -> [UIMenuElement] {
        options.map { option in
            UIAction(title: option.title, image: UIImage(systemName: option.watched ? "checkmark.circle" : "eye.slash")) { [weak self] _ in
                self?.setWatched(option.watched, ratingKey: option.ratingKey)
            }
        }
    }

    private func moreMenu() -> UIMenu {
        UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self, let show = model?.show else {
                completion([])
                return
            }
            Task { @MainActor in
                var goes = [UIMenuElement]()
                let origin = WatchCardOrigin(show: show, selectedSeason: self.model?.selectedSeason)
                goes.append(contentsOf: ShareActions.elements(origin, scope: .show, api: api, host: self))
                var saves = [UIMenuElement]()
                saves.append(PlaylistMenu.addMenu(for: [show], api: api, host: self))
                async let offersSeasons = SeerrPhoneActions.offersMoreSeasons(for: show, api: api)
                if let watchlist = WatchlistMenu.element(for: show, api: api, host: self) {
                    saves.append(watchlist)
                }
                var watches = [UIMenuElement]()
                if let model = self.model, PreviouslyOnRequest.offer(model) != .none {
                    watches.append(UIAction(title: CompanionCopy.previouslyOn, image: UIImage(systemName: "text.quote")) { [weak self] _ in
                        guard let self, let model = self.model else { return }
                        PreviouslyOnViewController.present(for: model, from: self)
                    })
                }
                watches.append(CoverMenu.menu(for: show.coverSubject, isShow: true))
                if let owner = TitleRulesStore.owner(of: show) { watches.append(TitleRulesViewController.action(for: owner, host: self)) }
                if await offersSeasons { watches.append(SeerrPhoneActions.requestMoreSeasonsAction(for: show, api: api, host: self)) }
                var manage = [UIMenuElement]()
                manage.append(IncompatibleMenuAction.action(for: show, api: api, host: self) { [weak self] in self?.loadData() })
                if let menu = ManageMenus.itemMenu(for: show, api: api, host: self, reload: { [weak self] in self?.loadData() }) {
                    manage.append(menu)
                }
                completion(MenuSections.sections([goes, saves, watches, manage]))
            }
        }])
    }

    func rate(from source: UIView? = nil) {
        guard let model else { return }
        rating.present(from: self, source: source ?? view, title: model.show.title, served: model.userRating)
    }

    func setWatched(_ watched: Bool, ratingKey: String) {
        Haptics.light()
        Task { [weak self] in
            guard let self else { return }
            do {
                try await WatchedService.setWatched(watched, ratingKey: ratingKey, api: api)
                loadData()
            } catch {
                Haptics.error()
            }
        }
    }

    func loadData() {
        loadTask?.cancel()
        if model == nil {
            showDetailSkeleton(.show, heroRatio: Self.heroRatio)
        }
        loadTask = Task { [weak self] in
            guard let self else { return }
            let scoresTask = startScores()
            do {
                let loaded = try await ShowDetailLoader.load(
                    api: api,
                    showRatingKey: showRatingKey,
                    initialSeasonKey: initialSeasonKey,
                    selectedSeasonKey: { self.model?.selectedSeasonKey },
                    onShow: { self.showArrived($0) }
                )
                guard let loaded else {
                    if model == nil || showsLoadingSkeleton { showLoadError(message: DetailMessage.showUnavailable) }
                    return
                }
                if isSuperseded(by: loaded) { return loadData() }
                let (kept, follow) = Self.keepingGaps(of: model, in: loaded)
                model = kept
                rating.loaded()
                community.titleName = kept.show.title
                community.coverSubject = kept.show.coverSubject
                community.load()
                relatedTask?.cancel()
                seedRelated(kept)
                let relatedTask = startRelated(for: kept.show)
                let relatedSettled = await settledRelated(relatedTask)
                if let relatedSettled { relatedTitles = relatedSettled }
                let settled = await settleScores(scoresTask)
                await applySnapshot()
                revealLoadedPage()
                if !settled, let scoresTask { finishScores(scoresTask) }
                if let relatedTask, relatedSettled == nil { finishRelated(relatedTask) }
                if let follow { selectSeasonAfterGaps(follow) }
                loadGaps()
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.error("Show load failed ratingKey=\(showRatingKey): \(error.localizedDescription)", category: .networking)
                if model == nil {
                    showLoadError(message: error.localizedDescription)
                } else {
                    await applySnapshot()
                    revealLoadedPage()
                }
            }
        }
    }

    private func showArrived(_ show: PlexMetadata) {
        let model = self.model?.replacingShow(show) ?? ShowDetailModel(show: show)
        self.model = model
        seedRelated(model)
        title = show.title
        hero.chrome.setTitle(show.title)
        (tabBarController as? TabBarController)?.updateWindowTitle()
        let artwork = model.heroArtwork
        hero.backdrop.loadImage(path: artwork.path, isBackdrop: artwork.isBackdrop, offlineRatingKey: nil)
        donateActivity(show)
    }

    private func showLoadError(message: String) {
        showDetailLoadError(title: String(localized: "Failed to load"), message: message) { [weak self] in self?.loadData() }
    }

    func applySnapshot(animated: Bool = false) async {
        guard let model else { return }
        if playerCoordinator == nil, viewIfLoaded?.window != nil, let episode = model.upNext?.episode { InstantStart.warm(api: api, item: episode, intent: .poised) }
        await dataSource.apply(pageSnapshot(of: model), animatingDifferences: animated)
        await dataSource.apply(redrawn(dataSource.snapshot()), animatingDifferences: false)
        refreshChrome(model)
    }

    /// Draws the page as `model` has it now, before this returns, for a page that has to be right when it is uncovered.
    func applyAtOnce() {
        guard let model else { return }
        dataSource.apply(pageSnapshot(of: model), animatingDifferences: false)
        dataSource.apply(redrawn(dataSource.snapshot()), animatingDifferences: false)
        refreshChrome(model)
    }

    private func pageSnapshot(of model: ShowDetailModel) -> NSDiffableDataSourceSnapshot<Section, Item> {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.hero, .actions])
        snapshot.appendItems([.hero], toSection: .hero)
        snapshot.appendItems([.actions], toSection: .actions)
        if let plan = model.essentials, EssentialsCopy.shouldOffer(plan) {
            snapshot.appendSections([.offer])
            snapshot.appendItems([.offer], toSection: .offer)
        }

        if model.hasSummary {
            snapshot.appendSections([.overview])
            snapshot.appendItems([.overview], toSection: .overview)
        }
        let invite = PreviouslyOnRequest.offer(model) == .none ? nil : ServerInvite.current(.show)
        community.yieldsInvite = invite != nil
        if let invite {
            snapshot.appendSections([.serverInvite])
            snapshot.appendItems([.serverInvite(invite)], toSection: .serverInvite)
            if companionWatch == nil {
                companionWatch = CompanionWatch { [weak self] in Task { await self?.applySnapshot(animated: true) } }
            }
        }
        if !model.episodes.isEmpty || model.essentials != nil {
            snapshot.appendSections([.essentials])
            snapshot.appendItems([.essentials], toSection: .essentials)
        }
        if !model.seasons.isEmpty {
            snapshot.appendSections([.seasonBar])
            snapshot.appendItems([.seasonBar], toSection: .seasonBar)
        }
        snapshot.appendSections([.episodes])
        let highlights = highlightsOnly && model.essentials == nil ? model.highlightKeys : nil
        snapshot.appendItems(model.episodeRows(showingSkipped: showsSkipped, highlights: highlights).map { row in
            switch row {
            case .episode(let episode): .episode(episode)
            case .missing(let missing): .missing(missing)
            }
        }, toSection: .episodes)

        let parts: [(Section, TraktCommunityDetailBlock.Part)] = [(.communityOverview, .overview), (.communityComments, .comments), (.communityActions, .actions)]
        for (section, part) in parts {
            let items = community.items(in: part)
            guard !items.isEmpty else { continue }
            snapshot.appendSections([section])
            snapshot.appendItems(items.map { .community($0) }, toSection: section)
        }

        let related = relatedSnapshotItems
        if !related.isEmpty {
            snapshot.appendSections([.related])
            snapshot.appendItems(related, toSection: .related)
        }

        return snapshot
    }

    /// `snapshot` with everything drawn again that shows the show's progress, which its identifiers do not carry.
    private func redrawn(_ snapshot: NSDiffableDataSourceSnapshot<Section, Item>) -> NSDiffableDataSourceSnapshot<Section, Item> {
        var refreshed = snapshot
        refreshed.reconfigureItems(refreshed.itemIdentifiers.filter { item in
            switch item {
            case .hero, .actions, .offer, .overview, .essentials, .seasonBar, .episode, .missing: return true
            case .related, .discoveryRelated, .community, .serverInvite: return false
            }
        })
        return refreshed
    }

    private func refreshChrome(_ model: ShowDetailModel) {
        hero.chrome.setPlay(label: model.primaryAccessibilityLabel, available: model.isPrimaryEnabled)
        footPlayItem.title = model.primaryTitle
        footPlayItem.isEnabled = model.isPrimaryEnabled
        updateBarButtons()
        hero.scrolled(collectionView)
    }

    private func selectSeason(_ key: String) {
        guard let current = model, current.selectedSeasonKey != key || current.needsMissingEpisodes else { return }
        viewerPickedSeason = true
        Haptics.selection()
        multiSelect.setEditing(false)
        model = current.selectingSeason(key)
        reconfigure([.seasonBar])
        seasonTask?.cancel()
        if let missing = current.gaps.season(id: key) {
            openMissingSeason(missing, key: key)
            return
        }
        if let known = current.knownEpisodes(inSeason: key) {
            model = model?.replacingEpisodes(known)
            applyAtOnce()
            return
        }
        seasonTask = Task { [weak self] in
            guard let self else { return }
            guard let episodes = await ShowDetailLoader.episodes(inSeason: key, api: api), model?.selectedSeasonKey == key else { return }
            model = model?.replacingEpisodes(episodes)
            await applySnapshot()
        }
    }

    private func media(at indexPath: IndexPath) -> PlexMetadata? {
        if case .related(let related) = dataSource.itemIdentifier(for: indexPath) { return related }
        return episode(at: indexPath)
    }

    func episode(at indexPath: IndexPath) -> PlexMetadata? {
        guard case .episode(let item) = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return model?.episodes.first { $0.id == item.id } ?? item
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if collectionView.isEditing { multiSelect.selectionChanged(); return }
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }

        switch item {
        case .episode(let episode):
            let route = DetailRoute.episode(episode, showRatingKey: showRatingKey, seasonRatingKey: model?.selectedSeasonKey)
            navigationController?.pushViewController(DetailRouter.viewController(for: route, api: api), animated: true)
        case .related(let related):
            openRelated(related)
        case .discoveryRelated(let item):
            DiscoveryActions.open(item, api: api, from: self)
        case .missing:
            requestMissing()
        case .community(let item):
            community.didSelect(item)
        default:
            break
        }
    }

    override func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if case .community(let item) = dataSource.itemIdentifier(for: indexPath) { community.willDisplay(item) }
        if case .discoveryRelated(let item) = dataSource.itemIdentifier(for: indexPath) { relatedAvailability.resolve([item]) }
    }

    /// Starts fetching Trakt's scores alongside the page, when Trakt is connected and none are cached.
    private func startScores() -> Task<[TraktScore], Never>? {
        guard TraktAccount.shared.isConnected, scores.isEmpty else { return nil }
        let ratingKey = showRatingKey, api = api
        return Task { await TraktScores.shared.scores(ratingKey: ratingKey, api: api) }
    }

    /// Waits a moment after the page's own data for the scores, so the page appears in one piece. Returns whether they came.
    private func settleScores(_ task: Task<[TraktScore], Never>?) async -> Bool {
        guard let task else { return true }
        guard let found = await Settle.value(of: task, within: Settle.detailGrace) else { return false }
        scores = found
        return true
    }

    /// Scores that came after the page appeared fade into the hero's meta line instead of jumping into it.
    private func finishScores(_ task: Task<[TraktScore], Never>) {
        Task { [weak self] in
            let found = await task.value
            guard let self, found != scores else { return }
            scores = found
            easeHeroMeta()
        }
    }

    private func easeHeroMeta() {
        guard let path = dataSource.indexPath(for: .hero), let cell = collectionView.cellForItem(at: path) else {
            reconfigure([.hero])
            return
        }
        UIView.transition(with: cell, duration: 0.3, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            self.reconfigure([.hero])
        }
    }

    private func openRelated(_ related: PlexMetadata) {
        navigationController?.pushViewController(DetailRouter.viewController(for: .related(related), api: api), animated: true)
    }

    override func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        if collectionView.isEditing { multiSelect.selectionChanged() }
    }

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .episode: return true
        case .missing, .related: return !collectionView.isEditing
        case .discoveryRelated: return !collectionView.isEditing
        case .community(let item): return !collectionView.isEditing && community.canSelect(item)
        default: return false
        }
    }

    override func collectionView(_ collectionView: UICollectionView, canFocusItemAt indexPath: IndexPath) -> Bool {
        self.collectionView(collectionView, shouldSelectItemAt: indexPath)
    }

    override func collectionView(_ collectionView: UICollectionView, shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath) -> Bool {
        if case .episode = dataSource.itemIdentifier(for: indexPath) { return true }
        return false
    }

    override func collectionView(_ collectionView: UICollectionView, didBeginMultipleSelectionInteractionAt indexPath: IndexPath) {
        multiSelect.setEditing(true)
    }

    private func toggleOverview() {
        isOverviewExpanded.toggle()
        reconfigure([.overview], animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func playUpNext() {
        guard let episode = model?.upNext?.episode else { return }
        quickPlay(episode)
    }

    private func quickPlay(_ item: PlexMetadata) {
        playerCoordinator = Theme.quickPlay(api: api, item: item, from: self)
    }

    private func playFromBeginning(_ episode: PlexMetadata) {
        let meta = PlayerCoordinator.Metadata(
            title: episode.visibleTitle,
            showName: episode.grandparentTitle,
            seasonNumber: episode.parentIndex,
            episodeNumber: episode.index,
            posterPath: episode.plainThumb ?? episode.grandparentThumb,
            duration: episode.durationSecs
        )
        let coordinator = PlayerCoordinator(
            api: api,
            ratingKey: episode.id,
            mediaType: episode.mediaType,
            showRatingKey: episode.grandparentRatingKey ?? showRatingKey,
            seasonRatingKey: episode.parentRatingKey,
            resumePosition: 0,
            metadata: meta,
            offlineAsset: DownloadManager.shared.offlineAsset(for: episode.id)
        )
        playerCoordinator = coordinator
        coordinator.present(from: self)
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        if !collectionView.isEditing, let indexPath = indexPaths.first, case .community(let item) = dataSource.itemIdentifier(for: indexPath) {
            return community.contextMenu(for: item)
        }
        if !collectionView.isEditing, let indexPath = indexPaths.first, case .discoveryRelated(let item) = dataSource.itemIdentifier(for: indexPath) {
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
                guard let self else { return nil }
                return DiscoveryActions.menu(for: item, api: api, host: self) { [weak self] in
                    self?.refreshRelatedAvailability(for: item)
                }
            })
        }
        guard !collectionView.isEditing, let indexPath = indexPaths.first, let episode = episode(at: indexPath) else { return nil }
        let status = EpisodeStatus(episode: episode, isUpNext: false)
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            guard let self else { return nil }
            var plays: [UIMenuElement] = [
                UIAction(title: status.playTitle, image: UIImage(systemName: "play.fill")) { [weak self] _ in
                    Haptics.light()
                    self?.quickPlay(episode)
                },
            ]
            if status.canPlayFromBeginning {
                plays.append(UIAction(title: String(localized: "Play from Beginning"), image: UIImage(systemName: "gobackward")) { [weak self] _ in
                    Haptics.light()
                    self?.playFromBeginning(episode)
                })
            }
            var saves = [UIMenuElement]()
            if let show = model?.show, let watchlist = WatchlistMenu.element(for: show, api: api, host: self) {
                saves.append(watchlist)
            }
            saves.append(PlaylistMenu.addMenu(for: [episode], api: api, host: self))
            saves.append(DownloadMenu.action(for: episode))
            var marks: [UIMenuElement] = [
                UIAction(
                    title: status.watchedToggleTitle,
                    image: UIImage(systemName: episode.isWatched ? "eye.slash" : "eye")
                ) { [weak self] _ in
                    self?.setWatched(!episode.isWatched, ratingKey: episode.id)
                },
            ]
            if let plan = model?.essentials, plan.wouldHide(episode.id) {
                let kept = !plan.hides(episode.id)
                marks.append(UIAction(title: kept ? EssentialsCopy.hideAgain : EssentialsCopy.keep, image: UIImage(systemName: kept ? "minus.circle" : "plus.circle")) { [weak self] _ in
                    self?.setKept(!kept, episode: episode)
                })
            }
            marks += CoverMenu.momentActions(for: episode.coverSubject)
            var goes: [UIMenuElement] = [
                UIAction(title: String(localized: "View Details"), image: UIImage(systemName: "info.circle")) { [weak self] _ in
                    guard let self else { return }
                    let detail = MediaDetailViewController(
                        api: api,
                        ratingKey: episode.id,
                        mediaType: episode.mediaType,
                        showRatingKey: episode.grandparentRatingKey ?? showRatingKey,
                        seasonRatingKey: episode.parentRatingKey
                    )
                    navigationController?.pushViewController(detail, animated: true)
                },
            ]
            goes.append(contentsOf: ShareActions.elements(WatchCardOrigin(item: episode), api: api, host: self, card: episode.isWatched))
            return MenuSections.menu([plays, saves, marks, goes]).addingNewWindow(for: episode)
        })
    }
}
