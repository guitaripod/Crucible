import CrucibleCore
import CrucibleDesign
import CrucibleIntelligence
import MidgarCore
@preconcurrency import UIKit

/// A Discover title's own page: its backdrop and actions, its story and facts, every score, what Trakt's community says, its
/// cast, where to watch it and what Trakt relates, each part left out when Trakt has nothing for it.
final class DiscoveryDetailViewController: UICollectionViewController {
    private enum Section: Hashable {
        case hero, overview, facts, ratings, pulse, comments, communityActions, cast, whereToWatch, related
    }

    private enum Item: Hashable {
        case hero
        case overview
        case translation
        case fact(String)
        case score(TraktScore.Source)
        case pulse
        case comment(Int)
        case seeComments
        case cast(Int)
        case watch(Int)
        case related(String)
    }

    private struct Fact {
        let label: String
        let value: String
    }

    private let api: APIClient
    private let item: DiscoveryItem
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var sections: [Section] = []
    private var communityHeadingSection: Section?
    private var detail: DiscoveryDetail?
    private var availability: DiscoveryAvailability = .unknown
    private var watchlisted = false
    private var facts: [Fact] = []
    private var revealedComments = Set<Int>()
    private var relatedAvailability: [String: DiscoveryAvailability] = [:]
    private var loadTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var compactButton: UIButton?
    private var compactItem: UIBarButtonItem?

    init(api: APIClient, item: DiscoveryItem) {
        self.api = api
        self.item = item
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        loadTask?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = item.title
        navigationItem.largeTitleDisplayMode = .never
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.accessibilityIdentifier = "discover.detail"
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.collectionViewLayout = makeLayout()
        applyScrollEdgeAppearance()
        configureCompactAction()
        configureDataSource()
        configureRefreshControl()
        observeChanges()
        contentUnavailableConfiguration = DiscoveryDetailSkeletonConfiguration()
        applySnapshot()
        load(refresh: false)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("discover", feature: true)
    }

    // MARK: - Loading

    private func load(refresh: Bool) {
        loadTask?.cancel()
        if detail == nil {
            contentUnavailableConfiguration = DiscoveryDetailSkeletonConfiguration()
        }
        loadTask = Task { [weak self] in
            guard let self else { return }
            async let loadedDetail = DiscoveryStore.shared.detail(self.item)
            async let loadedAvailability = DiscoveryAvailabilityBook.shared.availability(for: self.item, api: self.api)
            async let listed = DiscoveryStore.shared.watchlistContains(self.item)
            async let seerrState = self.seerrState(refresh: refresh)
            let book = await loadedAvailability
            let isListed = await listed
            let state = await seerrState
            let detail: DiscoveryDetail
            do {
                detail = try await loadedDetail
            } catch {
                guard !Task.isCancelled else { return }
                self.collectionView.refreshControl?.endRefreshing()
                if self.detail == nil {
                    self.showFailure(error)
                } else {
                    self.presentSimpleAlert(title: DiscoveryCopy.loadFailed, message: error.localizedDescription)
                }
                return
            }
            guard !Task.isCancelled else { return }
            self.collectionView.refreshControl?.endRefreshing()
            self.detail = detail
            self.availability = Self.merge(book: book, state: state)
            self.watchlisted = isListed
            self.facts = self.makeFacts()
            self.applySnapshot()
            self.applyCompactAction()
            self.revealLoadedPage()
        }
    }

    /// The store keeps no per-title invalidation, so a pull clears what it kept and reads the page again from Trakt.
    private func refresh() {
        DiscoveryStore.shared.forgetAll()
        DiscoveryAvailabilityBook.shared.forgetAll()
        load(refresh: true)
    }

    private func seerrState(refresh: Bool) async -> SeerrTitleState? {
        guard SeerrAccount.shared.isConnected, let tmdb = item.ids.tmdb else { return nil }
        return try? await SeerrTitles.shared.state(tmdbID: tmdb, kind: item.seerrKind, refresh: refresh)
    }

    private static func merge(book: DiscoveryAvailability, state: SeerrTitleState?) -> DiscoveryAvailability {
        guard let state else { return book }
        let fromState = availability(of: state)
        if case .inSeerr(.notRequested) = fromState, book.isOnServer { return book }
        return fromState
    }

    /// Where a Seerr title state puts a title: on the server under its rating key, or in Seerr with the state it reports.
    private static func availability(of state: SeerrTitleState) -> DiscoveryAvailability {
        if let ratingKey = state.ratingKey, state.availability == .available || state.availability == .partiallyAvailable {
            return .onServer(ratingKey: ratingKey)
        }
        return .inSeerr(state.availability)
    }

