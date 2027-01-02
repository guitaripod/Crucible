import CrucibleCore
import CrucibleMedia
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

final class MediaDetailViewController: CardCollectionViewController {
    enum Section: Int, CaseIterable {
        case hero, actions, progress, links, tracks, overview, translation, genres, ratings, whereToWatch, aliases, fightCard, serverInvite, extras, cast, communityOverview, communityComments, communityActions, details, related
    }

    typealias Fact = DetailFact

    enum Item: Hashable {
        case hero
        case actions
        case progress
        case links
        case tracks
        case overview
        case genres
        case extra(PlexMetadata)
        case castMember(PlexRole)
        case fact(Fact)
        case related(PlexMetadata)
        case community(TraktCommunityDetailBlock.Item)
        case fightSegment(FightSegmentHeading)
        case bout(FightCardSheet.Bout)
        case fightWords(String)
        case serverInvite(ServerInvite)
        case discoveryTranslation
        case discoveryScore(TraktScore.Source)
        case discoveryWatch(Int)
        case discoveryAliases([DiscoveryAlias])
        case discoveryCast(Int)
        case discoveryRelated(DiscoveryItem)
    }

    /// Where the page's title came from: the server, or Trakt with the synthetic key a discovery page is shown under.
    private enum Origin {
        case plex
        case discovery(DiscoveryItem)
    }

