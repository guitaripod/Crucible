import CrucibleCore
import CrucibleDesign
import CrucibleIntelligence
import MidgarCore
import UIKit

/// The Discover page for a title the library lacks, filled from Trakt: a backdrop and hero, request and
/// Trakt watchlist actions, synopsis, translation, genres, scores, cast, community, facts, where to watch,
/// aliases and related titles that each open their own page or menu.
@MainActor
final class TVDiscoveryDetailViewController: TVScreenViewController {
    enum Section: Hashable, Sendable {
        case hero
        case synopsis
        case actions
        case translation
        case genres
        case ratings
        case cast
        case communityPulse
        case communityAspects
        case communityComments
        case details
        case whereToWatch
        case aliases
        case related
    }

    enum Item: Hashable, Sendable {
        case hero
        case synopsis
        case actions
        case translation
        case genres
        case score(TraktScore.Source)
        case cast(Int)
        case communityPulse
        case communityAspect(String)
        case communityComment(Int)
        case communityAction(String)
        case details
        case watch(String)
        case aliases
        case related(String)
    }

    static let heroHeight: CGFloat = 400

    let env: TVAppEnvironment
    let item: DiscoveryItem
    let backdrop = TVBackdropView()
    lazy var loadSlot = makeTaskSlot()
    lazy var stateSlot = makeTaskSlot()
    lazy var watchlistSlot = makeTaskSlot()
    lazy var availabilityLoader = TVDiscoveryAvailabilityLoader(api: env.api)
    var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    var detail: DiscoveryDetail?
    var model: DiscoveryDetailModel?
    var availability: DiscoveryAvailability = .unknown
    var watchlisted = false
    var community: TraktCommunity.Snapshot?
    var revealedComments = Set<Int>()
    var communityBarsAnimated = false
    var hiddenRelatedIDs = Set<String>()
    var hasContent = false
    var backdropTask: Task<Void, Never>?
    var backdropURL: URL?
    var shownTraktStatus: TraktAccount.Status = .disconnected
    nonisolated(unsafe) private var seerrObserver: (any NSObjectProtocol)?
    nonisolated(unsafe) private var watchlistObserver: (any NSObjectProtocol)?
    nonisolated(unsafe) private var communityObserver: (any NSObjectProtocol)?
    nonisolated(unsafe) private var aspectTranslationObserver: (any NSObjectProtocol)?
    nonisolated(unsafe) private var proObserver: UUID?
    nonisolated(unsafe) private var traktObserver: UUID?