    private func showFailure(_ error: Error) {
        var configuration = UIContentUnavailableConfiguration.empty()
        configuration.image = UIImage(systemName: "antenna.radiowaves.left.and.right.slash")
        configuration.text = DiscoveryCopy.loadFailed
        configuration.secondaryText = error.localizedDescription
        var button = UIButton.Configuration.filled()
        button.title = String(localized: "Retry", comment: "Button that tries loading a Discover title page again")
        button.baseBackgroundColor = DiscoveryPalette.accent
        button.baseForegroundColor = DiscoveryPalette.onAccent
        button.cornerStyle = .capsule
        configuration.button = button
        configuration.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.load(refresh: true) }
        contentUnavailableConfiguration = configuration
    }

    private func configureRefreshControl() {
        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in self?.refresh() }, for: .valueChanged)
        collectionView.refreshControl = refresh
    }

    private func observeChanges() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .traktWatchlistChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshState() }
            },
            center.addObserver(forName: .seerrRequestsChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshState() }
            },
            center.addObserver(forName: .traktCommunityChanged, object: nil, queue: .main) { [weak self] note in
                let change = note.object as? TraktCommunity.Change
                MainActor.assumeIsolated {
                    guard let self, let change else { return }
                    self.communityChanged(change)
                }
            },
        ]
    }

    private func refreshState() {
        Task { [weak self] in
            guard let self else { return }
            async let answer = DiscoveryAvailabilityBook.shared.availability(for: self.item, api: self.api)
            async let listed = DiscoveryStore.shared.watchlistContains(self.item, refresh: true)
            let state = await self.seerrState(refresh: true)
            let book = await answer
            let isListed = await listed
            guard !Task.isCancelled else { return }
            self.availability = Self.merge(book: book, state: state)
            self.watchlisted = isListed
            self.reconfigure([.hero])
            self.applyCompactAction()
        }
    }

    private func communityChanged(_ change: TraktCommunity.Change) {
        guard let current = detail else { return }
        switch change {
        case .updated(let comment):
            reconfigure([.comment(comment.id)])
        case .removed(let id):
            guard current.comments.contains(where: { $0.id == id }) else { return }
            var updated = current
            updated.comments.removeAll { $0.id == id }
            detail = updated
            applySnapshot()
        case .reactions:
            reconfigure(current.comments.map { Item.comment($0.id) })
        case .posted:
            reconfigure(current.comments.map { Item.comment($0.id) })
        case .viewerState:
            reconfigure(current.comments.map { Item.comment($0.id) })
        case .relationship:
            break
        }
    }

    // MARK: - Layout

    private func applyScrollEdgeAppearance() {
        let clear = UINavigationBarAppearance()
        clear.configureWithTransparentBackground()
        navigationItem.scrollEdgeAppearance = clear
    }

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            guard let self, index < self.sections.count else {
                return Self.rowsSection(environment, top: 0, bottom: Theme.Space.m, header: false)
            }
            return self.layout(for: self.sections[index], environment: environment)
        }
    }

    private func layout(for section: Section, environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        switch section {
        case .hero:
            return heroSection()
        case .overview, .whereToWatch:
            return Self.rowsSection(environment, top: 0, bottom: Theme.Space.m, header: true)
        case .facts:
            return factsSection(environment)
        case .ratings:
            return ratingsSection(environment)
        case .pulse:
            return communityRowSection(section, environment: environment, estimated: 250)
        case .communityActions:
            return communityRowSection(section, environment: environment, estimated: 52)
        case .comments:
            return commentsSection(environment)
        case .cast:
            return DetailLayout.castRail(environment)
        case .related:
            return DetailLayout.posterRail(environment)
        }
    }

    private func heroSection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(520))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = .zero
        return section
    }

    private static func rowsSection(
        _ environment: NSCollectionLayoutEnvironment,
        top: CGFloat,
        bottom: CGFloat,
        header: Bool
    ) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(64))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = Theme.Space.s
        var insets = Theme.sideInsets(environment, maxWidth: Theme.readableWidth)
        insets.top = top
        insets.bottom = bottom
        section.contentInsets = insets
        if header { section.boundarySupplementaryItems = [DetailLayout.header()] }
        return section
    }

    private func factsSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let columns: Int
        switch Theme.Room(environment) {
        case .compact: columns = 2
        case .regular: columns = 3
        case .wide: columns = 4
        }
        let itemSize = NSCollectionLayoutSize(
            widthDimension: .fractionalWidth(1 / CGFloat(columns)),
            heightDimension: .estimated(44)
        )
        let item = NSCollectionLayoutItem(layoutSize: itemSize)
        let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(44))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
        group.interItemSpacing = .fixed(Theme.Space.s)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = Theme.Space.s
        var insets = Theme.sideInsets(environment, maxWidth: Theme.readableWidth)
        insets.top = Theme.Space.xs
        insets.bottom = Theme.Space.m
        section.contentInsets = insets
        section.boundarySupplementaryItems = [DetailLayout.header()]
        return section
    }

    private func ratingsSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let width: CGFloat = Theme.Room(environment) == .compact ? 146 : 162
        let size = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .estimated(98))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuous
        section.interGroupSpacing = Theme.Space.s
        section.contentInsets = Theme.sideInsets(environment)
        section.boundarySupplementaryItems = [DetailLayout.header()]
        return section
    }

    private func communityRowSection(_ section: Section, environment: NSCollectionLayoutEnvironment, estimated: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(estimated))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
        let layoutSection = NSCollectionLayoutSection(group: group)
        layoutSection.contentInsets = DetailLayout.rowInsets(top: 0, bottom: Theme.Space.s, environment: environment)
        if communityHeadingSection == section {
            let header = DetailLayout.header()
            header.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Theme.Space.m, bottom: 0, trailing: Theme.Space.m)
            layoutSection.boundarySupplementaryItems = [header]
        }
        return layoutSection
    }

    private func commentsSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let room = Theme.Room(environment)
        let width: CGFloat = room == .compact ? min(310, environment.container.effectiveContentSize.width - 56) : 340
        let size = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .estimated(260))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .groupPaging
        section.interGroupSpacing = Theme.Space.s
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: room.gutter, bottom: Theme.Space.s, trailing: room.gutter)
        if communityHeadingSection == .comments {
            section.boundarySupplementaryItems = [DetailLayout.header()]
        }
        return section
    }

    // MARK: - Data

    private func applySnapshot() {
        guard let dataSource else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        var built: [Section] = []

        func add(_ section: Section, _ items: [Item]) {
            guard !items.isEmpty else { return }
            snapshot.appendSections([section])
            snapshot.appendItems(items, toSection: section)
            built.append(section)
        }

        add(.hero, [.hero])

        var overviewItems: [Item] = []
        if let overview = detail?.item.overview ?? item.overview, !overview.isEmpty {
            overviewItems.append(.overview)
        }
        if showsTranslation {
            overviewItems.append(.translation)
        }
        add(.overview, overviewItems)

        facts = makeFacts()
        add(.facts, facts.map { .fact($0.label) })

        let scores = detail?.scores ?? []
        add(.ratings, scores.map { .score($0.source) })

        let comments = detail?.comments ?? []
        let commentItems = comments.map { Item.comment($0.id) }
        let showsSeeAll = detail?.subject != nil && (!comments.isEmpty || (detail?.commentCount ?? 0) > 0)
        let showsPulse = hasPulse
        if showsPulse {
            communityHeadingSection = .pulse
        } else if !commentItems.isEmpty {
            communityHeadingSection = .comments
        } else if showsSeeAll {
            communityHeadingSection = .communityActions
        } else {
            communityHeadingSection = nil
        }
        add(.pulse, showsPulse ? [.pulse] : [])
        add(.comments, commentItems)
        add(.communityActions, showsSeeAll ? [.seeComments] : [])

        let cast = detail?.cast ?? []
        add(.cast, cast.indices.map { .cast($0) })

        let watches = detail?.whereToWatch ?? []
        add(.whereToWatch, watches.indices.map { .watch($0) })

        let related = detail?.related ?? []
        var seenRelated = Set<String>()
        let relatedItems = related.compactMap { entry -> Item? in
            seenRelated.insert(entry.id).inserted ? .related(entry.id) : nil
        }
        add(.related, relatedItems)

        sections = built
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func reconfigure(_ items: [Item]) {
        guard let dataSource else { return }
        var snapshot = dataSource.snapshot()
        let present = items.filter { snapshot.indexOfItem($0) != nil }
        guard !present.isEmpty else { return }
        snapshot.reconfigureItems(present)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private var hasPulse: Bool {
        guard let detail, detail.subject != nil else { return false }
        return detail.scores.contains { $0.source == .trakt }
            || detail.distribution != nil
            || !(detail.stats?.isEmpty ?? true)
            || !detail.watching.isEmpty
    }

    private var showsTranslation: Bool {
        guard let translation = detail?.translation else { return false }
        let title = translation.title
        let overview = translation.overview
        let titleDiffers = title.map { $0 != (detail?.item.title ?? item.title) } ?? false
        let overviewDiffers = overview.map { $0 != (detail?.item.overview ?? item.overview ?? "") } ?? false
        return titleDiffers || overviewDiffers
    }

    private func makeFacts() -> [Fact] {
        let target = detail?.item ?? item
        var facts: [Fact] = []
        if let runtime = target.runtimeText {
            facts.append(Fact(label: DiscoveryCopy.runtime, value: runtime))
        }
        if let certification = target.certification, !certification.isEmpty {
            facts.append(Fact(label: DiscoveryCopy.certification, value: certification))
        }
        if let country = target.country, !country.isEmpty {
            facts.append(Fact(label: DiscoveryCopy.country, value: Self.regionName(country)))
        }
        if let language = target.language, !language.isEmpty {
            facts.append(Fact(label: DiscoveryCopy.language, value: Self.languageName(language)))
        }
        if let network = target.network, !network.isEmpty {
            facts.append(Fact(label: DiscoveryCopy.network, value: network))
        }
        if let date = target.kind == .movie ? target.released ?? target.firstAired : target.firstAired ?? target.released {
            let label = target.kind == .movie ? DiscoveryCopy.released : DiscoveryCopy.firstAired
            facts.append(Fact(label: label, value: date.formatted(date: .long, time: .omitted)))
        }
        if target.kind == .show, let airs = Self.airsLine(target) {
            facts.append(Fact(label: DiscoveryCopy.airs, value: airs))
        }
        if let status = target.status, !status.isEmpty {
            facts.append(Fact(label: DiscoveryCopy.status, value: Self.sentenceCase(status)))
        }
        let studios = (detail?.studios ?? []).map(\.name).filter { !$0.isEmpty }
        if !studios.isEmpty {
            facts.append(Fact(label: DiscoveryCopy.studios, value: studios.joined(separator: ", ")))
        }
        return facts
    }

    private static func airsLine(_ item: DiscoveryItem) -> String? {
        let parts = [item.airsDay, item.airsTime].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private static func regionName(_ code: String) -> String {
        guard code.count == 2, let name = Locale.current.localizedString(forRegionCode: code.uppercased()) else {
            return code
        }
        return name
    }

    private static func languageName(_ code: String) -> String {
        guard let name = Locale.current.localizedString(forLanguageCode: code.lowercased()) else {
            return sentenceCase(code)
        }
        return sentenceCase(name)
    }

    private static func sentenceCase(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + String(text.dropFirst())
    }

    // MARK: - Actions

    private var requestState: DiscoveryRequestState {
        DiscoveryRequestState(availability)
    }

    private var trailerURL: URL? {
        guard let videos = detail?.videos else { return nil }
        return (videos.first { $0.kind == "trailer" } ?? videos.first)?.url
    }

    private func performPrimaryAction() {
        if requestState == .onServer, let _ = availability.ratingKey {
            DiscoveryActions.playOnPlex(item, availability: availability, api: api, from: self)
            return
        }
        DiscoveryActions.request(item, api: api, from: self) { [weak self] in self?.refreshState() }
    }

    private func openTrailer() {
        guard let trailerURL else { return }
        Haptics.light()
        UIApplication.shared.open(trailerURL)
    }

    private func openPerson(at index: Int) {
        guard let detail, detail.cast.indices.contains(index) else { return }
        let member = detail.cast[index]
        guard member.id > 0 else { return }
        let person = DiscoveryPerson(
            id: member.id,
            name: member.name,
            biography: member.biography,
            headshotURL: member.headshotURL
        )
        Haptics.selection()
        navigationController?.pushViewController(DiscoveryPersonViewController(api: api, person: person), animated: true)
    }

    private func openRelated(_ identifier: String) {
        guard let related = detail?.related.first(where: { $0.id == identifier }) else { return }
        navigationController?.pushViewController(DiscoveryDetailViewController(api: api, item: related), animated: true)
    }

    private func openWatch(at index: Int) {
        guard let watches = detail?.whereToWatch, watches.indices.contains(index), let url = watches[index].url else { return }
        Haptics.light()
        UIApplication.shared.open(url)
    }

    private func openScore(_ source: TraktScore.Source) {
        guard let detail, let score = detail.scores.first(where: { $0.source == source }) else { return }
        if source == .trakt, detail.distribution != nil {
            presentDistribution()
        } else if let link = score.link {
            Haptics.light()
            UIApplication.shared.open(link)
        }
    }

    private func presentDistribution() {
        guard let distribution = detail?.distribution else { return }
        let sheet = DiscoveryDistributionViewController(distribution: distribution, titleName: item.title)
        let navigation = UINavigationController(rootViewController: sheet)
        navigation.modalPresentationStyle = .pageSheet
        navigation.sheetPresentationController?.detents = [.medium(), .large()]
        navigation.sheetPresentationController?.prefersGrabberVisible = true
        present(navigation, animated: true)
    }

    private func openComments() {
        guard let subject = detail?.subject else { return }
        TraktCommunityScreens.openComments(on: subject, titleName: item.title, from: self)
    }

    private func openThread(_ comment: TraktComment) {
        let isFree = detail?.comments.prefix(TraktCommunity.freeCommentCount).contains { $0.id == comment.id } ?? false
        TraktCommunityScreens.openThread(comment, subject: detail?.subject, titleName: item.title, isFree: isFree, from: self)
    }

    private func revealComment(_ id: Int) {
        revealedComments.insert(id)
        reconfigure([.comment(id)])
    }

    private func notInterestedAction() -> UIAction {
        UIAction(title: DiscoveryCopy.notInterested, image: UIImage(systemName: "eye.slash"), attributes: .destructive) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                do {
                    try await DiscoveryStore.shared.notInterested(self.item)
                    Haptics.success()
                    self.navigationController?.popViewController(animated: true)
                } catch {
                    Haptics.error()
                    self.presentTraktMessage(error.localizedDescription)
                }
            }
        }
    }

    // MARK: - Navigation chrome

    private func configureCompactAction() {
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = DiscoveryPalette.accent
        configuration.baseForegroundColor = DiscoveryPalette.onAccent
        configuration.cornerStyle = .capsule
        configuration.imagePadding = 6
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.footnoteSemibold
            return outgoing
        }
        let button = UIButton(configuration: configuration)
        button.addAction(UIAction { [weak self] _ in self?.performPrimaryAction() }, for: .primaryActionTriggered)
        let barItem = UIBarButtonItem(customView: button)
        barItem.isHidden = true
        navigationItem.rightBarButtonItem = barItem
        compactButton = button
        compactItem = barItem
        applyCompactAction()
    }

    private func applyCompactAction() {
        guard let compactButton else { return }
        let state = requestState
        var configuration = compactButton.configuration
        configuration?.title = state.title
        configuration?.image = UIImage(systemName: state.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        configuration?.baseBackgroundColor = state == .request ? DiscoveryPalette.accent : Theme.Color.surfaceRaised
        configuration?.baseForegroundColor = state == .request ? DiscoveryPalette.onAccent : state.tint
        compactButton.configuration = configuration
        compactButton.accessibilityLabel = state.title
    }

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard let compactItem else { return }
        guard collectionView.numberOfSections > 0, collectionView.numberOfItems(inSection: 0) > 0 else {
            compactItem.isHidden = true
            return
        }
        let heroHeight = collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.frame.height ?? 0
        let shows = scrollView.contentOffset.y > max(180, heroHeight - 180)
        guard compactItem.isHidden == shows else { return }
        compactItem.isHidden = !shows
    }

    // MARK: - Cells

    private func configureDataSource() {
        let hero = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = self.heroConfiguration()
        }
        let text = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, item in
            guard let self else { return }
            switch item {
            case .overview:
                cell.contentConfiguration = DiscoveryParagraphConfiguration(text: self.detail?.item.overview ?? self.item.overview ?? "")
            case .translation:
                cell.contentConfiguration = self.translationConfiguration()
            default:
                break
            }
        }
        let fact = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, item in
            guard let self, case .fact(let label) = item, let fact = self.facts.first(where: { $0.label == label }) else { return }
            cell.contentConfiguration = DiscoveryFactConfiguration(label: fact.label, value: fact.value)
        }
        let score = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, item in
            guard case .score(let source) = item, let self,
                  let score = self.detail?.scores.first(where: { $0.source == source }) else { return }
            var configuration = DiscoveryScoreConfiguration(score: score)
            configuration.highlightsDistribution = source == .trakt && self.detail?.distribution != nil
            cell.contentConfiguration = configuration
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = TraktCopy.accessibilityLabel(score)
            cell.accessibilityHint = configuration.highlightsDistribution
                ? String(localized: "Shows how Trakt's voters spread across the ten points", comment: "Hint on the Trakt score that opens its distribution")
                : nil
            cell.accessibilityTraits = .button
        }
        let pulse = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self, let detail = self.detail else { return }
            var configuration = TraktPulseConfiguration(
                score: detail.scores.first { $0.source == .trakt },
                distribution: detail.distribution,
                stats: detail.stats,
                watching: detail.watching
            )
            configuration.onWatching = { [weak self] in
                guard let self, !detail.watching.isEmpty else { return }
                TraktCommunityScreens.openWatching(detail.watching, titleName: self.item.title, from: self)
            }
            cell.contentConfiguration = configuration
            cell.backgroundConfiguration = .clear()
        }
        let comment = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, item in
            guard let self, case .comment(let id) = item, let comment = self.detail?.comments.first(where: { $0.id == id }) else { return }
            cell.contentConfiguration = self.commentConfiguration(comment)
            cell.accessibilityLabel = TraktCommunityCopy.accessibilityLabel(
                TranslationCenter.shared.displayed(comment),
                hidingSpoilers: !self.revealedComments.contains(id)
            )
            cell.backgroundConfiguration = .clear()
        }
        let seeComments = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            cell.contentConfiguration = DiscoverySeeAllConfiguration(title: TraktCommunityCopy.comments) { [weak self] in
                self?.openComments()
            }
        }
        let cast = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, item in
            guard let self, case .cast(let index) = item, let members = self.detail?.cast, members.indices.contains(index) else { return }
            let member = members[index]
            cell.contentConfiguration = DiscoveryCastConfiguration(member: member)
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = [member.name, member.character].compactMap { $0 }.joined(separator: ", ")
            cell.accessibilityTraits = .button
        }
        let watch = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, item in
            guard let self, case .watch(let index) = item, let watches = self.detail?.whereToWatch, watches.indices.contains(index) else { return }
            let watch = watches[index]
            cell.contentConfiguration = DiscoveryWatchConfiguration(watch: watch)
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = watch.url == nil
                ? watch.source
                : String(localized: "Open on \(watch.source)", comment: "Accessibility label of a streaming service row that opens its link")
            cell.accessibilityTraits = watch.url == nil ? .staticText : .button
        }
        let related = UICollectionView.CellRegistration<DiscoveryPosterCell, Item> { [weak self] cell, _, item in
            guard let self, case .related(let identifier) = item, let entry = self.detail?.related.first(where: { $0.id == identifier }) else { return }
            let answer = self.relatedAvailability[identifier] ?? DiscoveryAvailabilityBook.shared.cached(for: entry) ?? .unknown
            cell.configure(DiscoveryCardConfiguration(
                item: entry,
                availability: Self.cardAvailability(answer),
                width: Theme.Size.posterRailWidth,
                onQuickRequest: { [weak self] in self?.request(entry) }
            ))
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .hero:
                return collectionView.dequeueConfiguredReusableCell(using: hero, for: indexPath, item: item)
            case .overview, .translation:
                return collectionView.dequeueConfiguredReusableCell(using: text, for: indexPath, item: item)
            case .fact:
                return collectionView.dequeueConfiguredReusableCell(using: fact, for: indexPath, item: item)
            case .score:
                return collectionView.dequeueConfiguredReusableCell(using: score, for: indexPath, item: item)
            case .pulse:
                return collectionView.dequeueConfiguredReusableCell(using: pulse, for: indexPath, item: item)
            case .comment:
                return collectionView.dequeueConfiguredReusableCell(using: comment, for: indexPath, item: item)
            case .seeComments:
                return collectionView.dequeueConfiguredReusableCell(using: seeComments, for: indexPath, item: item)
            case .cast:
                return collectionView.dequeueConfiguredReusableCell(using: cast, for: indexPath, item: item)
            case .watch:
                return collectionView.dequeueConfiguredReusableCell(using: watch, for: indexPath, item: item)
            case .related:
                return collectionView.dequeueConfiguredReusableCell(using: related, for: indexPath, item: item)
            }
        }

        let header = UICollectionView.SupplementaryRegistration<UICollectionViewCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, indexPath in
            var configuration = SectionHeaderConfiguration()
            configuration.title = self?.headerTitle(at: indexPath.section) ?? ""
            cell.contentConfiguration = configuration
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private func headerTitle(at index: Int) -> String {
        guard sections.indices.contains(index) else { return "" }
        switch sections[index] {
        case .hero: return ""
        case .overview: return DiscoveryCopy.overview
        case .facts: return DiscoveryCopy.details
        case .ratings: return DiscoveryCopy.ratings
        case .pulse, .comments, .communityActions: return DiscoveryCopy.community
        case .cast: return DiscoveryCopy.cast
        case .whereToWatch: return DiscoveryCopy.whereToWatch
        case .related: return DiscoveryCopy.relatedOnTrakt
        }
    }

    private func heroConfiguration() -> DiscoveryDetailHeroConfiguration {
        var configuration = DiscoveryDetailHeroConfiguration(
            item: item,
            detail: detail,
            availability: availability,
            watchlisted: watchlisted,
            trailer: trailerURL,
            canPlay: availability.ratingKey != nil,
            topInset: view.safeAreaInsets.top + 52,
            menu: DiscoveryActions.menu(for: item, api: api, host: self, extra: [notInterestedAction()]) { [weak self] in
                self?.refreshState()
            }
        )
        configuration.onPrimary = { [weak self] in self?.performPrimaryAction() }
        configuration.onWatchlist = { [weak self] in
            guard let self else { return }
            DiscoveryActions.toggleWatchlist(self.item, from: self) { [weak self] in self?.refreshState() }
        }
        configuration.onPlay = { [weak self] in
            guard let self else { return }
            DiscoveryActions.playOnPlex(self.item, availability: self.availability, api: self.api, from: self)
        }
        configuration.onTrailer = { [weak self] in self?.openTrailer() }
        return configuration
    }

    private func translationConfiguration() -> DiscoveryTranslationConfiguration {
        let translation = detail?.translation
        let target = detail?.item ?? item
        let title = translation?.title.flatMap { $0 == target.title ? nil : $0 }
        let overview = translation?.overview.flatMap { $0 == (target.overview ?? "") ? nil : $0 }
        return DiscoveryTranslationConfiguration(title: title, overview: overview)
    }

    private func commentConfiguration(_ comment: TraktComment) -> TraktCommentConfiguration {
        let community = TraktCommunity.shared
        var configuration = TraktCommentConfiguration(comment: comment, style: .card)
        configuration.isMine = community.isMine(comment)
        configuration.isRevealed = revealedComments.contains(comment.id)
        configuration.isLiked = community.isLiked(comment.id)
        configuration.summary = community.cachedSummary(comment.id)
        configuration.mine = community.reactions(of: comment.id)
        configuration.onLike = { [weak self] in
            guard let self else { return }
            TraktCommunityScreens.toggleLike(comment, from: self)
        }
        configuration.onReplies = { [weak self] in self?.openThread(comment) }
        configuration.onReact = { [weak self] reaction in
            guard let self else { return }
            TraktCommunityScreens.toggleReaction(reaction, on: comment.id, from: self)
        }
        configuration.onReveal = { [weak self] in self?.revealComment(comment.id) }
        configuration.onOpen = { [weak self] in self?.openThread(comment) }
        configuration.onAuthor = { [weak self] in
            guard let self else { return }
            TraktCommunityScreens.openMember(comment.user, from: self)
        }
        return configuration
    }

    private func request(_ entry: DiscoveryItem) {
        DiscoveryActions.request(entry, api: api, from: self) { [weak self] in
            guard let self else { return }
            self.refreshState()
            self.relatedAvailability[entry.id] = nil
            self.reconfigure([.related(entry.id)])
            self.loadRelatedAvailability(entry.id)
        }
    }

    /// A card's badge says nothing while nobody has asked: Seerr's "Not Requested" is the absence of a state, not a state.
    private static func cardAvailability(_ availability: DiscoveryAvailability) -> DiscoveryAvailability {
        if case .inSeerr(.notRequested) = availability { return .notAvailable }
        return availability
    }

    // MARK: - Selection

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return false }
        switch item {
        case .score(let source): return scoreIsSelectable(source)
        case .cast: return true
        case .watch(let index): return watchURL(at: index) != nil
        case .related: return true
        default: return false
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        collectionView.deselectItem(at: indexPath, animated: true)
        switch item {
        case .score(let source): openScore(source)
        case .cast(let index): openPerson(at: index)
        case .watch(let index): openWatch(at: index)
        case .related(let identifier): openRelated(identifier)
        default: break
        }
    }

    private func scoreIsSelectable(_ source: TraktScore.Source) -> Bool {
        guard let detail, let score = detail.scores.first(where: { $0.source == source }) else { return false }
        return (source == .trakt && detail.distribution != nil) || score.link != nil
    }

    private func watchURL(at index: Int) -> URL? {
        guard let watches = detail?.whereToWatch, watches.indices.contains(index) else { return nil }
        return watches[index].url
    }

    override func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .related(let identifier):
            loadRelatedAvailability(identifier)
        case .comment(let id):
            loadCommentSummary(id)
        default:
            break
        }
    }

    private func loadRelatedAvailability(_ identifier: String) {
        guard relatedAvailability[identifier] == nil,
              let entry = detail?.related.first(where: { $0.id == identifier }),
              DiscoveryAvailabilityBook.shared.cached(for: entry) == nil else { return }
        relatedAvailability[identifier] = .unknown
        Task { [weak self] in
            guard let self else { return }
            let answer = await DiscoveryAvailabilityBook.shared.availability(for: entry, api: self.api)
            guard answer != .unknown else { return }
            self.relatedAvailability[identifier] = answer
            self.reconfigure([.related(identifier)])
        }
    }

    private func loadCommentSummary(_ id: Int) {
        guard TraktCommunity.shared.cachedSummary(id) == nil else { return }
        Task { [weak self] in
            guard await TraktCommunity.shared.summary(for: id) != nil else { return }
            self?.reconfigure([.comment(id)])
        }
    }
}

