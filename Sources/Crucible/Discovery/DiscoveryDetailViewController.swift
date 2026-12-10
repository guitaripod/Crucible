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

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateBottomInset()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateBottomInset()
    }

    /// The detail runs edge to edge under the floating tab bar, so the last rail, Related on Trakt, gets a bottom inset
    /// of the bar or the home indicator, whichever is taller, plus the screen's usual air.
    private func updateBottomInset() {
        let tabBar = tabBarController?.tabBar
        let tabBarAtBottom = tabBar.map { !$0.isHidden && $0.frame.minY > view.bounds.midY } ?? false
        let covered = max(view.safeAreaInsets.bottom, tabBarAtBottom ? (tabBar?.frame.height ?? 0) : 0)
        let bottom = covered + Theme.Space.l
        guard collectionView.contentInset.bottom != bottom else { return }
        collectionView.contentInset.bottom = bottom
        collectionView.verticalScrollIndicatorInsets.bottom = bottom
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
            self.facts = self.makeFacts()
            self.applySnapshot()
            self.applyCompactAction()
            self.revealLoadedPage()

            let book = await loadedAvailability
            let isListed = await listed
            let state = await seerrState
            guard !Task.isCancelled else { return }
            self.availability = Self.merge(book: book, state: state)
            self.watchlisted = isListed
            self.applySnapshot()
            self.applyCompactAction()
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
