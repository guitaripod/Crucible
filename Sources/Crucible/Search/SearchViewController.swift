import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

final class SearchViewController: CardCollectionViewController, UISearchResultsUpdating {
    private typealias DataSource = UICollectionViewDiffableDataSource<SearchSection, SearchItem>
    private typealias Snapshot = NSDiffableDataSourceSnapshot<SearchSection, SearchItem>

    private static let tourSearchSettle: Duration = .seconds(2)

    private let api: APIClient
    private var dataSource: DataSource!
    private var coverWatch: CoverWatch?
    private let searchController = UISearchController(searchResultsController: nil)
    private var onceShown: (@MainActor () -> Void)?
    private lazy var searchItem = VerticalBar.item(title: String(localized: "Search"), symbol: "magnifyingglass") { [weak self] in
        self?.activateSearchField()
    }
    private let session: SearchSession
    /// Why the top result is what the viewer described, while Crucible Server is what found it.
    private var topFound: FoundTitle?
    private var downloadObserver: UUID?
    private var serverState: ServerStateFollower?
    private var playerCoordinator: PlayerCoordinator?
    private lazy var mediaDrag = MediaDragSource { [weak self] indexPath in self?.dataSource.itemIdentifier(for: indexPath)?.metadata }
    private var tourSearchTask: Task<Void, Never>?
    private var isTourSearchPending = false

    init(api: APIClient) {
        self.api = api
        session = SearchSession(loader: SearchLoader(api: api))
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let downloadObserver {
            Task { @MainActor in DownloadManager.shared.removeObserver(downloadObserver) }
        }
    }

    private var scope: SearchScope {
        SearchScope(rawValue: searchController.searchBar.selectedScopeButtonIndex) ?? .all
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Search")
        view.backgroundColor = Theme.Color.canvas
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationItem.largeTitleDisplayMode = .always

        configureSearchController()
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.allowsKeyboardFocus()
        collectionView.dragDelegate = mediaDrag
        collectionView.keyboardDismissMode = .onDrag
        collectionView.collectionViewLayout = createLayout()
        configureDataSource()
        coverWatch = .redrawing { [weak self] in self?.dataSource }

        downloadObserver = DownloadManager.shared.addObserver { [weak self] _ in
            self?.refreshTopResultDownloadState()
        }
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (vc: SearchViewController, _: UITraitCollection) in
            vc.collectionView.collectionViewLayout.invalidateLayout()
        }
        registerForTraitChanges([UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self]) { (controller: SearchViewController, _: UITraitCollection) in
            controller.giveSentencesRoom()
        }
        VerticalBar.observe(self) { (controller: SearchViewController) in controller.updateBarChrome() }
        updateBarChrome()