// MARK: - Hero

/// The title's backdrop, poster, name, score and the actions a viewer takes from its page.
struct DiscoveryDetailHeroConfiguration: UIContentConfiguration {
    var item: DiscoveryItem
    var detail: DiscoveryDetail?
    var availability: DiscoveryAvailability
    var watchlisted: Bool
    var trailer: URL?
    var canPlay: Bool
    var topInset: CGFloat
    var menu: UIMenu?
    var onPrimary: () -> Void
    var onWatchlist: () -> Void
    var onPlay: () -> Void
    var onTrailer: () -> Void

    init(
        item: DiscoveryItem,
        detail: DiscoveryDetail?,
        availability: DiscoveryAvailability,
        watchlisted: Bool,
        trailer: URL?,
        canPlay: Bool,
        topInset: CGFloat = 64,
        menu: UIMenu?,
        onPrimary: @escaping () -> Void = {},
        onWatchlist: @escaping () -> Void = {},
        onPlay: @escaping () -> Void = {},
        onTrailer: @escaping () -> Void = {}
    ) {
        self.item = item
        self.detail = detail
        self.availability = availability
        self.watchlisted = watchlisted
        self.trailer = trailer
        self.canPlay = canPlay
        self.topInset = topInset
        self.menu = menu
        self.onPrimary = onPrimary
        self.onWatchlist = onWatchlist
        self.onPlay = onPlay
        self.onTrailer = onTrailer
    }