    let api: APIClient
    let ratingKey: String
    let mediaType: String
    let showRatingKey: String?
    let seasonRatingKey: String?
    private let origin: Origin
    /// A Discover title's page, whose words come from Trakt; nil on a server title's page.
    var discovery: DiscoveryItem? {
        guard case .discovery(let item) = origin else { return nil }
        return item
    }
    var loadTask: Task<Void, Never>?
    var model: MovieDetailModel?
    /// The page's "More Like This" rail: the server's related titles woven with the ones only Trakt relates.
    var relatedTitles: [RelatedTitle] = []
    var relatedTask: Task<[RelatedTitle]?, Never>?
    lazy var relatedAvailability = DiscoveryCardAvailabilityLoader(api: api)
    /// What Trakt and the sources it collects score this title, once Trakt is connected and the title matched; the hero's
    /// meta line shows them beside Plex's own rating. A discovery title's page takes its list from Trakt's answer instead.
    lazy var scores: [TraktScore] = TraktScores.shared.cached(ratingKey: ratingKey)
    var selectedSubtitleId: Int?
    var selectedAudioTrackId: Int?
    /// Whether the viewer picked audio or subtitles here; until then the screen shows the tracks playback would start with.
    var tracksPicked = false
    var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    var playerCoordinator: PlayerCoordinator?
    private lazy var mediaDrag = MediaDragSource { [weak self] indexPath in self?.related(at: indexPath) }
    private var downloadObserver: UUID?
    var serverState: ServerStateFollower?
    var playback: PlaybackFollower?
    private var isOverviewExpanded = false
    private var lastLayoutWidth: CGFloat = 0
    var loadedFromServer = false
    /// The fight card Crucible Server has for this video, when it is a researched sports event.
    private lazy var fightCard: FightCardSheet? = SportsCards.cached(ratingKey: ratingKey).map { FightCardSheet($0) }
    private var fightCardTask: Task<Void, Never>?
    private var companionWatch: CompanionWatch?
    var subtitlesBeforeSearch: Set<Int>?
    var discoveryDetail: DiscoveryDetail?
    var discoveryModel: DiscoveryDetailModel?
    var availability: DiscoveryAvailability = .unknown
    var watchlisted = false
    var seededCommunity: TraktCommunity.Snapshot?
    var discoveryObservers: [NSObjectProtocol] = []
    var discoveryStateTask: Task<Void, Never>?
    lazy var moreItem: UIBarButtonItem = {
        let item = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: moreMenu())
        item.accessibilityLabel = String(localized: "More")
        return item
    }()
    /// The discovery title's request, always in the bar rather than scroll-revealed: Request, Pending, Open in Crucible.
    lazy var discoveryBarItem: UIBarButtonItem = {
        let state = DiscoveryRequestState(availability)
        let item = VerticalBar.item(title: state.title, symbol: state.symbol) { [weak self] in
            self?.requestOrPlay()
        }
        item.accessibilityLabel = state.title
        VerticalBar.rank(item, .keep)
        return item
    }()
    lazy var rating = RatingCoordinator(
        api: api,
        ratingKey: ratingKey,
        refresh: { [weak self] in self?.reconfigure([.actions]) },
        reload: { [weak self] in self?.loadData() }
    )
    lazy var hero = DetailHeroCoordinator(
        navigationItem: navigationItem,
        heightRatio: heroRatio
    ) { [weak self] in self?.play() }
    /// The title's one press at the foot of a vertical bar; the hero's play control is a custom view, which the bar cannot take.
    lazy var footPlayItem: UIBarButtonItem = {
        let item = VerticalBar.item(title: String(localized: "Play"), symbol: "play.fill") { [weak self] in
            self?.play()
        }
        VerticalBar.rank(item, .keep)
        return item
    }()
    var heroRatio: CGFloat { mediaType == "episode" ? 0.95 : 1.28 }
    /// The title's Trakt community: its pulse, what people say, the comments and Write a Review. A discovery title's block
    /// is seeded from the page's own Trakt answer; a title with no Trakt id has no community, and its block is never loaded.
    lazy var community: TraktCommunityDetailBlock = {
        if let discovery {
            let subject = discovery.communitySubject
                ?? (discovery.kind == .movie ? .movie(id: 0, slug: nil) : .show(id: 0, slug: nil))
            return TraktCommunityDetailBlock(api: api, subject: subject, host: self)
        }
        return TraktCommunityDetailBlock(api: api, ratingKey: ratingKey, host: self)
    }()
    private var coverWatch: CoverWatch?
    /// How long a server may take before a downloaded title's page opens on what is here. One at home answers well within it.
    private static let serverGrace: Duration = .milliseconds(500)
    /// The title as the viewer's covers know it.
    var coverSubject: CoverSubject? { discovery.map { CoverSubject($0) } ?? model?.item.coverSubject }

    init(api: APIClient, ratingKey: String, mediaType: String, showRatingKey: String? = nil, seasonRatingKey: String? = nil) {
        self.api = api
        self.ratingKey = ratingKey
        self.mediaType = mediaType
        self.showRatingKey = showRatingKey
        self.seasonRatingKey = seasonRatingKey
        self.origin = .plex
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    /// The page of an episode the viewer reached in the player, opened on what is known of it so it is there at once.
    convenience init(api: APIClient, reached episode: PlexMetadata, showRatingKey: String?) {
        self.init(api: api, ratingKey: episode.id, mediaType: episode.mediaType, showRatingKey: showRatingKey, seasonRatingKey: episode.parentRatingKey)
        model = MovieDetailModel(item: episode, showRatingKey: showRatingKey, seasonRatingKey: episode.parentRatingKey)
    }

    /// A Discover title's page, shown through the same layout as a server title's: it keeps Trakt's words, scores, cast,
    /// community and related titles, while the synthetic rating key is never sent to the server.
    init(api: APIClient, discovery: DiscoveryItem) {
        self.api = api
        self.ratingKey = "discover.\(discovery.id)"
        self.mediaType = discovery.kind.plexType
        self.showRatingKey = nil
        self.seasonRatingKey = nil
        self.origin = .discovery(discovery)
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.collectionViewLayout = createLayout()
        collectionView.showsVerticalScrollIndicator = false
        collectionView.allowsKeyboardFocus()
        if discovery == nil {
            collectionView.dragDelegate = mediaDrag
        } else {
            collectionView.accessibilityIdentifier = "discover.detail"
        }
        hero.install(on: collectionView)
        updateBarChrome()
        configureDataSource()
        community.onStructureChange = { [weak self] in
            Task { await self?.applySnapshot(animated: true) }
        }
        community.onReconfigure = { [weak self] items in self?.reconfigure(items.map { .community($0) }) }
        community.onConnected = { [weak self] in self?.loadData() }
        coverWatch = CoverWatch { [weak self] in self?.coversChanged() }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (controller: MediaDetailViewController, _: UITraitCollection) in
            controller.reconfigure(controller.dataSource.snapshot().itemIdentifiers)
        }
        VerticalBar.observe(self) { (controller: MediaDetailViewController) in controller.updateBarChrome() }
        if discovery == nil {
            followServerState()
            followPlayback()
            configureRelated()
            if let model { showKnown(model) }
        } else {
            observeDiscoveryChanges()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if discovery == nil {
            MidgarSignals.noteScreen("detail")
        } else {
            MidgarSignals.noteScreen("discover", feature: true)
        }
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        if discovery == nil, downloadObserver == nil {
            downloadObserver = DownloadManager.shared.addObserver { [weak self] event in
                self?.handleDownloadEvent(event)
            }
        }
        guard playback?.settle() != false || !loadedFromServer else { return }
        loadData()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if discovery == nil {
            InstantStart.cool(ratingKey)
        }
        loadTask?.cancel()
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
        discoveryObservers.forEach(NotificationCenter.default.removeObserver)
        discoveryStateTask?.cancel()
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

    private func handleDownloadEvent(_ event: DownloadEvent) {
        guard discovery == nil else { return }
        switch event {
        case .progress(let key, _, _, _) where key != ratingKey:
            return
        default:
            reconfigure([.actions])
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

    private func createLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            guard let section = self?.dataSource?.sectionIdentifier(for: sectionIndex) else { return nil }
            switch section {
            case .hero: return DetailLayout.fullWidth(top: 0, bottom: 0, environment: environment)
            case .actions: return DetailLayout.fullWidth(top: 4, environment: environment)
            case .progress: return DetailLayout.fullWidth(top: 12, environment: environment)
            case .links: return DetailLayout.fullWidth(top: 12, environment: environment)
            case .tracks: return DetailLayout.fullWidth(top: 16, environment: environment)
            case .overview: return DetailLayout.fullWidth(top: 20, environment: environment)
            case .translation: return DetailLayout.rows(top: 0, bottom: Theme.Space.m, header: false, environment: environment)
            case .genres: return DetailLayout.fullWidth(top: 16, environment: environment)
            case .ratings: return DetailLayout.scoreRail(environment)
            case .whereToWatch: return DetailLayout.rows(top: 12, header: true, environment: environment)
            case .aliases: return DetailLayout.chipsRow(top: 12, bottom: Theme.Space.m, header: true, environment: environment)
            case .fightCard: return DetailLayout.fightCard(environment)
            case .serverInvite: return DetailLayout.fullWidth(top: Theme.Space.l, environment: environment)
            case .extras: return DetailLayout.landscapeRail(environment)
            case .cast: return DetailLayout.castRail(environment)
            case .communityOverview: return self?.community.layout(.overview, environment: environment)
            case .communityComments: return self?.community.layout(.comments, environment: environment)
            case .communityActions: return self?.community.layout(.actions, environment: environment)
            case .details: return DetailLayout.factsGrid(environment)
            case .related: return DetailLayout.posterRail(environment)
            }
        }
    }

    private func configureDataSource() {
        if discovery != nil {
            configureDiscoveryDataSource()
        } else {
            configurePlexDataSource()
        }
        configureSectionHeaders()
    }

    private func configurePlexDataSource() {
        let heroReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self, let model = self.model else { return }
            cell.contentConfiguration = self.heroConfiguration(model)
        }
        let actionsReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self, let model = self.model else { return }
            cell.contentConfiguration = self.actionsConfiguration(model)
        }
        let progressReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self, let model = self.model else { return }
            cell.contentConfiguration = Self.progressConfiguration(model)
        }
        let linksReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self, let model = self.model else { return }
            cell.contentConfiguration = self.linksConfiguration(model)
        }
        let tracksReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self, let model = self.model else { return }
            cell.contentConfiguration = self.tracksConfiguration(model)
        }
        let overviewReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self, let model = self.model else { return }
            cell.contentConfiguration = self.overviewConfiguration(model, translationKey: model.item.ratingKey.map { "plex.\($0)" })
        }
        let genresReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            cell.contentConfiguration = DetailChipsConfiguration(chips: self?.model?.item.genres ?? [])
        }
        let extraReg = UICollectionView.CellRegistration<UICollectionViewCell, PlexMetadata> { cell, _, extra in
            cell.contentConfiguration = LandscapeContentConfiguration(
                imagePath: extra.thumb,
                title: extra.title,
                subtitle: DetailExtras.kindName(extra),
                trailingText: DetailFormat.runtime(extra.durationSecs),
                showsPlayChip: true,
                placeholderIcon: "film"
            )
        }
        let castReg = UICollectionView.CellRegistration<UICollectionViewCell, PlexRole> { cell, _, role in
            cell.contentConfiguration = CastContentConfiguration(thumbPath: role.thumb, name: role.tag ?? "", role: role.role)
        }
        let factReg = UICollectionView.CellRegistration<UICollectionViewCell, Fact> { cell, _, fact in
            cell.contentConfiguration = DetailFactConfiguration(key: fact.key, value: fact.value)
        }
        let relatedReg = UICollectionView.CellRegistration<UICollectionViewCell, PlexMetadata> { cell, _, related in
            cell.contentConfiguration = DetailLayout.posterConfiguration(for: related)
            cell.accessibilityIdentifier = "detail.related.plex"
        }
        let discoveryRelatedReg = relatedDiscoveryRegistration()
        let communityReg = UICollectionView.CellRegistration<UICollectionViewCell, TraktCommunityDetailBlock.Item> { [weak self] cell, _, item in
            self?.community.configure(cell, item: item)
        }
        let emptyReg = Self.emptyRegistration()

        let segmentReg = UICollectionView.CellRegistration<FightSegmentCell, FightSegmentHeading> { cell, _, heading in cell.show(heading) }
        let boutReg = UICollectionView.CellRegistration<FightBoutCell, FightCardSheet.Bout> { cell, _, bout in cell.show(bout) }
        let wordsReg = UICollectionView.CellRegistration<FightWordsCell, String> { cell, _, words in cell.show(words) }
        let inviteReg = UICollectionView.CellRegistration<UICollectionViewCell, ServerInvite> { [weak self] cell, _, invite in
            guard let self else { return }
            cell.contentConfiguration = ServerInviteCardConfiguration.standard(invite, from: self) { [weak self] in
                Task { await self?.applySnapshot(animated: true) }
            }
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, indexPath, item in
            switch item {
            case .hero: return cv.dequeueConfiguredReusableCell(using: heroReg, for: indexPath, item: item)
            case .actions: return cv.dequeueConfiguredReusableCell(using: actionsReg, for: indexPath, item: item)
            case .progress: return cv.dequeueConfiguredReusableCell(using: progressReg, for: indexPath, item: item)
            case .links: return cv.dequeueConfiguredReusableCell(using: linksReg, for: indexPath, item: item)
            case .tracks: return cv.dequeueConfiguredReusableCell(using: tracksReg, for: indexPath, item: item)
            case .overview: return cv.dequeueConfiguredReusableCell(using: overviewReg, for: indexPath, item: item)
            case .genres: return cv.dequeueConfiguredReusableCell(using: genresReg, for: indexPath, item: item)
            case .extra(let extra): return cv.dequeueConfiguredReusableCell(using: extraReg, for: indexPath, item: extra)
            case .castMember(let role): return cv.dequeueConfiguredReusableCell(using: castReg, for: indexPath, item: role)
            case .fact(let fact): return cv.dequeueConfiguredReusableCell(using: factReg, for: indexPath, item: fact)
            case .related(let related): return cv.dequeueConfiguredReusableCell(using: relatedReg, for: indexPath, item: related)
            case .discoveryRelated(let entry): return cv.dequeueConfiguredReusableCell(using: discoveryRelatedReg, for: indexPath, item: entry)
            case .community(let community): return cv.dequeueConfiguredReusableCell(using: communityReg, for: indexPath, item: community)
            case .fightSegment(let heading): return cv.dequeueConfiguredReusableCell(using: segmentReg, for: indexPath, item: heading)
            case .bout(let bout): return cv.dequeueConfiguredReusableCell(using: boutReg, for: indexPath, item: bout)
            case .fightWords(let words): return cv.dequeueConfiguredReusableCell(using: wordsReg, for: indexPath, item: words)
            case .serverInvite(let invite): return cv.dequeueConfiguredReusableCell(using: inviteReg, for: indexPath, item: invite)
            case .discoveryTranslation, .discoveryScore, .discoveryWatch, .discoveryAliases, .discoveryCast:
                return cv.dequeueConfiguredReusableCell(using: emptyReg, for: indexPath, item: item)
            }
        }
    }

    /// A cell for the items of the other origin, which a page never emits but its provider must still answer.
    static func emptyRegistration() -> UICollectionView.CellRegistration<UICollectionViewCell, Item> {
        UICollectionView.CellRegistration<UICollectionViewCell, Item> { cell, _, _ in
            cell.contentConfiguration = nil
        }
    }

    private func configureSectionHeaders() {
        let headerReg = UICollectionView.SupplementaryRegistration<UICollectionViewCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, indexPath in
            guard let self, let section = self.dataSource?.sectionIdentifier(for: indexPath.section) else { return }
            cell.contentConfiguration = self.sectionHeaderConfiguration(section)
        }
        dataSource.supplementaryViewProvider = { cv, _, indexPath in
            cv.dequeueConfiguredReusableSupplementary(using: headerReg, for: indexPath)
        }
    }

    private func sectionHeaderConfiguration(_ section: Section) -> SectionHeaderConfiguration {
        var config = SectionHeaderConfiguration()
        switch section {
        case .fightCard: config.title = SportsCardFormat.cardTitle
        case .extras: config.title = DetailExtras.title
        case .cast: config.title = discovery == nil ? String(localized: "Cast & Crew") : DiscoveryCopy.cast
        case .details: config.title = String(localized: "Details")
        case .related: config.title = discovery == nil ? String(localized: "More Like This") : DiscoveryCopy.relatedOnTrakt
        case .communityOverview, .communityComments, .communityActions: config.title = TraktCommunityCopy.title
        case .ratings: config.title = DiscoveryCopy.ratings
        case .whereToWatch: config.title = DiscoveryCopy.whereToWatch
        case .aliases: config.title = String(localized: "Also Known As")
        default: break
        }
        return config
    }

    /// Draws the page again with what the viewer has blurred by now; the community follows on its own.
    private func coversChanged() {
        guard let model else { return }
        reconfigure(dataSource.snapshot().itemIdentifiers.filter { if case .community = $0 { false } else { true } })
        guard discovery == nil else { return refreshDiscoveryMenu() }
        showHeadline(model)
        showArtwork(model)
    }

    /// Shows the title's blurred scores until the app closes.
    func revealScores() {
        coverSubject.map { CoverBook.shared.open(.scores, of: $0) }
    }

    private func heroConfiguration(_ model: MovieDetailModel) -> DetailHeroConfiguration {
        let info = model.heroInfo(trakt: scores)
        return DetailHeroConfiguration(
            eyebrow: info.eyebrow,
            title: info.title,
            meta: info.meta.isEmpty ? nil : DetailFormat.metaLine(info.meta, traits: traitCollection),
            badges: info.badges,
            minimumHeight: hero.minimumHeroCellHeight,
            accessibilityText: info.accessibilityText,
            onReveal: info.meta.coversScores ? { [weak self] in self?.revealScores() } : nil
        )
    }

    func overviewConfiguration(_ model: MovieDetailModel, translationKey: String?) -> DetailOverviewConfiguration {
        let whole = model.item.summary ?? ""
        let topic: CoverTopic = model.isEpisode ? .episodeSynopses : .synopses
        let isCovered = coverSubject.map { CoverBook.shared.covers(topic, of: $0) } ?? false
        let summary = CoverableText(fightCard == nil ? whole : SportsCardFormat.synopsis(whole), isCovered: isCovered).text
        let lines = 4
        let width = DetailLayout.textWidth(in: collectionView.bounds.size)
        return DetailOverviewConfiguration(
            text: summary,
            collapsedLines: lines,
            isExpanded: isOverviewExpanded,
            isTruncatable: DetailOverviewConfiguration.needsTruncation(summary, width: width, lines: lines),
            onToggle: { [weak self] in self?.toggleOverview() },
            translationKey: translationKey,
            onReveal: isCovered ? { [weak self] in self?.coverSubject.map { CoverBook.shared.open(topic, of: $0) } } : nil
        )
    }

    private func actionsConfiguration(_ model: MovieDetailModel) -> DetailActionsConfiguration {
        let item = model.item
        var config = DetailActionsConfiguration()
        config.primaryTitle = model.playTitle
        config.primarySymbol = "play.fill"
        config.primaryAccessibilityLabel = model.playAccessibilityLabel
        config.onPrimary = { [weak self] in self?.play() }
        config.downloadState = DetailDownload.ringState(for: ratingKey)
        config.downloadMenu = DetailDownload.menu(for: item, onPlayOffline: { [weak self] in self?.play() })
        config.onDownload = { [weak self] source in
            guard let self, let model = self.model else { return }
            DetailDownload.performTap(for: model.item, from: self, sourceView: source)
        }
        config.isWatched = item.isWatched
        config.onToggleWatched = { [weak self] in self?.toggleWatched() }
        config.userRating = rating.shown(served: model.userRating)
        config.coversRating = CoverBook.shared.covers(.stars, of: item.coverSubject)
        config.isRatable = loadedFromServer
        config.onRate = { [weak self] source in self?.rate(from: source) }
        return config
    }

    private static func progressConfiguration(_ model: MovieDetailModel) -> DetailProgressConfiguration {
        let progress = model.progress
        return DetailProgressConfiguration(
            progress: progress.fraction,
            text: progress.text,
            accessibilityText: progress.accessibilityText
        )
    }

    private func linksConfiguration(_ model: MovieDetailModel) -> DetailPillsConfiguration {
        var pills: [DetailPillsConfiguration.Pill] = []
        if model.showKey != nil {
            let showTitle = model.item.grandparentTitle
            pills.append(.init(
                title: showTitle ?? String(localized: "Go to Show"),
                symbol: "tv",
                accessibilityLabel: showTitle.map { String(localized: "Go to show, \($0)") } ?? String(localized: "Go to Show"),
                action: { [weak self] in self?.navigateToShow() }
            ))
        }
        for name in model.collectionNames {
            pills.append(.init(
                title: name,
                symbol: "rectangle.stack",
                accessibilityLabel: String(localized: "Part of the \(name) collection"),
                action: { [weak self] in self?.openCollection(named: name) }
            ))
        }
        if model.seasonKey != nil {
            pills.append(.init(title: String(localized: "Next Episode"), symbol: "forward.end.fill", accessibilityLabel: nil, action: { [weak self] in
                self?.goToNextEpisode()
            }))
        }
        return DetailPillsConfiguration(pills: pills)
    }

    func loadData() {
        if let discovery {
            loadDiscovery(discovery)
            return
        }
        loadTask?.cancel()
        if model == nil {
            showDetailSkeleton(.title, heroRatio: heroRatio)
        }
        loadTask = Task { [weak self] in
            guard let self else { return }
            let scoresTask = startScores()
            let standIn = Task { await self.standInForTheServer() }
            defer { standIn.cancel() }
            do {
                let loaded = try await MovieDetailLoader.load(
                    api: api,
                    ratingKey: ratingKey,
                    showRatingKey: showRatingKey,
                    seasonRatingKey: seasonRatingKey
                )
                guard let loaded else {
                    if model == nil { showLoadError(message: DetailMessage.itemUnavailable) }
                    return
                }
                donateActivity(loaded.item)
                loadedFromServer = true
                rating.loaded()
                community.titleName = Self.communityTitle(loaded.item)
                community.coverSubject = loaded.item.coverSubject
                community.load()
                relatedTask?.cancel()
                let relatedTask = startRelated(for: loaded.item)
                let relatedSettled = await settledRelated(relatedTask)
                if let relatedSettled { relatedTitles = relatedSettled }
                let settled = await settleScores(scoresTask)
                await display(loaded)
                if !settled, let scoresTask { finishScores(scoresTask) }
                if let relatedTask, relatedSettled == nil { finishRelated(relatedTask) }
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.error("Detail load failed ratingKey=\(ratingKey): \(error.localizedDescription)", category: .networking)
                if model == nil, let download = DownloadManager.shared.item(for: ratingKey) {
                    await display(download)
                } else if model == nil {
                    showLoadError(message: error.localizedDescription)
                }
            }
        }
    }

    /// Shows what is on this device of a downloaded title whose server takes its time, so a film plays at once on a plane, where the app
    /// only learns after many seconds that nobody answers. The server's page takes its place if it comes.
    private func standInForTheServer() async {
        guard model == nil, let download = DownloadManager.shared.item(for: ratingKey), download.state == .completed else { return }
        try? await Task.sleep(for: Self.serverGrace)
        guard !Task.isCancelled, !loadedFromServer, model == nil else { return }
        await display(download)
    }

    private func display(_ download: DownloadItem) async {
        loadedFromServer = false
        await display(MovieDetailModel(item: download.asPlexMetadata, showRatingKey: showRatingKey, seasonRatingKey: seasonRatingKey))
    }

    private func display(_ model: MovieDetailModel) async {
        self.model = model
        loadFightCard(for: model.item)
        if companionWatch == nil, ServerInvite.suits(model.item) {
            companionWatch = CompanionWatch { [weak self] in
                guard let self, let item = self.model?.item else { return }
                loadFightCard(for: item)
                Task { await self.applySnapshot(animated: true) }
            }
        }
        showHeadline(model)
        let remembered = model.isEpisode ? ShowTrackMemory.languages(forShow: model.showKey, server: ServerBootstrap.savedMachineIdentifier) : nil
        let tracks = model.reconciledTracks(
            audioId: selectedAudioTrackId,
            subtitleId: selectedSubtitleId,
            viewerPicked: tracksPicked,
            remembered: remembered,
            captionLanguage: SystemCaptions.alwaysOnLanguage
        )
        selectedAudioTrackId = tracks.audioId
        selectedSubtitleId = tracks.subtitleId
        selectDownloadedSubtitle(in: model)
        showArtwork(model)
        seedRelated(model)
        await applySnapshot()
        revealLoadedPage()
        warmPlay()
    }

    /// Draws a title before the server was asked for it, or where the viewer has just left it, before this returns.
    func showKnown(_ model: MovieDetailModel) {
        self.model = model
        showHeadline(model)
        showArtwork(model)
        dataSource.apply(pageSnapshot(of: model), animatingDifferences: false)
        dataSource.apply(redrawn(dataSource.snapshot()), animatingDifferences: false)
        hero.scrolled(collectionView)
    }

    private func showHeadline(_ model: MovieDetailModel) {
        title = model.item.visibleTitle
        hero.chrome.setTitle(model.item.visibleTitle)
        (tabBarController as? TabBarController)?.updateWindowTitle()
        hero.chrome.setPlay(label: model.playAccessibilityLabel, available: true)
        footPlayItem.title = model.playTitle
        updateBarChrome()
    }

    private func showArtwork(_ model: MovieDetailModel) {
        let artwork = model.heroArtwork
        hero.backdrop.loadImage(
            path: artwork.path,
            isBackdrop: artwork.isBackdrop,
            offlineRatingKey: DownloadManager.shared.item(for: ratingKey) != nil ? ratingKey : nil
        )
    }

    /// Starts fetching Trakt's scores alongside the page, when Trakt is connected and none are cached.
    private func startScores() -> Task<[TraktScore], Never>? {
        guard TraktAccount.shared.isConnected, scores.isEmpty else { return nil }
        let ratingKey = ratingKey, api = api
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

    func showLoadError(message: String) {
        showDetailLoadError(title: String(localized: "Couldn\u{2019}t Load"), message: message) { [weak self] in self?.loadData() }
    }

    func applySnapshot(animated: Bool = false) async {
        if discovery != nil {
            await applyDiscoverySnapshot(animated: animated)
            return
        }
        guard let model else { return }
        await dataSource.apply(pageSnapshot(of: model), animatingDifferences: animated)
        await dataSource.apply(redrawn(dataSource.snapshot()), animatingDifferences: false)
        hero.scrolled(collectionView)
    }

    private func pageSnapshot(of model: MovieDetailModel) -> NSDiffableDataSourceSnapshot<Section, Item> {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()

        snapshot.appendSections([.hero, .actions])
        snapshot.appendItems([.hero], toSection: .hero)
        snapshot.appendItems([.actions], toSection: .actions)

        if model.hasProgress {
            snapshot.appendSections([.progress])
            snapshot.appendItems([.progress], toSection: .progress)
        }
        if model.hasLinks {
            snapshot.appendSections([.links])
            snapshot.appendItems([.links], toSection: .links)
        }
        if model.hasTracks {
            snapshot.appendSections([.tracks])
            snapshot.appendItems([.tracks], toSection: .tracks)
        }
        if model.hasSummary {
            snapshot.appendSections([.overview])
            snapshot.appendItems([.overview], toSection: .overview)
        }
        if !model.item.genres.isEmpty {
            snapshot.appendSections([.genres])
            snapshot.appendItems([.genres], toSection: .genres)
        }

        appendFightCard(to: &snapshot)

        let extraItems = model.extras.map { Item.extra($0) }
        if !extraItems.isEmpty {
            snapshot.appendSections([.extras])
            snapshot.appendItems(extraItems, toSection: .extras)
        }

        let crewAndCast = model.castAndCrew.map { Item.castMember($0) }
        if !crewAndCast.isEmpty {
            snapshot.appendSections([.cast])
            snapshot.appendItems(crewAndCast, toSection: .cast)
        }

        appendCommunity(to: &snapshot)

        let factItems = model.facts.map { Item.fact($0) }
        if !factItems.isEmpty {
            snapshot.appendSections([.details])
            snapshot.appendItems(factItems, toSection: .details)
        }

        let relatedItems = relatedSnapshotItems
        if !relatedItems.isEmpty {
            snapshot.appendSections([.related])
            snapshot.appendItems(relatedItems, toSection: .related)
        }

        return snapshot
    }

    /// `snapshot` with everything drawn again that the title's own model fills in, which its identifiers do not carry.
    private func redrawn(_ snapshot: NSDiffableDataSourceSnapshot<Section, Item>) -> NSDiffableDataSourceSnapshot<Section, Item> {
        var refreshed = snapshot
        refreshed.reconfigureItems([.hero, .actions, .progress, .links, .tracks, .overview, .genres].filter { refreshed.indexOfItem($0) != nil })
        return refreshed
    }

    /// The fight card of a researched sports event: where it is held, then each part of the card under its heading, the
    /// part this video holds first, then the note about records. An unnamed video with no card has the invitation to
    /// Crucible Server there instead, when one is due.
    private func appendFightCard(to snapshot: inout NSDiffableDataSourceSnapshot<Section, Item>) {
        guard let fightCard, !fightCard.bouts.isEmpty else {
            let invite = model.flatMap { ServerInvite.suits($0.item) ? ServerInvite.current(.video) : nil }
            community.yieldsInvite = invite != nil
            if let invite {
                snapshot.appendSections([.serverInvite])
                snapshot.appendItems([.serverInvite(invite)], toSection: .serverInvite)
            }
            return
        }
        community.yieldsInvite = false
        var items: [Item] = []
        if let place = fightCard.place { items.append(.fightWords(place)) }
        let split = fightCard.segments.count > 1
        for segment in fightCard.segments {
            if split || segment.detail != nil {
                items.append(.fightSegment(FightSegmentHeading(title: segment.title, detail: segment.detail, badge: segment.isThisVideo ? fightCard.thisVideoBadge : nil)))
            }
            items += segment.bouts.map { .bout($0) }
        }
        if let note = fightCard.note { items.append(.fightWords(note)) }
        snapshot.appendSections([.fightCard])
        snapshot.appendItems(items, toSection: .fightCard)
    }

    /// Asks the paired Crucible Server once for the fight card of a researched sports video and shows it when it comes.
    private func loadFightCard(for item: PlexMetadata) {
        guard fightCard == nil, fightCardTask == nil, SportsCards.mayHaveCard(item) else { return }
        let ratingKey = ratingKey
        fightCardTask = Task { [weak self] in
            guard let answer = await SportsCards.card(ratingKey: ratingKey), !Task.isCancelled, let self else { return }
            fightCard = FightCardSheet(answer)
            await applySnapshot(animated: true)
        }
    }

    private func openTape(_ bout: FightCardSheet.Bout) {
        Haptics.selection()
        present(TaleOfTheTapeViewController.sheet(bout: bout, note: fightCard?.note), animated: true)
    }

    /// The Community sections, each only when it has something to show.
    func appendCommunity(to snapshot: inout NSDiffableDataSourceSnapshot<Section, Item>) {
        let parts: [(Section, TraktCommunityDetailBlock.Part)] = [(.communityOverview, .overview), (.communityComments, .comments), (.communityActions, .actions)]
        for (section, part) in parts {
            let items = community.items(in: part)
            guard !items.isEmpty else { continue }
            snapshot.appendSections([section])
            snapshot.appendItems(items.map { .community($0) }, toSection: section)
        }
    }

    /// What the composer and the comment screens call this title: an episode by its show and its own name.
    private static func communityTitle(_ item: PlexMetadata) -> String {
        guard item.type == "episode", let show = item.grandparentTitle else { return item.visibleTitle }
        let code = [item.parentIndex.map { "S\($0)" }, item.index.map { "E\($0)" }].compactMap { $0 }.joined()
        return [show, code.isEmpty ? nil : code, item.visibleTitle].compactMap { $0 }.joined(separator: " · ")
    }

    override func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        if case .community(let item) = dataSource.itemIdentifier(for: indexPath) { community.willDisplay(item) }
        if discovery == nil, case .discoveryRelated(let item) = dataSource.itemIdentifier(for: indexPath) {
            relatedAvailability.resolve([item])
        }
    }

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .related, .extra: return true
        case .bout(let bout): return !bout.tape.isEmpty
        case .castMember(let role): return PersonScreens.canOpen(role)
        case .community(let item): return community.canSelect(item)
        case .discoveryScore(let source): return discoveryScoreIsSelectable(source)
        case .discoveryCast(let index): return discoveryCastIsSelectable(index)
        case .discoveryWatch(let index): return discoveryWatchIsSelectable(index)
        case .discoveryRelated: return true
        default: return false
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        if case .castMember(let role) = dataSource.itemIdentifier(for: indexPath) { PersonScreens.prefetch(role) }
    }

    override func collectionView(_ collectionView: UICollectionView, canFocusItemAt indexPath: IndexPath) -> Bool {
        self.collectionView(collectionView, shouldSelectItemAt: indexPath)
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .related(let related):
            openRelated(related)
        case .castMember(let role):
            let page = PersonScreens.page(api: api, person: role, castmates: model?.castAndCrew ?? [], fromTitle: model.map(\.personContextTitle))
            PersonScreens.push(page, from: self) { [weak self] in PersonScreens.bubble(in: self?.collectionView, at: self?.dataSource.indexPath(for: .castMember(role))) }
        case .extra(let extra):
            playExtra(extra)
        case .bout(let bout):
            openTape(bout)
        case .community(let item):
            community.didSelect(item)
        case .discoveryScore(let source):
            openDiscoveryScore(source)
        case .discoveryCast(let index):
            openDiscoveryPerson(at: index)
        case .discoveryWatch(let index):
            openDiscoveryWatch(at: index)
        case .discoveryRelated(let item):
            DiscoveryActions.open(item, api: api, from: self)
        default:
            break
        }
    }

    private func related(at indexPath: IndexPath) -> PlexMetadata? {
        guard case .related(let related) = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return related
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        if let indexPath = indexPaths.first, case .community(let item) = dataSource.itemIdentifier(for: indexPath) {
            return community.contextMenu(for: item)
        }
        if let indexPath = indexPaths.first, case .discoveryRelated(let item) = dataSource.itemIdentifier(for: indexPath) {
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
                guard let self else { return nil }
                return DiscoveryActions.menu(for: item, api: api, host: self) { [weak self] in
                    guard let self, discovery == nil else { return }
                    refreshRelatedAvailability(for: item)
                }
            })
        }
        guard let indexPath = indexPaths.first, let related = related(at: indexPath) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            guard let self else { return nil }
            var saves = [UIMenuElement]()
            if let watchlist = WatchlistMenu.element(for: related, api: api, host: self) {
                saves.append(watchlist)
            }
            if related.isPlaylistable {
                saves.append(PlaylistMenu.addMenu(for: [related], api: api, host: self))
            }
            var goes = [UIMenuElement]()
            goes.append(UIAction(title: String(localized: "View Details"), image: UIImage(systemName: "info.circle")) { [weak self] _ in
                self?.openRelated(related)
            })
            goes.append(contentsOf: ShareActions.elements(WatchCardOrigin(item: related), api: api, host: self))
            if let open = WindowActivity.openInNewWindowAction(for: related) {
                goes.append(open)
            }
            let marks = CoverMenu.elements(for: related) + ArtworkMenu.elements(for: related, api: api, host: self) { [weak self] in self?.loadData() }
            return MenuSections.menu([saves, marks, goes])
        })
    }

    private func openRelated(_ related: PlexMetadata) {
        navigationController?.pushViewController(DetailRouter.viewController(for: .related(related), api: api), animated: true)
    }

    private func toggleOverview() {
        isOverviewExpanded.toggle()
        reconfigure([.overview], animated: !UIAccessibility.isReduceMotionEnabled)
    }

    /// The hero's play control keeps the navigation bar where the bars run across the screen; down a side edge its place at
    /// the foot of the bar holds a plain item that the system can draw there. A discovery title's bar carries its request
    /// state instead of Play, always, and its foot item matches.
    func updateBarChrome() {
        if discovery != nil {
            let state = discoveryRequestState
            let symbol = UIImage(systemName: state.symbol)
            discoveryBarItem.title = state.title
            discoveryBarItem.image = nil
            discoveryBarItem.accessibilityLabel = state.title
            footPlayItem.title = state.title
            footPlayItem.image = nil
            hero.chrome.setPlay(label: state.title, available: false)
            let vertical = VerticalBar.isPresent(in: traitCollection)
            navigationItem.rightBarButtonItems = vertical ? [moreItem] : [discoveryBarItem, moreItem]
            VerticalBar.show(vertical ? [footPlayItem] : nil, on: self)
            return
        }
        let vertical = VerticalBar.isPresent(in: traitCollection)
        navigationItem.rightBarButtonItems = vertical ? [moreItem] : [hero.chrome.playItem, moreItem]
        VerticalBar.show(vertical ? [footPlayItem] : nil, on: self)
    }
}