        session.onChange = { [weak self] state in self?.render(state) }
        session.start()
        serverState = ServerStateFollower(isOnScreen: { [weak self] in
            self?.viewIfLoaded?.window != nil
        }, refresh: { [weak self] in
            self?.session.refresh()
        })
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onceShown?()
        onceShown = nil
        MidgarSignals.noteScreen("search", feature: true)
    }

    /// Results a title was played or marked from since they were found are asked for again, so their progress and watched
    /// state are the server's.
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateBarChrome()
        session.resume()
        if serverState?.takeStale() == true { session.refresh() }
    }

    /// The field is at the top of the screen; while the bars run down a side edge its one-press way in sits at the foot too.
    private func updateBarChrome() {
        VerticalBar.show(VerticalBar.isPresent(in: traitCollection) ? [searchItem] : nil, on: self)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        session.suspend()
        recordTourSearchIfPending()
    }

    private func configureSearchController() {
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.keepBarsOnPad()
        let searchBar = searchController.searchBar
        searchBar.placeholder = SearchCopy.placeholder
        searchBar.tintColor = Theme.Color.accentText
        searchBar.autocapitalizationType = .none
        searchBar.autocorrectionType = .no
        searchBar.returnKeyType = .search
        searchBar.scopeButtonTitles = SearchScope.allCases.map(\.title)
        navigationItem.searchController = searchController
        navigationItem.hidesSearchBarWhenScrolling = false
        giveSentencesRoom()
        definesPresentationContext = true
    }

    /// On an iPad and on an unfolded iPhone Duo the field takes a line of its own: in the bar's corner it shows twenty letters, and a
    /// remembered scene is a sentence.
    private func giveSentencesRoom() {
        let isRoomy = traitCollection.horizontalSizeClass == .regular && traitCollection.verticalSizeClass == .regular
        navigationItem.preferredSearchBarPlacement = isRoomy || UIDevice.current.userInterfaceIdiom == .pad ? .stacked : .automatic
    }

    private func createLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            guard let self, let section = self.section(at: sectionIndex) else {
                return Self.emptySection()
            }
            return self.layoutSection(for: section, environment: environment)
        }
    }

    private func section(at index: Int) -> SearchSection? {
        let sections = dataSource?.snapshot().sectionIdentifiers ?? []
        return sections.indices.contains(index) ? sections[index] : nil
    }

    private static func emptySection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(1))
        let item = NSCollectionLayoutItem(layoutSize: size)
        return NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [item]))
    }

    private func layoutSection(for section: SearchSection, environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let layoutSection: NSCollectionLayoutSection
        switch section {
        case .recent: layoutSection = chipsSection(environment)
        case .browse: layoutSection = browseSection(environment)
        case .topResult: layoutSection = topResultSection(environment)
        case .looking: layoutSection = topResultSection(environment, height: 64)
        case .episodes, .found: layoutSection = episodesSection(environment)
        case .similar: layoutSection = similarSection(environment)
        case .recentlyAdded: layoutSection = posterSection(environment: environment, forceGrid: false)
        case .movies, .shows: layoutSection = posterSection(environment: environment, forceGrid: scope != .all)
        case .elsewhere: layoutSection = posterSection(environment: environment, forceGrid: false)
        }
        if section.title != nil {
            let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(44))
            let header = NSCollectionLayoutBoundarySupplementaryItem(
                layoutSize: size, elementKind: UICollectionView.elementKindSectionHeader, alignment: .top
            )
            layoutSection.boundarySupplementaryItems = [header]
        }
        return layoutSection
    }

    private func chipsSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let gutter = Theme.Room(environment).gutter
        let size = NSCollectionLayoutSize(widthDimension: .estimated(80), heightDimension: .estimated(FilterChipsView.height))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuous
        section.interGroupSpacing = Theme.Space.xs
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: gutter, bottom: Theme.Space.xs, trailing: gutter)
        return section
    }

    /// Two genre tiles to a row on a phone, three or four across a large screen.
    private func browseSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let room = Theme.Room(environment)
        let columns = room == .compact ? 2 : (room == .regular ? 3 : 4)
        let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: .estimated(76))
        let item = NSCollectionLayoutItem(layoutSize: itemSize)
        let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(76))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
        group.interItemSpacing = .fixed(Theme.Space.xs)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = Theme.Space.xs
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: room.gutter, bottom: Theme.Space.xs, trailing: room.gutter)
        return section
    }

    /// Titles of any kind as landscape cards, so episodes of one show stand apart by their stills.
    private func similarSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let room = Theme.Room(environment)
        let isAccessibilitySize = environment.traitCollection.preferredContentSizeCategory >= .accessibilityExtraExtraLarge
        let available = environment.container.effectiveContentSize.width - room.gutter * 2
        let width = Theme.railWidth(preferred: room.landscapeCardWidth, minimum: 150, available: available, gap: Theme.Space.s)
        return Theme.railSection(width: width, estimatedHeight: width * 9 / 16 + 52, columns: isAccessibilitySize ? 1 : nil, gutter: room.gutter)
    }

    private func topResultSection(_ environment: NSCollectionLayoutEnvironment, height: CGFloat = 138) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(height))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let section = NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [item]))
        var insets = Theme.sideInsets(environment, maxWidth: Theme.readableWidth)
        insets.top = Theme.Space.s
        section.contentInsets = insets
        return section
    }

    /// One episode to a row on a phone, two side by side once the screen is wide enough to keep each row readable.
    private func episodesSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let columns = Theme.Room(environment) == .compact ? 1 : 2
        let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: .estimated(58))
        let item = NSCollectionLayoutItem(layoutSize: itemSize)
        let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(58))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
        group.interItemSpacing = .fixed(Theme.Space.l)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = Theme.Space.s
        var insets = Theme.sideInsets(environment)
        insets.bottom = Theme.Space.m
        section.contentInsets = insets
        return section
    }

    private func posterSection(environment: NSCollectionLayoutEnvironment, forceGrid: Bool) -> NSCollectionLayoutSection {
        let isAccessibilitySize = environment.traitCollection.preferredContentSizeCategory >= .accessibilityExtraExtraLarge
        if forceGrid || isAccessibilitySize {
            return Theme.gridLayout(environment: environment)
        }
        let room = Theme.Room(environment)
        let available = environment.container.effectiveContentSize.width - room.gutter * 2
        let width = Theme.railWidth(preferred: room.posterRailWidth, minimum: 96, available: available, gap: Theme.Space.s)
        let height = width * Theme.Size.posterAspect + Theme.Size.captionBlockHeight
        let size = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .estimated(height))
        let item = NSCollectionLayoutItem(layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1)))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuous
        section.interGroupSpacing = Theme.Space.s
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: room.gutter, bottom: Theme.Space.m, trailing: room.gutter)
        return section
    }

    private func configureDataSource() {
        let chipReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { cell, _, title in
            var config = SearchChipConfiguration()
            config.title = title
            cell.contentConfiguration = config
            SearchCellEffects.installPressEffect(on: cell)
        }
        let genreReg = UICollectionView.CellRegistration<UICollectionViewCell, SearchGenre> { cell, _, genre in
            var config = SearchGenreConfiguration()
            config.title = genre.title
            cell.contentConfiguration = config
            SearchCellEffects.installPressEffect(on: cell)
        }
        let posterReg = UICollectionView.CellRegistration<UICollectionViewCell, PlexMetadata> { cell, _, item in
            cell.contentConfiguration = PosterContentConfiguration.search(item)
            SearchCellEffects.installPressEffect(on: cell)
        }
        let elsewhereReg = UICollectionView.CellRegistration<UICollectionViewCell, SeerrSearchHit> { cell, _, hit in
            cell.contentConfiguration = PosterContentConfiguration.elsewhere(hit)
            SearchCellEffects.installPressEffect(on: cell)
        }
        let topReg = UICollectionView.CellRegistration<UICollectionViewCell, PlexMetadata> { [weak self] cell, _, item in
            guard let self else { return }
            cell.contentConfiguration = self.topResultConfiguration(for: item)
            SearchCellEffects.installPressEffect(on: cell)
        }
        let episodeReg = UICollectionView.CellRegistration<UICollectionViewCell, PlexMetadata> { [weak self] cell, _, item in
            let model = SearchEpisodeModel(item: item)
            var config = SearchEpisodeConfiguration()
            config.thumbPath = model.thumbPath
            config.title = model.title
            config.subtitle = model.subtitle
            config.query = self?.session.resultsQuery
            config.progress = model.progress
            config.montage = MontageSubject(item)
            cell.contentConfiguration = config
            SearchCellEffects.installPressEffect(on: cell)
        }

        let lookingReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { cell, _, text in
            cell.contentConfiguration = SearchLookingConfiguration(text: text)
        }
        let offerReg = UICollectionView.CellRegistration<UICollectionViewCell, SceneOffer> { [weak self] cell, _, offer in
            cell.contentConfiguration = SceneOfferConfiguration(offer: offer) { self?.workOutDescription() }
        }
        let foundReg = UICollectionView.CellRegistration<UICollectionViewCell, FoundTitle> { cell, _, found in
            let card = HomeCardModel(item: found.item, bucket: .continueWatching, layout: .landscape)
            var config = SearchEpisodeConfiguration()
            config.thumbPath = card.imagePath
            config.title = card.title
            config.subtitle = SearchFormat.foundSubtitle(found.item)
            config.progress = card.progress
            config.reason = found.reason
            config.montage = MontageSubject(found.item)
            cell.contentConfiguration = config
            SearchCellEffects.installPressEffect(on: cell)
        }
        let similarReg = UICollectionView.CellRegistration<UICollectionViewCell, PlexMetadata> { cell, _, item in
            var config = HomeMediaActions.landscapeConfiguration(for: item)
            config.subtitle = SearchFormat.foundSubtitle(item)
            if item.mediaType == "show" { config.trailingText = nil }
            cell.contentConfiguration = config
            SearchCellEffects.installPressEffect(on: cell)
        }

        dataSource = DataSource(collectionView: collectionView) { cv, indexPath, item in
            switch item {
            case .recent(let title):
                return cv.dequeueConfiguredReusableCell(using: chipReg, for: indexPath, item: title)
            case .genre(let genre):
                return cv.dequeueConfiguredReusableCell(using: genreReg, for: indexPath, item: genre)
            case .recentlyAdded(let metadata), .movie(let metadata), .show(let metadata):
                return cv.dequeueConfiguredReusableCell(using: posterReg, for: indexPath, item: metadata)
            case .top(let metadata):
                return cv.dequeueConfiguredReusableCell(using: topReg, for: indexPath, item: metadata)
            case .episode(let metadata):
                return cv.dequeueConfiguredReusableCell(using: episodeReg, for: indexPath, item: metadata)
            case .looking(let show):
                return cv.dequeueConfiguredReusableCell(using: lookingReg, for: indexPath, item: SearchCopy.looking(through: show))
            case .offer(let offer):
                return cv.dequeueConfiguredReusableCell(using: offerReg, for: indexPath, item: offer)
            case .found(let found):
                return cv.dequeueConfiguredReusableCell(using: foundReg, for: indexPath, item: found)
            case .similar(let metadata):
                return cv.dequeueConfiguredReusableCell(using: similarReg, for: indexPath, item: metadata)
            case .elsewhere(let hit):
                return cv.dequeueConfiguredReusableCell(using: elsewhereReg, for: indexPath, item: hit)
            }
        }

        let headerReg = UICollectionView.SupplementaryRegistration<UICollectionViewCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, indexPath in
            guard let section = self?.section(at: indexPath.section) else { return }
            var config = SearchHeaderConfiguration()
            config.title = section.title ?? ""
            if section == .recent {
                config.actionTitle = SearchCopy.clearRecents
                config.onAction = { [weak self] in self?.clearRecents() }
            }
            cell.contentConfiguration = config
        }
        dataSource.supplementaryViewProvider = { cv, _, indexPath in
            cv.dequeueConfiguredReusableSupplementary(using: headerReg, for: indexPath)
        }
    }

    private func topResultConfiguration(for item: PlexMetadata) -> TopResultConfiguration {
        let model = SearchTopResultModel(item: item)
        var config = TopResultConfiguration()
        config.posterPath = model.posterPath
        config.title = model.title
        config.meta = model.meta
        let found = topFound?.item.id == item.id ? topFound : nil
        config.query = found == nil ? session.resultsQuery : nil
        config.reason = found?.reason
        config.sceneStart = found?.sceneStart
        config.canPlay = model.canPlay
        config.placeholderIcon = model.placeholderIcon
        config.downloadState = SearchDownloadState(item: item)
        config.onPlay = { [weak self] in
            Haptics.light()
            self?.quickPlay(item)
        }
        config.onPlayScene = { [weak self] in
            guard let self, let start = found?.sceneStart else { return }
            Haptics.light()
            session.rememberCurrentQuery()
            Theme.playTitle(api: api, item: item, from: self, resumePosition: start) { [weak self] in self?.playerCoordinator = $0 }
        }
        config.onDownload = {
            Haptics.medium()
            DownloadManager.shared.requestDownload(metadata: item)
        }
        if let menuAction = downloadMenuAction(for: item) {
            config.downloadMenu = UIMenu(children: [menuAction])
        }
        return config
    }

    private func downloadMenuAction(for item: PlexMetadata) -> UIMenuElement? {
        item.mediaType == "show" ? nil : DownloadMenu.action(for: item)
    }

    private func refreshTopResultDownloadState() {
        var snapshot = dataSource.snapshot()
        guard snapshot.sectionIdentifiers.contains(.topResult) else { return }
        let tops = snapshot.itemIdentifiers(inSection: .topResult)
        guard !tops.isEmpty else { return }
        snapshot.reconfigureItems(tops)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func render(_ state: SearchState) {
        switch state {
        case .idle(let content):
            cancelTourSearch()
            showIdle(content)
        case .loading:
            cancelTourSearch()
            showLoading()
        case .looking(_, let show):
            cancelTourSearch()
            showLoading(SearchCopy.looking(through: show))
        case .offer(let query, let offer):
            cancelTourSearch()
            renderOffer(offer, query: query)
        case .missing(_, let title): renderMissing(title)
        case .results(_, let parts): renderResults(parts)
        case .empty(let query, let scope): renderEmpty(query: query, scope: scope)
        case .failed(let query, let message):
            cancelTourSearch()
            showFailure(message: message, query: query)
        }
    }

    private func showIdle(_ content: SearchIdleContent) {
        var snapshot = Snapshot()
        if !content.recents.isEmpty {
            snapshot.appendSections([.recent])
            snapshot.appendItems(content.recents.map { .recent($0) }, toSection: .recent)
        }
        if !content.genres.isEmpty {
            snapshot.appendSections([.browse])
            snapshot.appendItems(content.genres.map { .genre($0) }, toSection: .browse)
        }
        if !content.recentlyAdded.isEmpty {
            snapshot.appendSections([.recentlyAdded])
            snapshot.appendItems(content.recentlyAdded.map { .recentlyAdded($0) }, toSection: .recentlyAdded)
        }
        dataSource.apply(snapshot, animatingDifferences: false)

        if content.isEmpty {
            var config = UIContentUnavailableConfiguration.search()
            config.text = SearchCopy.idleTitle
            config.secondaryText = SearchCopy.idleMessage
            contentUnavailableConfiguration = config
        } else {
            contentUnavailableConfiguration = nil
        }
    }

    private func clearRecents() {
        Haptics.light()
        session.clearRecents()
    }

    /// Types `query` into the search field, as the demo tour does when it shows how search works.
    func run(sample query: String) {
        whenShown { [weak self] in
            guard let self else { return }
            fillField(with: query)
            updateSearchResults(for: searchController)
        }
    }

    /// Puts the cursor in the search field, for Command-F.
    func activateSearchField() {
        whenShown { [searchController] in
            searchController.isActive = true
            DispatchQueue.main.async { searchController.searchBar.becomeFirstResponder() }
        }
    }

    /// A screen still on its way into the window can neither take the keyboard nor open its search bar, whose scope buttons would
    /// then lie over the first result; `action` waits until it has appeared.
    private func whenShown(_ action: @escaping @MainActor () -> Void) {
        loadViewIfNeeded()
        if view.window == nil { onceShown = action } else { action() }
    }

    func updateSearchResults(for searchController: UISearchController) {
        session.update(query: searchController.searchBar.text, scope: scope)
    }

    private func showLoading(_ text: String? = nil) {
        dataSource.apply(Snapshot(), animatingDifferences: false)
        var config = UIContentUnavailableConfiguration.loading()
        if let text { config.text = text }
        contentUnavailableConfiguration = config
    }

    private func showFailure(message: String, query: String) {
        dataSource.apply(Snapshot(), animatingDifferences: false)
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "wifi.exclamationmark")
        config.text = SearchCopy.failureTitle
        config.secondaryText = message
        var button = UIButton.Configuration.filled()
        button.title = SearchCopy.retry
        button.cornerStyle = .capsule
        button.baseBackgroundColor = Theme.Color.accent
        button.baseForegroundColor = Theme.Color.onAccent
        config.button = button
        config.buttonProperties.primaryAction = UIAction { [weak self] _ in
            self?.session.retry(query)
        }
        contentUnavailableConfiguration = config
    }

    private func renderResults(_ parts: SearchResults.Parts) {
        topFound = parts.topFound
        var snapshot = Snapshot()
        if parts.isLooking {
            snapshot.appendSections([.looking])
            snapshot.appendItems([.looking(show: parts.lookingThrough)], toSection: .looking)
        } else if let offer = parts.offer {
            snapshot.appendSections([.looking])
            snapshot.appendItems([.offer(offer)], toSection: .looking)
        }
        if let top = parts.top {
            snapshot.appendSections([.topResult])
            snapshot.appendItems([.top(top)], toSection: .topResult)
        }
        if !parts.found.isEmpty {
            snapshot.appendSections([.found])
            snapshot.appendItems(parts.found.map { .found($0) }, toSection: .found)
        }
        if !parts.similar.isEmpty {
            snapshot.appendSections([.similar])
            snapshot.appendItems(parts.similar.map { .similar($0) }, toSection: .similar)
        }
        if !parts.movies.isEmpty {
            snapshot.appendSections([.movies])
            snapshot.appendItems(parts.movies.map { .movie($0) }, toSection: .movies)
        }
        if !parts.shows.isEmpty {
            snapshot.appendSections([.shows])
            snapshot.appendItems(parts.shows.map { .show($0) }, toSection: .shows)
        }
        if !parts.episodes.isEmpty {
            snapshot.appendSections([.episodes])
            snapshot.appendItems(parts.episodes.map { .episode($0) }, toSection: .episodes)
        }
        if !parts.elsewhere.isEmpty {
            snapshot.appendSections([.elsewhere])
            snapshot.appendItems(parts.elsewhere.map { .elsewhere($0) }, toSection: .elsewhere)
        }
        let addsElsewhereOnly = dataSource.snapshot().sectionIdentifiers.filter { $0 != .elsewhere } == snapshot.sectionIdentifiers.filter { $0 != .elsewhere }
            && !dataSource.snapshot().sectionIdentifiers.contains(.elsewhere) && snapshot.sectionIdentifiers.contains(.elsewhere)
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: addsElsewhereOnly && view.window != nil)
        collectionView.collectionViewLayout.invalidateLayout()
        contentUnavailableConfiguration = nil
        if snapshot.itemIdentifiers.isEmpty {
            cancelTourSearch()
        } else if view.window != nil {
            scheduleTourSearch()
        }
    }

    /// Ticks the demo tour's Search step once results have stayed up for a moment without another keystroke, or when the screen is
    /// left with results showing. Ticking on the first partial query could earn the finale while the user is still typing.
    private func scheduleTourSearch() {
        isTourSearchPending = true
        tourSearchTask?.cancel()
        tourSearchTask = Task { [weak self] in
            try? await Task.sleep(for: Self.tourSearchSettle)
            guard !Task.isCancelled else { return }
            self?.recordTourSearchIfPending()
        }
    }

    private func cancelTourSearch() {
        isTourSearchPending = false
        tourSearchTask?.cancel()
    }

    private func recordTourSearchIfPending() {
        guard isTourSearchPending else { return }
        cancelTourSearch()
        DemoTour.shared.record(.search)
    }

    /// What the viewer described is known and is not on the server.
    private func renderMissing(_ title: MissingTitle) {
        renderResults(.empty)
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: title.isShow ? "tv" : "film")
        config.text = SearchCopy.missingTitle(title)
        config.secondaryText = SearchCopy.missingMessage
        contentUnavailableConfiguration = config
    }

    /// Nothing has that name, and what the words describe can be worked out for the asking.
    private func renderOffer(_ offer: SceneOffer, query: String) {
        renderResults(.empty)
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: SearchCopy.offerSymbol)
        config.text = offer.trouble == nil ? SearchCopy.noResultsTitle(query: query) : SearchCopy.offerTitle
        config.secondaryText = SearchCopy.offerMessage(offer)
        var button = UIButton.Configuration.filled()
        button.title = offer.trouble == nil ? SearchCopy.offerAction : SearchCopy.retry
        button.cornerStyle = .capsule
        button.baseBackgroundColor = Theme.Color.accent
        button.baseForegroundColor = Theme.Color.onAccent
        config.button = button
        config.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.workOutDescription() }
        contentUnavailableConfiguration = config
    }

    /// The viewer's press that sends their words to be worked out. The keyboard goes, so the answer has the screen.
    private func workOutDescription() {
        Haptics.light()
        searchController.searchBar.resignFirstResponder()
        session.workOutDescription()
    }

    private func renderEmpty(query: String, scope: SearchScope) {
        renderResults(.empty)
        var config = UIContentUnavailableConfiguration.search()
        config.text = SearchCopy.noResultsTitle(query: query)
        config.secondaryText = SearchCopy.noResultsHint(scope: scope)
        contentUnavailableConfiguration = config
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .recent(let query):
            Haptics.selection()
            apply(recentQuery: query)
        case .genre(let genre):
            Haptics.selection()
            navigationController?.pushViewController(GenreBrowseViewController(api: api, genre: genre), animated: true)
        case .recentlyAdded(let metadata):
            open(metadata)
        case .looking, .offer:
            break
        case .found(let found):
            session.rememberCurrentQuery()
            open(found.item)
        case .top(let metadata), .movie(let metadata), .show(let metadata), .episode(let metadata), .similar(let metadata):
            session.rememberCurrentQuery()
            open(metadata)
        case .elsewhere(let hit):
            session.rememberCurrentQuery()
            SeerrRequestViewController.present(for: hit.asMetadata, api: api, isOnServer: false, posterURL: Self.posterURL(hit), from: self)
        }
    }

    /// Searches for `words` as if they had been typed, or has a description worked out, for somebody who asked from outside.
    func search(for words: String, isDescription: Bool = false) {
        whenShown { [weak self] in
            guard let self else { return }
            guard isDescription else { return apply(recentQuery: words) }
            fillField(with: words)
            session.find(described: words)
        }
    }

    private func apply(recentQuery query: String) {
        fillField(with: query)
        session.select(recent: query)
    }

    private func fillField(with query: String) {
        searchController.isActive = true
        searchController.searchBar.text = query
        searchController.searchBar.selectedScopeButtonIndex = SearchScope.all.rawValue
    }

    private func open(_ item: PlexMetadata) {
        let controller: UIViewController
        switch SearchDestination(item: item) {
        case .show(let ratingKey, let initialSeasonKey):
            controller = ShowDetailViewController(api: api, showRatingKey: ratingKey, initialSeasonKey: initialSeasonKey)
        case .episode(let ratingKey, let showRatingKey, let seasonRatingKey):
            controller = MediaDetailViewController(
                api: api,
                ratingKey: ratingKey,
                mediaType: "episode",
                showRatingKey: showRatingKey,
                seasonRatingKey: seasonRatingKey
            )
        case .movie(let ratingKey):
            controller = MediaDetailViewController(api: api, ratingKey: ratingKey, mediaType: "movie")
        }
        navigationController?.pushViewController(controller, animated: true)
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let item = dataSource.itemIdentifier(for: indexPath) else { return nil }
        if case .recent(let query) = item {
            return recentMenu(for: query)
        }
        guard let metadata = item.metadata else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            guard let self else { return nil }
            return self.menu(for: metadata).addingNewWindow(for: metadata)
        })
    }

    private func recentMenu(for query: String) -> UIContextMenuConfiguration {
        UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            let remove = UIAction(title: SearchCopy.removeRecent, image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                self?.session.removeRecent(query)
            }
            return UIMenu(children: [remove])
        })
    }

    private func menu(for item: PlexMetadata) -> UIMenu {
        var plays = [UIMenuElement]()
        let isPlayable = SearchItemActions.isPlayable(item)
        if isPlayable {
            plays.append(UIAction(title: SearchItemActions.playTitle(for: item), image: UIImage(systemName: "play.fill")) { [weak self] _ in
                Haptics.light()
                self?.quickPlay(item)
            })
            if item.isResumable {
                plays.append(UIAction(title: String(localized: "Play from Beginning"), image: UIImage(systemName: "gobackward")) { [weak self] _ in
                    Haptics.light()
                    self?.quickPlay(item, fromBeginning: true)
                })
            }
        }
        var saves = [UIMenuElement]()
        if let watchlist = WatchlistMenu.element(for: item, api: api, host: self) {
            saves.append(watchlist)
        }
        if item.isPlaylistable {
            saves.append(PlaylistMenu.addMenu(for: [item], api: api, host: self))
        }
        if isPlayable {
            saves.append(DownloadMenu.action(for: item))
        }
        var marks = [UIMenuElement]()
        if isPlayable {
            marks.append(watchedAction(for: item))
        }
        marks.append(contentsOf: CoverMenu.elements(for: item))
        marks.append(contentsOf: ArtworkMenu.elements(for: item, api: api, host: self) { [weak self] in self?.session.refresh() })
        var goes = [UIMenuElement]()
        goes.append(UIAction(title: String(localized: "View Details"), image: UIImage(systemName: "info.circle")) { [weak self] _ in
            self?.open(item)
        })
        if let showKey = SearchItemActions.showKey(for: item) {
            goes.append(UIAction(title: String(localized: "Go to Show"), image: UIImage(systemName: "tv")) { [weak self] _ in
                guard let self else { return }
                self.navigationController?.pushViewController(ShowDetailViewController(api: self.api, showRatingKey: showKey), animated: true)
            })
        }
        goes.append(contentsOf: ShareActions.elements(WatchCardOrigin(item: item), api: api, host: self))
        return MenuSections.menu([plays, saves, marks, goes])
    }

    private func watchedAction(for item: PlexMetadata) -> UIAction {
        UIAction(
            title: WatchedService.title(isWatched: item.isWatched),
            image: UIImage(systemName: item.isWatched ? "eye.slash" : "checkmark.circle")
        ) { [weak self] _ in
            guard let self else { return }
            Haptics.light()
            Task {
                do {
                    try await WatchedService.setWatched(!item.isWatched, ratingKey: item.id, api: self.api)
                } catch {
                    Haptics.error()
                }
            }
        }
    }

    private func quickPlay(_ item: PlexMetadata, fromBeginning: Bool = false) {
        Theme.playTitle(api: api, item: item, from: self, resumePosition: fromBeginning ? 0 : nil) { [weak self] in self?.playerCoordinator = $0 }
    }
}

#if DEBUG
extension SearchViewController {
    /// Searches for `words` as if typed, or presses the button that has them worked out, for a walk.
    func debugSearch(for words: String?) {
        guard let words else { return workOutDescription() }
        apply(recentQuery: words)
    }
}
#endif

extension SearchViewController {
    /// The poster Seerr serves for a title it found, from the viewer's own Seerr.
    static func posterURL(_ hit: SeerrSearchHit) -> URL? {
        SeerrAccount.shared.connection.flatMap { SeerrImage.poster(hit.posterPath, base: $0.address) }
    }
}

extension PosterContentConfiguration {
    /// A title only Seerr found: its poster from Seerr, its year and where it stands.
    @MainActor static func elsewhere(_ hit: SeerrSearchHit) -> PosterContentConfiguration {
        var config = PosterContentConfiguration()
        config.posterURL = SearchViewController.posterURL(hit)
        config.title = hit.title
        config.subtitle = [hit.year.map(String.init), hit.availability == .notRequested ? nil : SeerrCopy.cardLabel(hit.availability)].compactMap { $0 }.joined(separator: " · ")
        config.placeholderIcon = hit.kind == .tv ? "tv" : "film"
        return config
    }
}