    func makeContentView() -> UIView & UIContentView {
        DiscoveryDetailHeroContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryDetailHeroConfiguration {
        self
    }
}

final class DiscoveryDetailHeroContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private static let inset: CGFloat = Theme.Space.m + 4
    private static let wideInset: CGFloat = 28

    private let imageView = UIImageView()
    private let placeholderView = UIImageView()
    private let fadeView = DiscoveryHeroFadeView()
    private let availabilitySlot = UIView()
    private let posterView = UIImageView()
    private let eyebrowLabel = UILabel()
    private let titleLabel = UILabel()
    private let taglineLabel = UILabel()
    private let metaLabel = UILabel()
    private let genresLabel = UILabel()
    private let scoreSlot = UIView()
    private let primaryButton = UIButton()
    private let playButton = UIButton()
    private let progressView = UIProgressView(progressViewStyle: .default)
    private let watchlistButton: UIButton
    private let trailerButton: UIButton
    private let moreButton: UIButton
    private let primaryRow = UIStackView()
    private let iconRow = UIStackView()
    private let actionStack = UIStackView()
    private let textStack = UIStackView()
    private let contentRow = UIStackView()
    private var contentLeading: NSLayoutConstraint?
    private var contentTrailing: NSLayoutConstraint?
    private var posterWidth: NSLayoutConstraint?
    private var availabilityTop: NSLayoutConstraint?
    private var contentTop: NSLayoutConstraint?
    private var imageTask: Task<Void, Never>?
    private var posterTask: Task<Void, Never>?
    private var currentBackdrop: URL?
    private var currentPoster: URL?
    private var onPrimary: (() -> Void)?
    private var onWatchlist: (() -> Void)?
    private var onPlay: (() -> Void)?
    private var onTrailer: (() -> Void)?

    init(configuration: DiscoveryDetailHeroConfiguration) {
        self.configuration = configuration
        watchlistButton = DiscoveryStyle.iconButton(
            symbol: "bookmark",
            accessibilityLabel: String(localized: "Add to Trakt Watchlist", comment: "Button that saves a Discover title to the Trakt watchlist")
        )
        trailerButton = DiscoveryStyle.iconButton(symbol: "play.rectangle", accessibilityLabel: DiscoveryCopy.trailer)
        moreButton = DiscoveryStyle.iconButton(
            symbol: "ellipsis",
            accessibilityLabel: String(localized: "More", comment: "Button that opens the rest of a Discover title's actions")
        )
        super.init(frame: .zero)
        preferContentHeight()
        setupViews()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        imageTask?.cancel()
        posterTask?.cancel()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updatePosterVisibility()
    }