    init(env: TVAppEnvironment, item: DiscoveryItem) {
        self.env = env
        self.item = item
        super.init(layout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        backdropTask?.cancel()
        if let seerrObserver { NotificationCenter.default.removeObserver(seerrObserver) }
        if let watchlistObserver { NotificationCenter.default.removeObserver(watchlistObserver) }
        if let communityObserver { NotificationCenter.default.removeObserver(communityObserver) }
        if let aspectTranslationObserver { NotificationCenter.default.removeObserver(aspectTranslationObserver) }
        if let proObserver { Task { @MainActor in ProAccess.shared.stopObserving(proObserver) } }
        if let traktObserver { Task { @MainActor in TraktAccount.shared.stopObserving(traktObserver) } }
    }

    override func installViews() {
        super.installViews()
        backdrop.translatesAutoresizingMaskIntoConstraints = false
        view.insertSubview(backdrop, at: 0)
        NSLayoutConstraint.activate([
            backdrop.topAnchor.constraint(equalTo: view.topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            backdrop.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        collectionView.collectionViewLayout = makeLayout()
        collectionView.accessibilityIdentifier = "discover.detail"
        configureDataSource()
        adopt(dataSource)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = item.title
        availabilityLoader.onResolved = { [weak self] item in
            guard let self, self.detail?.related.contains(where: { $0.id == item.id }) == true else { return }
            self.reconfigure([.related(item.id)])
        }
        observeChanges()
        shownTraktStatus = TraktAccount.shared.status
        loadBackdrop(item.backdropURL)
        reload(freshAvailability: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("discover", feature: true)
    }

    override func initialFocusIndexPath() -> IndexPath? {
        dataSource.indexPath(for: .actions)
    }

    // MARK: - Loading

    var currentItem: DiscoveryItem { detail?.item ?? item }

    var coverSubject: CoverSubject { CoverSubject(currentItem) }

    /// What the title is about, out of focus while the viewer has it blurred.
    var synopsis: CoverableText? {
        let text = (detail?.item.overview ?? item.overview)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return CoverableText(text, isCovered: CoverBook.shared.covers(.synopses, of: coverSubject))
    }

    override func coversChanged() {
        applySnapshot()
    }

    var heroInfo: TVHeroInfo? {
        guard let model else { return nil }
        var info = TVDetailMapping.heroInfo(model.heroInfo, progress: nil)
        info.accent = .trakt
        return info
    }

    func loadBackdrop(_ url: URL?) {
        guard let url, url != backdropURL else { return }
        backdropURL = url
        backdropTask?.cancel()
        backdropTask = Task { [weak self] in
            let image = await RemoteImageLoader.shared.image(at: url)
            guard !Task.isCancelled, let self, let image else { return }
            self.backdrop.show(image: image, animated: self.hasContent)
        }
    }

    func reload(freshAvailability: Bool) {
        if detail == nil { show(state: .loading(title: nil)) }
        if freshAvailability {
            availabilityLoader.forget()
        }
        let loadItem = item
        loadSlot.run { [weak self] in
            guard let self else { return }
            async let detailAnswer = DiscoveryStore.shared.detail(loadItem)
            async let availabilityAnswer = self.discoveryAvailability(for: loadItem, fresh: freshAvailability)
            async let listedAnswer = DiscoveryStore.shared.watchlistContains(loadItem, refresh: freshAvailability)
            do {
                let loaded = try await detailAnswer
                guard !Task.isCancelled else { return }
                self.display(loaded)
                let answer = await availabilityAnswer
                let listed = await listedAnswer
                guard !Task.isCancelled else { return }
                self.availability = answer
                self.watchlisted = listed
                self.reconfigure([.actions])
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.error("Discovery detail load failed id=\(loadItem.id): \(error.localizedDescription)", category: .trakt)
                if self.detail == nil {
                    self.showFailure(message: error.localizedDescription)
                } else {
                    self.presentAlert(title: DiscoveryCopy.loadFailed, message: error.localizedDescription)
                }
            }
        }
    }

    func display(_ loaded: DiscoveryDetail) {
        let needsReveal = isShowingState
        detail = loaded
        let loadedModel = DiscoveryDetailModel(detail: loaded)
        model = loadedModel
        let snapshot = communitySnapshot(from: loaded)
        if snapshot != community { community = snapshot }
        loadBackdrop(loaded.item.backdropURL ?? item.backdropURL)
        availabilityLoader.resolve(loaded.related.filter { !hiddenRelatedIDs.contains($0.id) })
        hasContent = true
        applySnapshot()
        if needsReveal { showContent() }
        if TraktCommunity.shared.isAvailable {
            Task { await TraktCommunity.shared.loadViewerState() }
        }
    }

    func showFailure(message: String) {
        hasContent = false
        detail = nil
        model = nil
        show(state: .error(
            title: DiscoveryCopy.loadFailed,
            message: message,
            retryTitle: String(localized: "Retry", comment: "Button that retries loading the screen")
        ) { [weak self] in
            self?.retry()
        })
    }

    func retry() {
        let current = currentItem
        DiscoveryStore.shared.invalidate(current)
        DiscoveryAvailabilityBook.shared.invalidate(current)
        availabilityLoader.forget()
        hiddenRelatedIDs = []
        reload(freshAvailability: true)
    }

    func refreshPage() {
        let current = currentItem
        DiscoveryStore.shared.invalidate(current)
        DiscoveryAvailabilityBook.shared.invalidate(current)
        if let subject = current.communitySubject {
            TraktCommunity.shared.invalidate(subject)
        }
        availabilityLoader.forget()
        reload(freshAvailability: true)
    }

    func discoveryAvailability(for item: DiscoveryItem, fresh: Bool) async -> DiscoveryAvailability {
        let api = env.api
        if !fresh {
            async let bookAnswer = DiscoveryAvailabilityBook.shared.availability(for: item, api: api)
            async let seerrAnswer = seerrState(for: item, refresh: false)
            let book = await bookAnswer
            let state = await seerrAnswer
            let merged = DiscoveryAvailability.merging(book, seerr: state)
            if !(merged.isOnServer && merged.ratingKey == nil) { return merged }
        }
        return await DiscoveryAvailabilityBook.shared.availability(for: item, api: api, fresh: true)
    }

    func seerrState(for item: DiscoveryItem, refresh: Bool) async -> SeerrTitleState? {
        guard SeerrAccount.shared.isConnected, let tmdb = item.ids.tmdb else { return nil }
        return try? await SeerrTitles.shared.state(tmdbID: tmdb, kind: item.seerrKind, refresh: refresh)
    }

    func refreshState() {
        let current = currentItem
        DiscoveryAvailabilityBook.shared.invalidate(current)
        stateSlot.run { [weak self] in
            guard let self else { return }
            async let availabilityAnswer = self.discoveryAvailability(for: current, fresh: true)
            async let listedAnswer = DiscoveryStore.shared.watchlistContains(current, refresh: true)
            let answer = await availabilityAnswer
            let listed = await listedAnswer
            guard !Task.isCancelled else { return }
            self.availability = answer
            self.watchlisted = listed
            self.reconfigure([.actions])
            self.availabilityLoader.forget()
            if let related = self.detail?.related.filter({ !self.hiddenRelatedIDs.contains($0.id) }) {
                self.availabilityLoader.resolve(related)
            }
        }
    }

    func refreshWatchlist() {
        let current = currentItem
        watchlistSlot.run { [weak self] in
            guard let self else { return }
            let listed = await DiscoveryStore.shared.watchlistContains(current, refresh: true)
            guard !Task.isCancelled, listed != self.watchlisted else { return }
            self.watchlisted = listed
            self.reconfigure([.actions])
        }
    }

    // MARK: - Observers

    func observeChanges() {
        let center = NotificationCenter.default
        seerrObserver = center.addObserver(forName: .seerrRequestsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshState() }
        }
        watchlistObserver = center.addObserver(forName: .traktWatchlistChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshWatchlist() }
        }
        communityObserver = center.addObserver(forName: .traktCommunityChanged, object: nil, queue: .main) { [weak self] note in
            guard let change = note.object as? TraktCommunity.Change else { return }
            MainActor.assumeIsolated { self?.communityChanged(change) }
        }
        aspectTranslationObserver = center.addObserver(forName: .translationChanged, object: nil, queue: .main) { [weak self] note in
            let key = note.object as? String
            MainActor.assumeIsolated {
                guard let self, key == nil || key?.hasPrefix(TraktSentimentsTranslation.prefix) == true,
                      let sentiments = self.community?.sentiments else { return }
                let items = sentiments.good.indices.map { Item.communityAspect("good.\($0)") }
                    + sentiments.bad.indices.map { Item.communityAspect("bad.\($0)") }
                self.reconfigure(items)
            }
        }
        proObserver = ProAccess.shared.observe { [weak self] _ in self?.refreshCommunity() }
        traktObserver = TraktAccount.shared.observe { [weak self] in self?.traktAccountChanged() }
    }

    func traktAccountChanged() {
        let status = TraktAccount.shared.status
        let changed = status != shownTraktStatus
        shownTraktStatus = status
        guard viewIfLoaded?.window != nil else { return }
        if changed {
            if TraktAccount.shared.isConnected {
                refreshPage()
            } else {
                watchlisted = false
                watchlistSlot.cancel()
                reconfigure([.actions])
                applySnapshot()
            }
        } else {
            refreshCommunity()
            refreshWatchlist()
        }
    }

    // MARK: - Layout

    func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, _ in
            guard let self, let section = self.dataSource?.sectionIdentifier(for: index) else { return Self.block(top: 0, bottom: 0) }
            switch section {
            case .hero: return TVShelf.hero(height: Self.heroHeight)
            case .synopsis: return Self.block(top: 0, bottom: TVMetrics.shelfTopInset)
            case .actions: return Self.actionsSection()
            case .translation, .genres, .details, .aliases: return Self.headedBlock()
            case .ratings: return TVShelf.tile(CGSize(width: 360, height: 220), header: true)
            case .cast: return TVShelf.person(header: true)
            case .communityPulse: return Self.communityPulseSection(header: self.communityHeadedSection == .communityPulse)
            case .communityAspects: return TVShelf.chips(header: self.communityHeadedSection == .communityAspects)
            case .communityComments: return Self.communityCommentsSection(header: self.communityHeadedSection == .communityComments)
            case .whereToWatch: return TVShelf.tile(CGSize(width: 430, height: 140), header: true)
            case .related: return TVShelf.poster(header: true)
            }
        }
    }

    static func block(top: CGFloat, bottom: CGFloat, estimated: CGFloat = 160) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(estimated))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: top, leading: 0, bottom: bottom, trailing: 0)
        return section
    }

    static func actionsSection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(TVMetrics.Control.primaryHeight))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(
            top: TVMetrics.shelfTopInset,
            leading: 0,
            bottom: TVMetrics.shelfVerticalInset,
            trailing: 0
        )
        return section
    }

    static func headerItem() -> NSCollectionLayoutBoundarySupplementaryItem {
        NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(TVMetrics.shelfHeaderHeight)),
            elementKind: TVShelf.headerKind,
            alignment: .top
        )
    }

    static func headedBlock() -> NSCollectionLayoutSection {
        let section = block(top: 0, bottom: TVMetrics.shelfTopInset)
        section.boundarySupplementaryItems = [headerItem()]
        return section
    }

    static func communityPulseSection(header: Bool) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(340))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: TVMetrics.shelfTopInset, leading: 0, bottom: TVMetrics.shelfTopInset, trailing: 0)
        if header { section.boundarySupplementaryItems = [headerItem()] }
        return section
    }

    static func communityCommentsSection(header: Bool) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .absolute(TVCommentCardView.size.width), heightDimension: .absolute(TVCommentCardView.size.height))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
        section.interGroupSpacing = TVMetrics.gutter
        section.contentInsets = NSDirectionalEdgeInsets(top: TVMetrics.shelfTopInset, leading: 0, bottom: TVMetrics.shelfBottomInset, trailing: 0)
        if header { section.boundarySupplementaryItems = [headerItem()] }
        return section
    }

    func sectionHeader(at indexPath: IndexPath) -> TVSectionHeader? {
        guard let section = dataSource.sectionIdentifier(for: indexPath.section) else { return nil }
        switch section {
        case .translation: return TVSectionHeader(title: DiscoveryCopy.inYourLanguage)
        case .genres: return TVSectionHeader(title: DiscoveryCopy.genres)
        case .ratings: return TVSectionHeader(title: DiscoveryCopy.ratings)
        case .cast: return TVSectionHeader(title: DiscoveryCopy.cast)
        case .communityPulse, .communityAspects, .communityComments:
            return section == communityHeadedSection ? TVSectionHeader(title: TraktCommunityCopy.title) : nil
        case .details: return TVSectionHeader(title: DiscoveryCopy.details)
        case .whereToWatch: return TVSectionHeader(title: DiscoveryCopy.whereToWatch)
        case .aliases: return TVSectionHeader(title: DiscoveryCopy.alsoKnownAs)
        case .related: return TVSectionHeader(title: DiscoveryCopy.relatedOnTrakt)
        default: return nil
        }
    }

    // MARK: - Snapshot

    static func unique<T: Hashable>(_ items: [T]) -> [T] {
        var seen = Set<T>()
        return items.filter { seen.insert($0).inserted }
    }

    func applySnapshot() {
        guard let dataSource, let detail, let model else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.hero])
        snapshot.appendItems([.hero], toSection: .hero)
        if synopsis != nil {
            snapshot.appendSections([.synopsis])
            snapshot.appendItems([.synopsis], toSection: .synopsis)
        }
        snapshot.appendSections([.actions])
        snapshot.appendItems([.actions], toSection: .actions)
        if model.translation != nil {
            snapshot.appendSections([.translation])
            snapshot.appendItems([.translation], toSection: .translation)
        }
        if !detail.item.displayGenres.isEmpty {
            snapshot.appendSections([.genres])
            snapshot.appendItems([.genres], toSection: .genres)
        }
        if !detail.scores.isEmpty {
            snapshot.appendSections([.ratings])
            let scores = Self.unique(detail.scores.map { Item.score($0.source) })
            snapshot.appendItems(scores, toSection: .ratings)
        }
        if !detail.cast.isEmpty {
            snapshot.appendSections([.cast])
            snapshot.appendItems(detail.cast.indices.map { Item.cast($0) }, toSection: .cast)
        }
        for (section, items) in communitySections() {
            snapshot.appendSections([section])
            snapshot.appendItems(items, toSection: section)
        }
        if !model.facts.isEmpty {
            snapshot.appendSections([.details])
            snapshot.appendItems([.details], toSection: .details)
        }
        if !detail.whereToWatch.isEmpty {
            let watches = Self.unique(detail.whereToWatch.map { Item.watch($0.id) })
            if !watches.isEmpty {
                snapshot.appendSections([.whereToWatch])
                snapshot.appendItems(watches, toSection: .whereToWatch)
            }
        }
        let aliases = detail.aliases.map(\.title).filter { !$0.isEmpty }
        if !aliases.isEmpty {
            snapshot.appendSections([.aliases])
            snapshot.appendItems([.aliases], toSection: .aliases)
        }
        let related = Self.unique(detail.related.filter { !hiddenRelatedIDs.contains($0.id) }.map { Item.related($0.id) })
        if !related.isEmpty {
            snapshot.appendSections([.related])
            snapshot.appendItems(related, toSection: .related)
        }
        dataSource.applyReconfiguringExisting(snapshot)
        refreshHeaders()
    }

    func refreshHeaders() {
        for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: TVShelf.headerKind) {
            (collectionView.supplementaryView(forElementKind: TVShelf.headerKind, at: indexPath) as? TVSectionHeaderView)?
                .configure(sectionHeader(at: indexPath))
        }
    }

    func reconfigure(_ items: [Item]) {
        guard let dataSource else { return }
        var snapshot = dataSource.snapshot()
        let present = items.filter { snapshot.indexOfItem($0) != nil }
        guard !present.isEmpty else { return }
        snapshot.reconfigureItems(present)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: - Data source

    func configureDataSource() {
        let hero = TVHeroCell.registration { [weak self] infoView in
            infoView.configure(self?.heroInfo)
        }
        let synopsis = TVDetailSynopsisCell.registration(
            text: { [weak self] in self?.synopsis },
            onMore: { [weak self] in self?.presentSynopsis() }
        )
        let action = UICollectionView.CellRegistration<TVDiscoveryActionCell, Item> { [weak self] cell, _, _ in
            self?.configureActions(cell)
        }
        let translation = UICollectionView.CellRegistration<TVDiscoveryTextCell, Item> { [weak self] cell, _, _ in
            guard let self, let translation = model?.translation else { return }
            let overview = CoverableText(translation.overview?.trimmingCharacters(in: .whitespacesAndNewlines), isCovered: CoverBook.shared.covers(.synopses, of: coverSubject))
            cell.configure(title: translation.title, body: overview, identifier: "discover.detail.translation")
        }
        let genres = UICollectionView.CellRegistration<TVDiscoveryChipStripCell, Item> { [weak self] cell, _, _ in
            cell.configure(chips: self?.detail?.item.displayGenres ?? [], identifier: "discover.detail.genres")
        }
        let score = UICollectionView.CellRegistration<TVHostCell, Item> { [weak self] cell, _, item in
            guard case .score(let source) = item, let self,
                  let visible = self.detail?.visibleScores, let value = visible.scores.first(where: { $0.source == source }) else { return }
            let card: TVDiscoveryScoreCard
            if let existing = cell.hosted as? TVDiscoveryScoreCard {
                card = existing
            } else {
                card = TVDiscoveryScoreCard()
                card.addAction(UIAction { [weak card] _ in card?.onSelect?() }, for: .primaryActionTriggered)
                cell.host(card)
            }
            card.onSelect = { [weak self] in self?.selectScore(source) }
            card.apply(score: value, showsDistribution: source == .trakt && visible.distribution != nil, isCovered: visible.coversScores)
        }
        let cast = UICollectionView.CellRegistration<TVPersonCell, Item> { [weak self] cell, _, item in
            guard case .cast(let index) = item, let self, let member = self.detail?.cast[safe: index] else { return }
            var card = TVCardItem(id: "cast.\(index)", title: member.name, subtitle: member.character, placeholderSymbol: "person.fill")
            card.artworkURL = member.headshotURL
            cell.configure(with: card)
            cell.accessibilityIdentifier = "discover.detail.cast.\(index)"
            cell.accessibilityTraits = member.id > 0 ? .button : .staticText
        }
        let communityHost = UICollectionView.CellRegistration<TVHostCell, Item> { [weak self] cell, _, item in
            self?.configureCommunity(cell, item: item)
        }
        let aspect = TVChipCell.registration { [weak self] chip in self?.selectAspect(chip.id) }
        let information = TVDetailInformationCell.registration { [weak self] in self?.model?.facts ?? [] }
        let watch = UICollectionView.CellRegistration<TVHostCell, Item> { [weak self] cell, _, item in
            guard case .watch(let id) = item, let self,
                  let discoveryWatch = self.detail?.whereToWatch.first(where: { $0.id == id }) else { return }
            let card: TVDiscoveryWatchCard
            if let existing = cell.hosted as? TVDiscoveryWatchCard {
                card = existing
            } else {
                card = TVDiscoveryWatchCard()
                card.addAction(UIAction { [weak card] _ in
                    guard let card, let item = card.watch else { return }
                    card.onOpen?(item)
                }, for: .primaryActionTriggered)
                cell.host(card)
            }
            card.onOpen = { [weak self] watch in self?.openWatch(watch) }
            card.apply(discoveryWatch, identifier: "discover.detail.watch.\(discoveryWatch.id)")
        }
        let aliases = UICollectionView.CellRegistration<TVDiscoveryTextCell, Item> { [weak self] cell, _, _ in
            let titles = self?.detail?.aliases.map(\.title).filter { !$0.isEmpty } ?? []
            cell.configure(title: nil, body: CoverableText(titles.joined(separator: "  ·  ")), identifier: "discover.detail.aliases")
        }
        let related = UICollectionView.CellRegistration<TVPosterCell, Item> { [weak self] cell, _, item in
            guard case .related(let id) = item, let self, let entry = self.relatedItem(id: id) else { return }
            cell.configure(with: self.relatedCard(for: entry))
            cell.accessibilityIdentifier = "discover.detail.related.\(id)"
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            switch item {
            case .hero:
                return collectionView.dequeueConfiguredReusableCell(using: hero, for: indexPath, item: 0)
            case .synopsis:
                return collectionView.dequeueConfiguredReusableCell(using: synopsis, for: indexPath, item: 0)
            case .actions:
                return collectionView.dequeueConfiguredReusableCell(using: action, for: indexPath, item: item)
            case .translation:
                return collectionView.dequeueConfiguredReusableCell(using: translation, for: indexPath, item: item)
            case .genres:
                return collectionView.dequeueConfiguredReusableCell(using: genres, for: indexPath, item: item)
            case .score:
                return collectionView.dequeueConfiguredReusableCell(using: score, for: indexPath, item: item)
            case .cast:
                return collectionView.dequeueConfiguredReusableCell(using: cast, for: indexPath, item: item)
            case .communityPulse, .communityComment, .communityAction:
                return collectionView.dequeueConfiguredReusableCell(using: communityHost, for: indexPath, item: item)
            case .communityAspect(let id):
                return collectionView.dequeueConfiguredReusableCell(using: aspect, for: indexPath, item: self?.aspectChip(id) ?? TVChipItem(id: id, title: ""))
            case .details:
                return collectionView.dequeueConfiguredReusableCell(using: information, for: indexPath, item: 0)
            case .watch:
                return collectionView.dequeueConfiguredReusableCell(using: watch, for: indexPath, item: item)
            case .aliases:
                return collectionView.dequeueConfiguredReusableCell(using: aliases, for: indexPath, item: item)
            case .related:
                return collectionView.dequeueConfiguredReusableCell(using: related, for: indexPath, item: item)
            }
        }
        let header = TVSectionHeaderView.registration { [weak self] indexPath in
            self?.sectionHeader(at: indexPath)
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    func relatedItem(id: String) -> DiscoveryItem? {
        detail?.related.first { $0.id == id }
    }

    func relatedCard(for entry: DiscoveryItem) -> TVCardItem {
        var card = TVCardItem(
            id: "related.\(entry.id)",
            title: entry.title,
            subtitle: entry.metaLine.isEmpty ? nil : entry.metaLine,
            placeholderSymbol: entry.kind == .movie ? "film" : "tv"
        )
        card.artworkURL = entry.posterURL
        let state = availabilityLoader.state(for: entry)
        if let badge = DiscoveryCopy.badge(state) {
            card.badgeText = badge
            card.badgeTint = TVDiscoveryBadge.tint(for: state)
            card.badgeTrailing = true
        }
        card.rating = entry.visibleRating
        return card
    }

    // MARK: - Actions

    var removeFromWatchlistTitle: String {
        String(localized: "Remove from Trakt Watchlist", comment: "Action that takes a Discover title off the viewer's Trakt watchlist")
    }

    func configureActions(_ cell: TVDiscoveryActionCell) {
        let state = TVDiscoveryRequestState(availability)
        let primary = TVDiscoveryActionItem(
            title: state.title,
            symbol: state.symbol,
            identifier: "discover.detail.action.primary",
            style: .primary,
            handler: { [weak self] in self?.performPrimary() }
        )
        let watchlist = TVDiscoveryActionItem(
            title: watchlisted ? removeFromWatchlistTitle : DiscoveryCopy.addToTraktWatchlist,
            symbol: watchlisted ? "bookmark.fill" : "bookmark",
            identifier: "discover.detail.action.watchlist",
            style: .glass,
            handler: { [weak self] in self?.toggleWatchlist() }
        )
        let trailer: TVDiscoveryActionItem?
        if let url = model?.trailerURL {
            trailer = TVDiscoveryActionItem(
                title: DiscoveryCopy.trailer,
                symbol: "play.rectangle",
                identifier: "discover.detail.action.trailer",
                style: .glass,
                handler: { [weak self] in self?.openTrailer(url) }
            )
        } else {
            trailer = nil
        }
        cell.configure(primary: primary, watchlist: watchlist, trailer: trailer, covers: CoverMenu.menu(for: currentItem))
    }

    func performPrimary() {
        let state = TVDiscoveryRequestState(availability)
        if state.opensSheet {
            TVDiscoveryActions.request(currentItem, env: env, from: self, onChange: { [weak self] in self?.refreshState() })
        } else if state.isOnServer {
            openOnServer()
        }
    }

    func openOnServer() {
        let current = currentItem
        guard let ratingKey = availability.ratingKey else {
            TVDiscoveryActions.open(current, env: env, from: self)
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                guard let local = try await self.env.api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first else {
                    TVDiscoveryActions.open(current, env: self.env, from: self)
                    return
                }
                TVHomeActions(env: self.env, onChange: { [weak self] in self?.refreshState() }).openDetail(local, from: self)
            } catch {
                self.presentAlert(title: String(localized: "Couldn\u{2019}t Load"), message: error.localizedDescription)
            }
        }
    }

    func toggleWatchlist() {
        let current = currentItem
        let wanted = !watchlisted
        watchlisted = wanted
        reconfigure([.actions])
        Task { [weak self] in
            guard let self else { return }
            do {
                try await DiscoveryStore.shared.setWatchlist(wanted, for: current)
            } catch {
                self.watchlisted = !wanted
                self.reconfigure([.actions])
                self.presentAlert(title: TraktCopy.name, message: error.localizedDescription)
            }
        }
    }

    func openTrailer(_ url: URL) {
        TVNavigation.push(TVWebViewController(url: url, title: DiscoveryCopy.trailer), from: self)
    }

    /// Shows the synopsis while it is blurred, else opens the whole of it.
    func presentSynopsis() {
        guard let synopsis else { return }
        guard !synopsis.isCovered else { return CoverBook.shared.open(.synopses, of: coverSubject) }
        present(TVSynopsisViewController(title: heroInfo?.title ?? currentItem.title, text: synopsis.text), animated: TVMotion.animationsEnabled)
    }

    /// Select on a score: shows the scores while they are blurred, else how Trakt's votes spread or the source's own page.
    func selectScore(_ source: TraktScore.Source) {
        guard let detail, let score = detail.scores.first(where: { $0.source == source }) else { return }
        guard !detail.visibleScores.coversScores else { return CoverBook.shared.open(.scores, of: coverSubject) }
        if source == .trakt, detail.distribution != nil {
            TVNavigation.push(TVDiscoveryDistributionViewController(detail: detail), from: self)
        } else if let link = score.link {
            TVNavigation.push(TVWebViewController(url: link, title: TraktCopy.sourceName(source)), from: self)
        }
    }

    func openWatch(_ watch: DiscoveryWatch) {
        guard let url = watch.url else { return }
        TVNavigation.push(TVWebViewController(url: url, title: watch.source), from: self)
    }

    func notInterested(_ entry: DiscoveryItem) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await DiscoveryStore.shared.notInterested(entry)
                if entry.id == self.currentItem.id {
                    TVNavigation.pop(from: self)
                } else {
                    self.hiddenRelatedIDs.insert(entry.id)
                    self.applySnapshot()
                }
            } catch {
                self.presentAlert(title: TraktCopy.name, message: error.localizedDescription)
            }
        }
    }

    // MARK: - Selection and menus

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return false }
        switch item {
        case .related:
            return true
        case .cast(let index):
            return (detail?.cast[safe: index]?.id ?? 0) > 0
        default:
            return false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .related(let id):
            guard let entry = relatedItem(id: id) else { return }
            TVDiscoveryActions.open(entry, env: env, from: self)
        case .cast(let index):
            guard let member = detail?.cast[safe: index], member.id > 0 else { return }
            let person = DiscoveryPerson(
                id: member.id,
                name: member.name,
                biography: member.biography,
                headshotURL: member.headshotURL
            )
            TVNavigation.push(TVScreens.traktPerson(env, person: person), from: self)
        default:
            break
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let item = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return TVContextMenu.configuration(menu: contextMenu(for: item))
    }

    func contextMenu(for item: Item) -> UIMenu? {
        guard case .related(let id) = item, let entry = relatedItem(id: id) else { return nil }
        var extra: [UIMenuElement] = []
        extra.append(UIAction(
            title: String(localized: "Refresh", comment: "Menu item that reads a Discover title again"),
            image: UIImage(systemName: "arrow.clockwise")
        ) { [weak self] _ in
            self?.refreshPage()
        })
        extra.append(UIAction(
            title: DiscoveryCopy.notInterested,
            image: UIImage(systemName: "eye.slash"),
            attributes: .destructive
        ) { [weak self] _ in
            self?.notInterested(entry)
        })
        return TVDiscoveryActions.menu(for: entry, env: env, host: self, extra: extra) { [weak self] in
            self?.refreshState()
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        backdrop.dimming = scrollView.contentOffset.y / Self.heroHeight
    }
}