    private func setupViews() {
        backgroundColor = Theme.Color.canvas

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = Theme.Color.surfaceRaised
        imageView.ignoreIntrinsicSize()

        placeholderView.image = UIImage(systemName: "film")
        placeholderView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 40, weight: .light)
        placeholderView.tintColor = Theme.Color.labelTertiary
        placeholderView.contentMode = .center

        posterView.contentMode = .scaleAspectFill
        posterView.clipsToBounds = true
        posterView.layer.cornerRadius = Theme.Radius.s
        posterView.layer.cornerCurve = .continuous
        posterView.layer.borderWidth = 1
        posterView.layer.borderColor = Theme.Color.artHairline.cgColor
        posterView.backgroundColor = Theme.Color.surfaceRaised
        posterView.isHidden = true

        eyebrowLabel.attributedText = NSAttributedString(
            string: TraktCopy.name.uppercased(),
            attributes: [.font: DiscoveryType.eyebrow, .foregroundColor: DiscoveryPalette.accent, .kern: 1.4]
        )
        eyebrowLabel.isAccessibilityElement = false

        titleLabel.font = DiscoveryType.heroTitle
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 3
        titleLabel.layer.shadowColor = UIColor.black.cgColor
        titleLabel.layer.shadowOpacity = 0.4
        titleLabel.layer.shadowRadius = 5
        titleLabel.layer.shadowOffset = .zero

        taglineLabel.font = Theme.Font.scaled(.subheadline, UIFont.italicSystemFont(ofSize: 15), maximum: 24)
        taglineLabel.adjustsFontForContentSizeCategory = true
        taglineLabel.textColor = UIColor.white.withAlphaComponent(0.86)
        taglineLabel.numberOfLines = 2
        taglineLabel.isHidden = true

        metaLabel.font = DiscoveryType.heroMeta
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.textColor = UIColor.white.withAlphaComponent(0.9)
        metaLabel.numberOfLines = 2

        genresLabel.font = DiscoveryType.shelfSubtitle
        genresLabel.adjustsFontForContentSizeCategory = true
        genresLabel.textColor = UIColor.white.withAlphaComponent(0.72)
        genresLabel.numberOfLines = 2
        genresLabel.isHidden = true

        scoreSlot.isAccessibilityElement = false
        scoreSlot.setContentHuggingPriority(.required, for: .horizontal)

        configureButtons()
        configureRows()
        configureText()

        [imageView, placeholderView, fadeView, availabilitySlot, contentRow].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }

        let backdropHeight = imageView.heightAnchor.constraint(equalTo: imageView.widthAnchor, multiplier: 0.66)
        backdropHeight.priority = UILayoutPriority(750)
        let contentLeading = contentRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset)
        let contentTrailing = contentRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.inset)
        let availabilityTop = availabilitySlot.topAnchor.constraint(equalTo: topAnchor, constant: 76)
        let contentTop = contentRow.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 88)
        self.contentLeading = contentLeading
        self.contentTrailing = contentTrailing
        self.availabilityTop = availabilityTop
        self.contentTop = contentTop

        let posterWidth = posterView.widthAnchor.constraint(equalToConstant: 132)
        self.posterWidth = posterWidth
        NSLayoutConstraint.activate([
            posterWidth,
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            backdropHeight,

            placeholderView.centerXAnchor.constraint(equalTo: imageView.centerXAnchor),
            placeholderView.topAnchor.constraint(equalTo: imageView.topAnchor, constant: 96),

            fadeView.topAnchor.constraint(equalTo: imageView.topAnchor),
            fadeView.leadingAnchor.constraint(equalTo: imageView.leadingAnchor),
            fadeView.trailingAnchor.constraint(equalTo: imageView.trailingAnchor),
            fadeView.bottomAnchor.constraint(equalTo: imageView.bottomAnchor),

            availabilityTop,
            availabilitySlot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -(Self.inset)),
            availabilitySlot.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: Self.inset),

            contentLeading,
            contentTrailing,
            contentRow.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.l),
            contentTop,

            posterView.heightAnchor.constraint(equalTo: posterView.widthAnchor, multiplier: Theme.Size.posterAspect),
        ])

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: DiscoveryDetailHeroContentView, _: UITraitCollection) in
            view.updateActionLayout()
        }
        updateActionLayout()
    }

    private func configureButtons() {
        primaryButton.isPointerInteractionEnabled = true
        primaryButton.setContentHuggingPriority(.required, for: .horizontal)
        primaryButton.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        primaryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.primaryButtonHeight).isActive = true
        primaryButton.addAction(UIAction { [weak self] _ in self?.onPrimary?() }, for: .primaryActionTriggered)

        playButton.isPointerInteractionEnabled = true
        playButton.setContentHuggingPriority(.required, for: .horizontal)
        playButton.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        playButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.minTarget).isActive = true
        playButton.addAction(UIAction { [weak self] _ in self?.onPlay?() }, for: .primaryActionTriggered)
        DiscoveryStyle.applySecondary(playButton, title: DiscoveryCopy.playingOnPlex, symbol: "play.fill")
        playButton.accessibilityLabel = DiscoveryCopy.playingOnPlex

        progressView.trackTintColor = UIColor.white.withAlphaComponent(0.24)
        progressView.progressTintColor = DiscoveryPalette.accent
        progressView.isHidden = true
        progressView.heightAnchor.constraint(equalToConstant: 4).isActive = true

        watchlistButton.addAction(UIAction { [weak self] _ in self?.onWatchlist?() }, for: .primaryActionTriggered)
        trailerButton.addAction(UIAction { [weak self] _ in self?.onTrailer?() }, for: .primaryActionTriggered)
        moreButton.showsMenuAsPrimaryAction = true
    }

    private func configureRows() {
        let primarySpacer = UIView()
        primarySpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        primaryRow.axis = .horizontal
        primaryRow.alignment = .center
        primaryRow.spacing = Theme.Space.s
        primaryRow.addArrangedSubview(primaryButton)
        primaryRow.addArrangedSubview(playButton)
        primaryRow.addArrangedSubview(primarySpacer)

        let iconSpacer = UIView()
        iconSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        iconRow.axis = .horizontal
        iconRow.alignment = .center
        iconRow.spacing = Theme.Space.xs
        iconRow.addArrangedSubview(watchlistButton)
        iconRow.addArrangedSubview(trailerButton)
        iconRow.addArrangedSubview(moreButton)
        iconRow.addArrangedSubview(iconSpacer)

        actionStack.axis = .vertical
        actionStack.alignment = .fill
        actionStack.spacing = Theme.Space.xs
        actionStack.addArrangedSubview(primaryRow)
        actionStack.addArrangedSubview(progressView)
        actionStack.addArrangedSubview(iconRow)
        actionStack.setCustomSpacing(Theme.Space.s, after: progressView)
    }

    private func configureText() {
        let scoreRow = UIStackView(arrangedSubviews: [scoreSlot, metaLabel, UIView()])
        scoreRow.axis = .horizontal
        scoreRow.alignment = .center
        scoreRow.spacing = Theme.Space.xs
        scoreRow.arrangedSubviews.last?.setContentHuggingPriority(.defaultLow, for: .horizontal)

        textStack.axis = .vertical
        textStack.alignment = .fill
        textStack.spacing = 6
        textStack.addArrangedSubview(eyebrowLabel)
        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(taglineLabel)
        textStack.addArrangedSubview(scoreRow)
        textStack.addArrangedSubview(genresLabel)
        textStack.addArrangedSubview(actionStack)
        textStack.setCustomSpacing(10, after: eyebrowLabel)
        textStack.setCustomSpacing(10, after: taglineLabel)
        textStack.setCustomSpacing(Theme.Space.m, after: genresLabel)
        textStack.setCustomSpacing(Theme.Space.s, after: scoreRow)

        contentRow.axis = .horizontal
        contentRow.alignment = .bottom
        contentRow.spacing = Theme.Space.m
        contentRow.addArrangedSubview(posterView)
        contentRow.addArrangedSubview(textStack)
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textStack.setContentCompressionResistancePriority(.required, for: .vertical)
        [eyebrowLabel, titleLabel, taglineLabel, metaLabel, genresLabel, actionStack].forEach {
            $0.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        textStack.widthAnchor.constraint(lessThanOrEqualToConstant: Theme.readableWidth).isActive = true
    }

    private func apply() {
        guard let config = configuration as? DiscoveryDetailHeroConfiguration else { return }
        onPrimary = config.onPrimary
        onWatchlist = config.onWatchlist
        onPlay = config.onPlay
        onTrailer = config.onTrailer

        let target = config.detail?.item ?? config.item
        titleLabel.text = target.title
        taglineLabel.text = target.tagline
        taglineLabel.isHidden = (target.tagline ?? "").isEmpty
        metaLabel.text = Self.metaLine(target)
        metaLabel.isHidden = (metaLabel.text ?? "").isEmpty
        genresLabel.text = target.displayGenres.prefix(3).joined(separator: " · ")
        genresLabel.isHidden = target.genres.isEmpty
        availabilityTop?.constant = config.topInset + 12
        contentTop?.constant = config.topInset + 12

        applyScore(target)
        applyAvailability(config.availability)
        applyPrimary(config)
        applyWatchlist(config.watchlisted)
        applyTrailer(config.trailer)
        applyMenu(config.menu)
        loadArtwork(target)
    }

    private func applyScore(_ item: DiscoveryItem) {
        scoreSlot.subviews.forEach { $0.removeFromSuperview() }
        scoreSlot.isAccessibilityElement = false
        guard let text = DiscoveryCopy.rating(item.rating) else { return }
        let pill = DiscoveryStyle.ratingPill(text)
        scoreSlot.addSubview(pill)
        pill.pinEdges(to: scoreSlot)
        scoreSlot.accessibilityLabel = String(
            localized: "\(Int((item.rating ?? 0) * 10)) percent on Trakt",
            comment: "A Trakt score read aloud on a Discover title page, e.g. 84 percent on Trakt"
        )
        scoreSlot.isAccessibilityElement = true
    }

    private func applyAvailability(_ availability: DiscoveryAvailability) {
        availabilitySlot.subviews.forEach { $0.removeFromSuperview() }
        availabilitySlot.isAccessibilityElement = false
        if case .inSeerr(.notRequested) = availability { return }
        guard let text = DiscoveryCopy.badge(availability) else { return }
        let tint = DiscoveryRequestState(availability).tint
        let pill = DiscoveryStyle.availabilityPill(text, color: tint)
        availabilitySlot.addSubview(pill)
        pill.pinEdges(to: availabilitySlot)
        availabilitySlot.isAccessibilityElement = true
        availabilitySlot.accessibilityLabel = text
    }

    private func applyPrimary(_ config: DiscoveryDetailHeroConfiguration) {
        let state = DiscoveryRequestState(config.availability)
        if state == .request {
            DiscoveryStyle.applyPrimary(primaryButton, title: state.title, symbol: "plus")
        } else {
            DiscoveryStyle.applySecondary(primaryButton, title: state.title, symbol: state.symbol)
        }
        primaryButton.accessibilityLabel = state.title
        primaryButton.accessibilityHint = state.opensSheet
            ? String(localized: "Opens the request sheet", comment: "Hint on a Discover request button that opens Seerr's request sheet")
            : nil
        if let progress = state.progress {
            progressView.isHidden = false
            progressView.progress = Float(progress)
        } else {
            progressView.isHidden = true
        }
        playButton.isHidden = !config.canPlay
        playButton.accessibilityHint = String(localized: "Opens this title on your server", comment: "Hint on a Discover button that opens a title already on the server")
    }

    private func applyWatchlist(_ watchlisted: Bool) {
        var configuration = watchlistButton.configuration
        configuration?.image = UIImage(systemName: watchlisted ? "bookmark.fill" : "bookmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium))
        configuration?.baseForegroundColor = watchlisted ? DiscoveryPalette.accent : Theme.Color.label
        watchlistButton.configuration = configuration
        watchlistButton.accessibilityLabel = watchlisted ? Self.removeWatchlistTitle : DiscoveryCopy.addToTraktWatchlist
        watchlistButton.accessibilityValue = watchlisted
            ? String(localized: "On your watchlist", comment: "Accessibility value of a filled watchlist button")
            : String(localized: "Not on your watchlist", comment: "Accessibility value of an empty watchlist button")
    }

    private func applyTrailer(_ url: URL?) {
        trailerButton.isHidden = url == nil
    }

    private func applyMenu(_ menu: UIMenu?) {
        moreButton.menu = menu
        moreButton.isHidden = menu == nil
    }

    private func loadArtwork(_ item: DiscoveryItem) {
        loadBackdrop(item.backdropURL ?? item.posterURL)
        loadPoster(item.posterURL)
    }

    private func loadBackdrop(_ url: URL?) {
        guard url != currentBackdrop else { return }
        currentBackdrop = url
        imageTask?.cancel()
        imageView.image = nil
        placeholderView.isHidden = false
        guard let url else { return }
        imageTask = Task { [weak self] in
            let image = await RemoteImageLoader.shared.image(at: url)
            guard !Task.isCancelled, let self, let image else { return }
            self.placeholderView.isHidden = true
            if UIAccessibility.isReduceMotionEnabled {
                self.imageView.image = image
            } else {
                UIView.transition(with: self.imageView, duration: 0.25, options: .transitionCrossDissolve) {
                    self.imageView.image = image
                }
            }
        }
    }

    private func loadPoster(_ url: URL?) {
        guard url != currentPoster else { return }
        currentPoster = url
        posterTask?.cancel()
        posterView.image = nil
        guard let url else { return }
        posterTask = Task { [weak self] in
            let image = await RemoteImageLoader.shared.image(at: url)
            guard !Task.isCancelled, let self, let image else { return }
            self.posterView.image = image
        }
    }

    private func updatePosterVisibility() {
        let wide = Theme.Room(width: bounds.width) != .compact
        contentLeading?.constant = wide ? Self.wideInset : Self.inset
        contentTrailing?.constant = -(wide ? Self.wideInset : Self.inset)
        posterWidth?.constant = wide ? 132 : 96
        posterView.isHidden = false
    }

    private func updateActionLayout() {
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        primaryRow.axis = large ? .vertical : .horizontal
        primaryRow.alignment = large ? .leading : .center
    }

    private static var removeWatchlistTitle: String {
        String(localized: "Remove from Trakt Watchlist", comment: "Action that takes a Discover title off the viewer's Trakt watchlist")
    }

    private static func metaLine(_ item: DiscoveryItem) -> String {
        var parts: [String] = []
        if let year = item.year { parts.append(String(year)) }
        if let runtime = item.runtimeText { parts.append(runtime) }
        if let certification = item.certification, !certification.isEmpty { parts.append(certification) }
        return parts.joined(separator: " · ")
    }
}

/// The hero's fade into the canvas, resolved again for each interface style so the page's bottom edge follows the theme.
private final class DiscoveryHeroFadeView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        guard let gradient = layer as? CAGradientLayer else { return }
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        gradient.locations = [0, 0.18, 0.4, 0.7, 0.92, 1]
        applyColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: DiscoveryHeroFadeView, _: UITraitCollection) in
            view.applyColors()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func applyColors() {
        traitCollection.performAsCurrent {
            (layer as? CAGradientLayer)?.colors = [
                UIColor.black.withAlphaComponent(0.5).cgColor,
                UIColor.clear.cgColor,
                UIColor.black.withAlphaComponent(0.3).cgColor,
                UIColor.black.withAlphaComponent(0.7).cgColor,
                UIColor.black.withAlphaComponent(0.85).cgColor,
                Theme.Color.canvas.cgColor,
            ]
        }
    }
}

// MARK: - Text and facts

/// A title's story, at the width text reads at.
struct DiscoveryParagraphConfiguration: UIContentConfiguration {
    var text: String

    func makeContentView() -> UIView & UIContentView {
        DiscoveryParagraphContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryParagraphConfiguration {
        self
    }
}

final class DiscoveryParagraphContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let label = UILabel()

    init(configuration: DiscoveryParagraphConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        label.font = Theme.Font.body
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.labelSecondary
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let configuration = configuration as? DiscoveryParagraphConfiguration else { return }
        label.text = configuration.text
    }
}

/// The title and story Trakt sends in the viewer's language, when they differ from the original.
struct DiscoveryTranslationConfiguration: UIContentConfiguration {
    var title: String?
    var overview: String?

    func makeContentView() -> UIView & UIContentView {
        DiscoveryTranslationContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryTranslationConfiguration {
        self
    }
}

final class DiscoveryTranslationContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let eyebrow = UILabel()
    private let titleLabel = UILabel()
    private let overviewLabel = UILabel()

    init(configuration: DiscoveryTranslationConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        eyebrow.font = DiscoveryType.eyebrow
        eyebrow.adjustsFontForContentSizeCategory = true
        eyebrow.textColor = DiscoveryPalette.accentText
        eyebrow.text = DiscoveryCopy.inYourLanguage.uppercased()
        eyebrow.accessibilityTraits = .header

        titleLabel.font = Theme.Font.headline
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = 0

        overviewLabel.font = Theme.Font.body
        overviewLabel.adjustsFontForContentSizeCategory = true
        overviewLabel.textColor = Theme.Color.labelSecondary
        overviewLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [eyebrow, titleLabel, overviewLabel])
        stack.axis = .vertical
        stack.spacing = Theme.Space.xs
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let configuration = configuration as? DiscoveryTranslationConfiguration else { return }
        titleLabel.text = configuration.title
        titleLabel.isHidden = configuration.title == nil
        overviewLabel.text = configuration.overview
        overviewLabel.isHidden = configuration.overview == nil
    }
}

/// One fact of a title: its name over its value.
struct DiscoveryFactConfiguration: UIContentConfiguration {
    var label: String
    var value: String

    func makeContentView() -> UIView & UIContentView {
        DiscoveryFactContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryFactConfiguration {
        self
    }
}

final class DiscoveryFactContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let label = UILabel()
    private let valueLabel = UILabel()

    init(configuration: DiscoveryFactConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        label.font = Theme.Font.caption1Regular
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.labelTertiary
        label.numberOfLines = 1
        valueLabel.font = Theme.Font.subheadlineSemibold
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.textColor = Theme.Color.label
        valueLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [label, valueLabel])
        stack.axis = .vertical
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = true
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let configuration = configuration as? DiscoveryFactConfiguration else { return }
        label.text = configuration.label.uppercased()
        valueLabel.text = configuration.value
        accessibilityLabel = "\(configuration.label), \(configuration.value)"
    }
}

// MARK: - Ratings

/// One source's score: its brand, its number and its votes.
struct DiscoveryScoreConfiguration: UIContentConfiguration {
    var score: TraktScore
    var highlightsDistribution: Bool

    init(score: TraktScore) {
        self.score = score
        highlightsDistribution = false
    }

    func makeContentView() -> UIView & UIContentView {
        DiscoveryScoreContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryScoreConfiguration {
        self
    }
}

final class DiscoveryScoreContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let card = UIView()
    private let markView = UIImageView()
    private let valueLabel = UILabel()
    private let detailLabel = UILabel()

    init(configuration: DiscoveryScoreConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        card.backgroundColor = Theme.Color.surface
        card.layer.cornerRadius = Theme.Radius.m
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = Theme.Color.separator.cgColor
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        markView.contentMode = .scaleAspectFit
        markView.setContentHuggingPriority(.required, for: .horizontal)

        valueLabel.font = Theme.Font.scaled(.title2, 24, .heavy, maximum: 36).withSystemDesign(.rounded)
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.textColor = Theme.Color.label

        detailLabel.font = Theme.Font.caption1Regular
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.textColor = Theme.Color.labelSecondary
        detailLabel.numberOfLines = 2

        let stack = UIStackView(arrangedSubviews: [markView, valueLabel, detailLabel])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            markView.heightAnchor.constraint(equalToConstant: 20),
            markView.widthAnchor.constraint(lessThanOrEqualToConstant: 108),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: Theme.Space.m),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Theme.Space.m),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -Theme.Space.s),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Theme.Space.m),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let configuration = configuration as? DiscoveryScoreConfiguration else { return }
        let score = configuration.score
        markView.image = BrandMark(score: score).image
        markView.isHidden = markView.image == nil
        valueLabel.text = TraktCopy.value(score)
        detailLabel.text = TraktCopy.detail(score)
        accessibilityLabel = TraktCopy.accessibilityLabel(score)
        accessibilityHint = configuration.highlightsDistribution
            ? String(localized: "Shows how Trakt's voters spread across the ten points", comment: "Hint on the Trakt score that opens its distribution")
            : nil
    }
}

/// The spread of Trakt's votes, a bar for each point from one to ten.
final class DiscoveryDistributionViewController: UIViewController {
    private let distribution: TraktRatingDistribution
    private let titleName: String

    init(distribution: TraktRatingDistribution, titleName: String) {
        self.distribution = distribution
        self.titleName = titleName
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Rating Distribution", comment: "Title of the sheet that spreads Trakt's votes across its ten points")
        view.backgroundColor = Theme.Color.canvas
        let close = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = close

        let heading = UILabel()
        heading.font = Theme.Font.title3
        heading.adjustsFontForContentSizeCategory = true
        heading.textColor = Theme.Color.label
        heading.text = titleName
        heading.numberOfLines = 2

        let rows = UIStackView()
        rows.axis = .vertical
        rows.spacing = Theme.Space.xs + 2
        for score in stride(from: 10, through: 1, by: -1) {
            rows.addArrangedSubview(row(for: score))
        }

        let total = UILabel()
        total.font = Theme.Font.footnote
        total.adjustsFontForContentSizeCategory = true
        total.textColor = Theme.Color.labelSecondary
        total.text = DiscoveryCopy.votes(distribution.total)

        let stack = UIStackView(arrangedSubviews: [heading, rows, total])
        stack.axis = .vertical
        stack.spacing = Theme.Space.m
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Theme.Space.m),
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: Theme.Space.l),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -Theme.Space.l),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Theme.Space.m),
        ])
        stack.isAccessibilityElement = false
    }

    /// One point of the scale: its number, the share of the votes it took and the bar that share fills.
    private func row(for score: Int) -> UIView {
        let number = UILabel()
        number.font = Theme.Font.caption1
        number.textColor = Theme.Color.labelSecondary
        number.text = String(score)
        number.textAlignment = .center
        number.widthAnchor.constraint(equalToConstant: 22).isActive = true

        let track = UIView()
        track.backgroundColor = Theme.Color.surfaceRaised
        track.layer.cornerRadius = 3
        track.layer.cornerCurve = .continuous
        track.clipsToBounds = true
        track.translatesAutoresizingMaskIntoConstraints = false

        let fill = UIView()
        fill.backgroundColor = DiscoveryPalette.accent
        fill.layer.cornerRadius = 3
        fill.layer.cornerCurve = .continuous
        fill.translatesAutoresizingMaskIntoConstraints = false
        track.addSubview(fill)

        let share = distribution.share(of: score)
        let peak = max(distribution.peakShare, 0.0001)
        let fraction = CGFloat(min(1, share / peak))

        let percent = UILabel()
        percent.font = Theme.Font.caption1Regular
        percent.textColor = Theme.Color.labelSecondary
        percent.text = "\(Int((share * 100).rounded()))%"
        percent.textAlignment = .right
        percent.widthAnchor.constraint(equalToConstant: 42).isActive = true

        NSLayoutConstraint.activate([
            track.heightAnchor.constraint(equalToConstant: 10),
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: max(fraction, 0.001)),
        ])

        let row = UIStackView(arrangedSubviews: [number, track, percent])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.s
        row.isAccessibilityElement = true
        row.accessibilityLabel = String(
            localized: "\(score) out of 10, \(Int((share * 100).rounded())) percent of votes",
            comment: "A bar of the Trakt rating distribution, read aloud, e.g. 10 out of 10, 54 percent of votes"
        )
        return row
    }
}

// MARK: - Community, cast and watch rows

/// The way from a title's comments into the whole conversation.
struct DiscoverySeeAllConfiguration: UIContentConfiguration {
    var title: String
    var onAction: () -> Void

    func makeContentView() -> UIView & UIContentView {
        DiscoverySeeAllContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoverySeeAllConfiguration {
        self
    }
}

final class DiscoverySeeAllContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let button: UIButton
    private var onAction: (() -> Void)?

    init(configuration: DiscoverySeeAllConfiguration) {
        self.configuration = configuration
        button = DiscoveryStyle.secondaryButton(title: configuration.title, symbol: "bubble.left.and.bubble.right")
        super.init(frame: .zero)
        preferContentHeight()
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addAction(UIAction { [weak self] _ in self?.onAction?() }, for: .primaryActionTriggered)
        addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.xs),
            button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            button.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Theme.Space.m),
            button.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.xs),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let configuration = configuration as? DiscoverySeeAllConfiguration else { return }
        onAction = configuration.onAction
        button.accessibilityLabel = configuration.title
    }
}

/// A person of a title's cast: their headshot, their name and the part they play.
struct DiscoveryCastConfiguration: UIContentConfiguration {
    var member: DiscoveryCastMember

    func makeContentView() -> UIView & UIContentView {
        DiscoveryCastContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryCastConfiguration {
        self
    }
}

final class DiscoveryCastContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let headshot = UIImageView()
    private let placeholder = UIImageView()
    private let nameLabel = UILabel()
    private let characterLabel = UILabel()
    private var imageTask: Task<Void, Never>?
    private var currentURL: URL?

    init(configuration: DiscoveryCastConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        headshot.contentMode = .scaleAspectFill
        headshot.clipsToBounds = true
        headshot.layer.cornerRadius = 32
        headshot.layer.cornerCurve = .continuous
        headshot.backgroundColor = Theme.Color.surfaceRaised
        headshot.translatesAutoresizingMaskIntoConstraints = false

        placeholder.image = UIImage(systemName: "person.fill")
        placeholder.tintColor = Theme.Color.labelTertiary
        placeholder.contentMode = .center
        placeholder.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = DiscoveryType.cardTitle
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.textColor = Theme.Color.label
        nameLabel.numberOfLines = 2
        nameLabel.textAlignment = .center

        characterLabel.font = DiscoveryType.cardMeta
        characterLabel.adjustsFontForContentSizeCategory = true
        characterLabel.textColor = Theme.Color.labelSecondary
        characterLabel.numberOfLines = 2
        characterLabel.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [headshot, nameLabel, characterLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        headshot.addSubview(placeholder)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            headshot.widthAnchor.constraint(equalToConstant: 64),
            headshot.heightAnchor.constraint(equalToConstant: 64),
            placeholder.centerXAnchor.constraint(equalTo: headshot.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: headshot.centerYAnchor),
            nameLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            characterLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { imageTask?.cancel() }

    private func apply() {
        guard let configuration = configuration as? DiscoveryCastConfiguration else { return }
        let member = configuration.member
        nameLabel.text = member.name
        characterLabel.text = member.character
        characterLabel.isHidden = (member.character ?? "").isEmpty
        accessibilityLabel = [member.name, member.character].compactMap { $0 }.joined(separator: ", ")
        loadHeadshot(member.headshotURL)
    }

    private func loadHeadshot(_ url: URL?) {
        guard url != currentURL else { return }
        currentURL = url
        imageTask?.cancel()
        headshot.image = nil
        placeholder.isHidden = false
        guard let url else { return }
        imageTask = Task { [weak self] in
            let image = await RemoteImageLoader.shared.image(at: url)
            guard !Task.isCancelled, let self, let image else { return }
            self.placeholder.isHidden = true
            self.headshot.image = image
        }
    }
}

/// One service a title streams on, with its mark and the way to open it.
struct DiscoveryWatchConfiguration: UIContentConfiguration {
    var watch: DiscoveryWatch

    func makeContentView() -> UIView & UIContentView {
        DiscoveryWatchContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryWatchConfiguration {
        self
    }
}

final class DiscoveryWatchContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let card = UIView()
    private let logoView = UIImageView()
    private let placeholder = UIImageView()
    private let nameLabel = UILabel()
    private let openLabel = UILabel()
    private let chevron = UIImageView()
    private var imageTask: Task<Void, Never>?
    private var currentURL: URL?

    init(configuration: DiscoveryWatchConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        card.backgroundColor = Theme.Color.surface
        card.layer.cornerRadius = Theme.Radius.s
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = Theme.Color.separator.cgColor
        card.translatesAutoresizingMaskIntoConstraints = false

        logoView.contentMode = .scaleAspectFit
        logoView.layer.cornerRadius = 6
        logoView.clipsToBounds = true
        logoView.isAccessibilityElement = false

        placeholder.image = UIImage(systemName: "play.tv")
        placeholder.tintColor = Theme.Color.labelTertiary
        placeholder.contentMode = .center

        nameLabel.font = Theme.Font.body
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.textColor = Theme.Color.label
        nameLabel.numberOfLines = 2

        openLabel.font = Theme.Font.footnote
        openLabel.adjustsFontForContentSizeCategory = true
        openLabel.textColor = Theme.Color.labelSecondary
        openLabel.text = String(localized: "Open", comment: "Word beside a service a Discover title streams on, which opens its link")

        chevron.image = UIImage(systemName: "arrow.up.right", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1, scale: .small))
        chevron.tintColor = Theme.Color.labelTertiary
        chevron.setContentHuggingPriority(.required, for: .horizontal)

        let logoSlot = UIView()
        logoSlot.translatesAutoresizingMaskIntoConstraints = false
        logoView.translatesAutoresizingMaskIntoConstraints = false
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        logoSlot.addSubview(logoView)
        logoSlot.addSubview(placeholder)

        let text = UIStackView(arrangedSubviews: [nameLabel, openLabel])
        text.axis = .vertical
        text.spacing = 1
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [logoSlot, text, chevron])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.s
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)
        addSubview(card)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: Theme.Space.s),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Theme.Space.s),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Theme.Space.m),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Theme.Space.m),
            logoSlot.widthAnchor.constraint(equalToConstant: 32),
            logoSlot.heightAnchor.constraint(equalToConstant: 32),
            logoView.centerXAnchor.constraint(equalTo: logoSlot.centerXAnchor),
            logoView.centerYAnchor.constraint(equalTo: logoSlot.centerYAnchor),
            logoView.widthAnchor.constraint(lessThanOrEqualTo: logoSlot.widthAnchor),
            logoView.heightAnchor.constraint(equalToConstant: 24),
            placeholder.centerXAnchor.constraint(equalTo: logoSlot.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: logoSlot.centerYAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { imageTask?.cancel() }

    private func apply() {
        guard let configuration = configuration as? DiscoveryWatchConfiguration else { return }
        nameLabel.text = configuration.watch.source
        chevron.isHidden = configuration.watch.url == nil
        openLabel.isHidden = configuration.watch.url == nil
        accessibilityLabel = configuration.watch.url == nil
            ? configuration.watch.source
            : String(localized: "Open on \(configuration.watch.source)", comment: "Accessibility label of a streaming service row that opens its link")
        loadLogo(configuration.watch.logoURL)
    }

    private func loadLogo(_ url: URL?) {
        guard url != currentURL else { return }
        currentURL = url
        imageTask?.cancel()
        logoView.image = nil
        placeholder.isHidden = false
        guard let url else { return }
        imageTask = Task { [weak self] in
            let image = await RemoteImageLoader.shared.image(at: url)
            guard !Task.isCancelled, let self, let image else { return }
            self.placeholder.isHidden = true
            self.logoView.image = image
        }
    }
}

// MARK: - Skeleton

/// The title page while its first answer is on its way, in the page's own shape: the artwork, the name over its bottom edge,
/// the actions, the story and a rail of posters, dissolved into the real page once it lands.
struct DiscoveryDetailSkeletonConfiguration: SkeletonConfiguration, Hashable {
    func makeContentView() -> UIView & UIContentView {
        DiscoveryDetailSkeletonView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryDetailSkeletonConfiguration {
        self
    }
}

private final class DiscoveryDetailSkeletonView: SkeletonCanvasView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { setNeedsLayout() }
    }

    private var artwork: UIView!
    private var artworkHeight: NSLayoutConstraint?

    init(configuration: UIContentConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        clipsToBounds = true
        artwork = artworkArea()
        artwork.translatesAutoresizingMaskIntoConstraints = false
        addSubview(artwork)

        let titleLines = UIStackView()
        titleLines.axis = .vertical
        titleLines.spacing = 10
        titleLines.translatesAutoresizingMaskIntoConstraints = false
        addLine(0.2, to: titleLines, height: 12, cornerRadius: 4)
        addLine(0.7, to: titleLines, height: 30, cornerRadius: 8)
        addLine(0.5, to: titleLines, height: 14, cornerRadius: 5)
        add(titleLines, to: artwork, inset: Theme.Space.m)

        let actions = UIStackView()
        actions.axis = .horizontal
        actions.spacing = Theme.Space.s
        actions.translatesAutoresizingMaskIntoConstraints = false
        actions.addArrangedSubview(makeBlock(width: 128, height: 48, cornerRadius: 24))
        for _ in 0..<3 { actions.addArrangedSubview(makeBlock(width: 44, height: 44, cornerRadius: 22)) }

        let story = UIStackView()
        story.axis = .vertical
        story.spacing = 9
        story.translatesAutoresizingMaskIntoConstraints = false
        addLine(1, to: story, height: 13)
        addLine(0.94, to: story, height: 13)
        addLine(0.6, to: story, height: 13)

        let posters = UIStackView()
        posters.axis = .horizontal
        posters.spacing = Theme.Space.s
        posters.distribution = .fillEqually
        posters.translatesAutoresizingMaskIntoConstraints = false
        for _ in 0..<4 {
            let column = UIStackView()
            column.axis = .vertical
            column.spacing = 6
            column.addArrangedSubview(makeBlock(height: 160, cornerRadius: Theme.Radius.s))
            addLine(0.9, to: column, height: 12)
            addLine(0.55, to: column, height: 10)
            posters.addArrangedSubview(column)
        }

        [actions, story, posters].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }

        let height = artwork.heightAnchor.constraint(equalToConstant: 0)
        artworkHeight = height
        NSLayoutConstraint.activate([
            artwork.topAnchor.constraint(equalTo: topAnchor),
            artwork.leadingAnchor.constraint(equalTo: leadingAnchor),
            artwork.trailingAnchor.constraint(equalTo: trailingAnchor),
            height,
            actions.topAnchor.constraint(equalTo: artwork.bottomAnchor, constant: Theme.Space.m),
            actions.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            actions.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Theme.Space.m),
            story.topAnchor.constraint(equalTo: actions.bottomAnchor, constant: Theme.Space.l),
            story.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            story.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m),
            posters.topAnchor.constraint(equalTo: story.bottomAnchor, constant: Theme.Space.l),
            posters.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            posters.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m),
            posters.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -Theme.Space.m),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        artworkHeight?.constant = min(bounds.width * 0.62, bounds.height * 0.6)
        super.layoutSubviews()
    }

    private func add(_ block: UIView, to artwork: UIView, inset: CGFloat) {
        artwork.addSubview(block)
        NSLayoutConstraint.activate([
            block.leadingAnchor.constraint(equalTo: artwork.leadingAnchor, constant: inset),
            block.trailingAnchor.constraint(equalTo: artwork.trailingAnchor, constant: -inset),
            block.bottomAnchor.constraint(equalTo: artwork.bottomAnchor, constant: -Theme.Space.l),
        ])
    }
}

private extension UIView {
    /// Lays this view over all four edges of the view that holds it.
    func pinEdges(to container: UIView) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: container.topAnchor),
            leadingAnchor.constraint(equalTo: container.leadingAnchor),
            trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }
}
