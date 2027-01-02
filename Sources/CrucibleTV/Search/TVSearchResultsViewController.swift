import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// Everything under the system search field: the idle shelves (recent searches, genres, recently
/// added) and, once the query is long enough, the scope chips with the grouped results. The shared
/// `SearchSession` decides what to show; this controller only renders its states on the shared
/// screen host.
final class TVSearchResultsViewController: TVScreenViewController, UISearchResultsUpdating {
    private typealias DataSource = UICollectionViewDiffableDataSource<TVSearchSection, TVSearchItem>
    private typealias Snapshot = NSDiffableDataSourceSnapshot<TVSearchSection, TVSearchItem>

    private static let tourSearchSettle: Duration = .seconds(2)

    private let env: TVAppEnvironment
    private let session: SearchSession
    private var dataSource: DataSource!
    private var scope: SearchScope = .all
    private var resultsQuery: String?
    private var renderedKey: String?
    /// Why the top result is what the viewer described, while Crucible Server is what found it.
    private var topFound: FoundTitle?
    /// Whether the line above the results is the offer to find a scene, which is taller than the one that says it is being looked for.
    private var isOffering = false
    /// Whether the viewer pressed for the scene to be found and has not moved since: the cursor then goes to what comes of it.
    private var awaitsScene = false
    private var watchedOverrides: [String: Bool] = [:]
    private var pendingWatched = Set<String>()
    private var serverState: ServerStateFollower?
    private var refreshedFromServer = false
    private lazy var tourSlot = makeTaskSlot()
    private var isTourSearchPending = false

    weak var searchController: UISearchController?
    weak var host: UIViewController?

    init(env: TVAppEnvironment) {
        self.env = env
        session = SearchSession(loader: SearchLoader(api: env.api))
        super.init(layout: UICollectionViewLayout())
        collectionView.collectionViewLayout = makeLayout()
    }

    override var hidesBarsWhileScrolling: Bool { false }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        configureDataSource()
        session.onChange = { [weak self] state in self?.render(state) }
        session.start()
        serverState = ServerStateFollower(isOnScreen: { [weak self] in
            self?.viewIfLoaded?.window != nil
        }, refresh: { [weak self] in
            self?.refreshFromServer()
        })
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("search", feature: true)
    }

    /// Results a title was played or marked from since they were found are asked for again, so their progress and watched
    /// state are the server's.
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        session.resume()
        if serverState?.takeStale() == true { refreshFromServer() }
    }

    /// The marks made here stand in for the server only until its own answer comes back with them in it.
    private func refreshFromServer() {
        refreshedFromServer = true
        session.refresh()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        session.suspend()
        recordTourSearchIfPending()
    }

    func updateSearchResults(for searchController: UISearchController) {
        session.update(query: searchController.searchBar.text, scope: scope)
    }

    /// Searches everything for `words` with nobody typing them, or has a description worked out.
    func search(for words: String, isDescription: Bool = false) {
        scope = .all
        searchController?.searchBar.text = words
        if isDescription { session.find(described: words) } else { session.update(query: words, scope: scope) }
    }

    private var currentText: String? {
        searchController?.searchBar.text
    }

    private var presenter: UIViewController {
        tabBarController ?? host ?? self
    }

    /// The search container presents its search controller, so an alert goes on top of that one: the
    /// container itself always has something presented.
    private var alertPresenter: UIViewController {
        searchController ?? presenter
    }

    private var navigator: UIViewController {
        host ?? self
    }

    private func render(_ state: SearchState) {
        switch state {
        case .idle(let content):
            cancelTourSearch()
            discardOverrides(for: "idle")
            resultsQuery = nil
            renderIdle(content)
        case .loading:
            cancelTourSearch()
            showMessage(.loading(title: nil))
        case .looking(let query, let show):
            cancelTourSearch()
            discardOverrides(for: query)
            resultsQuery = query
            showMessage(.loading(title: SearchCopy.looking(through: show)))
        case .offer(let query, let offer):
            cancelTourSearch()
            discardOverrides(for: query)
            resultsQuery = query
            showMessage(.empty(
                title: offer.trouble == nil ? SearchCopy.noResultsTitle(query: query) : SearchCopy.offerTitle,
                message: SearchCopy.offerMessage(offer),
                symbol: SearchCopy.offerSymbol,
                action: TVStateView.Action(title: offer.trouble == nil ? SearchCopy.offerAction : SearchCopy.retry) { [weak self] in self?.askForScene() }
            ))
        case .missing(let query, let title):
            cancelTourSearch()
            discardOverrides(for: query)
            resultsQuery = query
            showMessage(.empty(
                title: SearchCopy.missingTitle(title),
                message: SearchCopy.missingMessage,
                symbol: title.isShow ? "tv" : "film",
                action: nil
            ))
        case .results(let query, let parts):
            discardOverrides(for: query)
            resultsQuery = query
            renderResults(parts)
        case .empty(let query, let emptyScope):
            cancelTourSearch()
            discardOverrides(for: query)
            resultsQuery = query
            renderEmpty(query: query, scope: emptyScope)
        case .failed(let query, let message):
            cancelTourSearch()
            showMessage(.error(title: SearchCopy.failureTitle, message: message, retryTitle: SearchCopy.retry) { [weak self] in
                self?.session.retry(query)
            })
        }
    }

    /// A watched mark the user just made stands in for the server's answer until the next query
    /// brings fresh data, so each query starts without any.
    private func discardOverrides(for key: String) {
        if renderedKey != key {
            watchedOverrides = [:]
        } else if refreshedFromServer {
            watchedOverrides = watchedOverrides.filter { pendingWatched.contains($0.key) }
        }
        refreshedFromServer = false
        renderedKey = key
    }

    private func showMessage(_ state: TVStateView.State) {
        show(state: state)
        dataSource.apply(Snapshot(), animatingDifferences: false)
    }

    private func renderIdle(_ content: SearchIdleContent) {
        guard !content.isEmpty else {
            showMessage(.empty(title: SearchCopy.idleTitle, message: SearchCopy.idleMessage, symbol: "magnifyingglass", action: nil))
            return
        }
        var snapshot = Snapshot()
        if !content.recents.isEmpty {
            snapshot.appendSections([.recent])
            snapshot.appendItems(content.recents.map { .recent($0) } + [.clearRecents], toSection: .recent)
        }
        if !content.genres.isEmpty {
            snapshot.appendSections([.browse])
            snapshot.appendItems(content.genres.map { .genre($0) }, toSection: .browse)
        }
        if !content.recentlyAdded.isEmpty {
            snapshot.appendSections([.recentlyAdded])
            snapshot.appendItems(content.recentlyAdded.map { .recentlyAdded($0) }, toSection: .recentlyAdded)
        }
        dataSource.applyReconfiguringExisting(snapshot)
        showContent()
    }

    private func renderResults(_ parts: SearchResults.Parts) {
        topFound = parts.topFound
        isOffering = parts.offer != nil && !parts.isLooking
        var snapshot = Snapshot()
        snapshot.appendSections([.scopes])
        snapshot.appendItems(SearchScope.allCases.map { .scope($0) }, toSection: .scopes)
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
        dataSource.applyReconfiguringExisting(snapshot)
        collectionView.collectionViewLayout.invalidateLayout()
        showContent(landingOn: awaitsScene ? Self.outcome(in: parts) : nil)
        if !parts.isLooking { awaitsScene = false }
        scheduleTourSearch()
    }

    private func askForScene() {
        awaitsScene = true
        session.workOutDescription()
    }

    /// The title the description turned out to mean, or the offer that says why it found none.
    private static func outcome(in parts: SearchResults.Parts) -> TVSearchItem? {
        if parts.isLooking { return nil }
        return parts.topFound == nil ? parts.offer.map { .offer($0) } : parts.top.map { .top($0) }
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        if !context.focusHeading.isEmpty { awaitsScene = false }
    }

    /// Ticks the demo tour's Search step once results have stayed on screen without another keystroke, or when the screen is
    /// left with results showing. Ticking on the first partial query would earn the finale while the viewer is still typing, and it
    /// would cover the keyboard mid-word.
    private func scheduleTourSearch() {
        isTourSearchPending = true
        tourSlot.run { [weak self] in
            try? await Task.sleep(for: Self.tourSearchSettle)
            guard !Task.isCancelled else { return }
            self?.recordTourSearchIfPending()
        }
    }

    private func cancelTourSearch() {
        isTourSearchPending = false
        tourSlot.cancel()
    }

    private func recordTourSearchIfPending() {
        guard isTourSearchPending else { return }
        isTourSearchPending = false
        DemoTour.shared.record(.search)
    }

    private func renderEmpty(query: String, scope emptyScope: SearchScope) {
        let action = emptyScope == .all ? nil : TVStateView.Action(title: String(localized: "Search All")) { [weak self] in
            self?.select(scope: .all)
        }
        showMessage(.empty(
            title: SearchCopy.noResultsTitle(query: query),
            message: SearchCopy.noResultsHint(scope: emptyScope),
            symbol: "magnifyingglass",
            action: action
        ))
    }

    private func select(scope newScope: SearchScope) {
        guard newScope != scope else { return }
        scope = newScope
        session.update(query: currentText, scope: newScope)
    }

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, _ in
            guard let self, let section = self.section(at: index) else { return TVShelf.poster(header: false) }
            return self.layout(for: section)
        }
    }

    private func section(at index: Int) -> TVSearchSection? {
        let sections = dataSource?.snapshot().sectionIdentifiers ?? []
        return sections[safe: index]
    }

    private func layout(for section: TVSearchSection) -> NSCollectionLayoutSection {
        let isFiltered = scope != .all
        switch section {
        case .scopes:
            let chips = TVShelf.chips()
            chips.contentInsets.bottom = TVMetrics.shelfTopInset
            return chips
        case .recent:
            return TVShelf.chips(header: true)
        case .browse:
            return TVShelf.genre()
        case .recentlyAdded:
            return TVShelf.poster()
        case .looking:
            return Self.fullWidthSection(height: isOffering ? TVSceneOfferView.height : 60)
        case .topResult:
            return Self.fullWidthSection(height: TVSearchTopResultView.height(for: topFound))
        case .found, .similar:
            return TVShelf.landscape()
        case .movies, .shows:
            return isFiltered ? TVShelf.grid(header: true) : TVShelf.poster()
        case .elsewhere:
            return TVShelf.poster()
        case .episodes:
            return isFiltered
                ? TVShelf.stills(header: true)
                : TVShelf.landscape()
        }
    }

    private static func fullWidthSection(height: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height))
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
        let chips = UICollectionView.CellRegistration<TVChipCell, TVSearchItem> { [weak self] cell, _, item in
            guard let self, let chip = self.chip(for: item) else { return }
            cell.configure(
                with: chip,
                onSelect: { [weak self] _ in self?.activate(chip: item) },
                menu: { [weak self] _ in self?.menu(forChip: item) }
            )
        }
        let genres = TVGenreCell.registration()
        let posters = TVPosterCell.registration()
        let landscapes = TVLandscapeCell.registration()
        let top = TVHostCell.registration { [weak self] (item: PlexMetadata) -> UIView in
            self?.topResultView(for: item) ?? UIView()
        }

        let looking = TVHostCell.registration { (text: String) -> UIView in
            let row = TVStatusRow()
            row.show(text, isBusy: true)
            return row
        }

        let offers = TVHostCell.registration { [weak self] (offer: SceneOffer) -> UIView in
            TVSceneOfferView(offer: offer) { self?.askForScene() }
        }

        dataSource = DataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            switch item {
            case .scope, .recent, .clearRecents:
                return collectionView.dequeueConfiguredReusableCell(using: chips, for: indexPath, item: item)
            case .genre(let genre):
                return collectionView.dequeueConfiguredReusableCell(using: genres, for: indexPath, item: TVSearchCards.genre(genre))
            case .recentlyAdded(let metadata), .movie(let metadata), .show(let metadata):
                let card = TVSearchCards.poster(metadata, watchedOverride: self?.watchedOverrides[metadata.id])
                return collectionView.dequeueConfiguredReusableCell(using: posters, for: indexPath, item: card)
            case .top(let metadata):
                return collectionView.dequeueConfiguredReusableCell(using: top, for: indexPath, item: metadata)
            case .looking(let show):
                return collectionView.dequeueConfiguredReusableCell(using: looking, for: indexPath, item: SearchCopy.looking(through: show))
            case .offer(let offer):
                return collectionView.dequeueConfiguredReusableCell(using: offers, for: indexPath, item: offer)
            case .found(let found):
                let card = TVSearchCards.landscape(found.item, reason: found.reason, watchedOverride: self?.watchedOverrides[found.item.id])
                return collectionView.dequeueConfiguredReusableCell(using: landscapes, for: indexPath, item: card)
            case .similar(let metadata):
                let card = TVSearchCards.landscape(metadata, watchedOverride: self?.watchedOverrides[metadata.id])
                return collectionView.dequeueConfiguredReusableCell(using: landscapes, for: indexPath, item: card)
            case .elsewhere(let hit):
                return collectionView.dequeueConfiguredReusableCell(using: posters, for: indexPath, item: Self.card(for: hit))
            case .episode(let metadata):
                let card = TVSearchCards.episode(
                    metadata, query: self?.resultsQuery, watchedOverride: self?.watchedOverrides[metadata.id]
                )
                return collectionView.dequeueConfiguredReusableCell(using: landscapes, for: indexPath, item: card)
            }
        }
        adopt(dataSource)

        let headers = TVSectionHeaderView.registration { [weak self] indexPath in
            guard let title = self?.section(at: indexPath.section)?.title else { return nil }
            return TVSectionHeader(title: title)
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headers, for: indexPath)
        }
    }

    /// A title only Seerr found: its poster from the viewer's Seerr, its year and where it stands.
    private static func card(for hit: SeerrSearchHit) -> TVCardItem {
        var card = TVCardItem(
            id: "seerr.\(hit.kind.rawValue).\(hit.tmdbID)",
            title: hit.title,
            subtitle: [hit.year.map(String.init), hit.availability == .notRequested ? nil : SeerrCopy.cardLabel(hit.availability)].compactMap { $0 }.joined(separator: " · "),
            placeholderSymbol: hit.kind == .tv ? "tv" : "film"
        )
        card.artworkURL = SeerrAccount.shared.connection.flatMap { SeerrImage.poster(hit.posterPath, base: $0.address) }
        return card
    }

    private func chip(for item: TVSearchItem) -> TVChipItem? {
        switch item {
        case .scope(let chipScope):
            return TVChipItem(
                id: "scope.\(chipScope.rawValue)",
                title: chipScope.title,
                isSelected: chipScope == scope,
                accessibilityHint: String(localized: "Filters the results")
            )
        case .recent(let query):
            return TVChipItem(
                id: "recent.\(query)",
                title: query,
                symbol: "clock.arrow.circlepath",
                accessibilityLabel: String(localized: "Recent search, \(query)"),
                accessibilityHint: String(localized: "Searches again")
            )
        case .clearRecents:
            return TVChipItem(
                id: "recent.clear",
                title: SearchCopy.clearRecents,
                symbol: "xmark",
                accessibilityLabel: String(localized: "Clear recent searches"),
                accessibilityHint: String(localized: "Removes every recent search")
            )
        default:
            return nil
        }
    }

    private func activate(chip item: TVSearchItem) {
        switch item {
        case .scope(let chipScope):
            select(scope: chipScope)
        case .recent(let query):
            scope = .all
            searchController?.searchBar.text = query
            session.select(recent: query)
        case .clearRecents:
            session.clearRecents()
        default:
            break
        }
    }

    private func menu(forChip item: TVSearchItem) -> UIMenu? {
        guard case .recent(let query) = item else { return nil }
        let remove = UIAction(title: SearchCopy.removeRecent, image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            self?.session.removeRecent(query)
        }
        return UIMenu(children: [remove])
    }

    private func topResultView(for item: PlexMetadata) -> UIView {
        let model = SearchTopResultModel(item: item)
        let found = topFound?.item.id == item.id ? topFound : nil
        return TVSearchTopResultView(
            card: TVSearchCards.topResult(item, query: found == nil ? resultsQuery : nil),
            found: found,
            playTitle: model.canPlay ? SearchItemActions.playTitle(for: item) : nil,
            openTitle: Self.openTitle(for: item),
            onPlay: { [weak self] in
                self?.session.rememberCurrentQuery()
                self?.play(item)
            },
            onPlayScene: { [weak self] start in
                guard let self else { return }
                session.rememberCurrentQuery()
                TVScreens.playTitle(env, item: item, resumeSeconds: start, from: presenter)
            },
            onOpen: { [weak self] in
                self?.session.rememberCurrentQuery()
                self?.open(item)
            }
        )
    }

    private static func openTitle(for item: PlexMetadata) -> String {
        switch item.mediaType {
        case "show": return String(localized: "Open Show")
        case "episode": return String(localized: "Open Episode")
        default: return String(localized: "Open Movie")
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .genre(let genre):
            TVNavigation.push(TVGenreBrowseViewController(env: env, genre: genre), from: navigator)
        case .recentlyAdded(let metadata):
            open(metadata)
        case .found(let found):
            session.rememberCurrentQuery()
            open(found.item)
        case .movie(let metadata), .show(let metadata), .episode(let metadata), .similar(let metadata):
            session.rememberCurrentQuery()
            open(metadata)
        case .elsewhere(let hit):
            session.rememberCurrentQuery()
            TVSeerrRequestViewController.open(hit.asMetadata, env: env, isOnServer: false, from: navigator)
        case .scope, .recent, .clearRecents, .top, .looking, .offer:
            break
        }
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first,
              let metadata = dataSource.itemIdentifier(for: indexPath)?.metadata,
              let menu = TVSearchMenus.menu(
                for: metadata,
                watched: watchedOverrides[metadata.id] ?? metadata.isWatched,
                play: { [weak self] in self?.play(metadata) },
                playFromBeginning: { [weak self] in self?.play(metadata, fromBeginning: true) },
                openDetails: { [weak self] in self?.open(metadata) },
                goToShow: { [weak self] showKey in self?.openShow(showKey) },
                setWatched: { [weak self] watched in self?.setWatched(watched, item: metadata) },
                watchlist: TVWatchlistMenu.element(for: metadata, api: env.api, host: self, onChange: { [weak self] in self?.refreshFromServer() }),
                artwork: TVArtworkMenu.elements(for: metadata, api: env.api, host: self) { [weak self] in self?.refreshFromServer() },
                share: TVShareActions.element(for: metadata, api: env.api, host: self)
              )
        else { return nil }
        return TVContextMenu.configuration(menu: menu)
    }

    override func playFocused(at indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath),
              let metadata = item.metadata,
              StartEpisode.canPlay(metadata)
        else { return false }
        if item.isSearchResult {
            session.rememberCurrentQuery()
        }
        play(metadata)
        return true
    }

    private func open(_ item: PlexMetadata) {
        let screen: UIViewController
        switch SearchDestination(item: item) {
        case .movie(let ratingKey):
            screen = TVScreens.movieDetail(env, ratingKey: ratingKey, mediaType: "movie")
        case .show(let ratingKey, let initialSeasonKey):
            screen = TVScreens.showDetail(env, ratingKey: ratingKey, initialSeasonKey: initialSeasonKey)
        case .episode(let ratingKey, _, _):
            screen = TVScreens.movieDetail(env, ratingKey: ratingKey, mediaType: "episode")
        }
        TVNavigation.push(screen, from: navigator)
    }

    private func openShow(_ showKey: String) {
        TVNavigation.push(TVScreens.showDetail(env, ratingKey: showKey, initialSeasonKey: nil), from: navigator)
    }

    private func play(_ item: PlexMetadata, fromBeginning: Bool = false) {
        TVScreens.playTitle(env, item: item, resumeSeconds: fromBeginning ? 0 : nil, from: presenter)
    }

    /// Shows the new watched state at once and tells the server; if the server refuses, the card goes
    /// back to what it showed and an alert says so. A second change of the same title waits for the first.
    private func setWatched(_ watched: Bool, item: PlexMetadata) {
        let ratingKey = item.id
        guard pendingWatched.insert(ratingKey).inserted else { return }
        let previous = watchedOverrides[ratingKey]
        watchedOverrides[ratingKey] = watched
        reconfigure(ratingKey)
        let api = env.api
        Task { [weak self] in
            do {
                try await WatchedService.setWatched(watched, ratingKey: ratingKey, api: api)
                self?.pendingWatched.remove(ratingKey)
            } catch {
                guard let self else { return }
                pendingWatched.remove(ratingKey)
                watchedOverrides[ratingKey] = previous
                reconfigure(ratingKey)
                await presentFailure(title: SearchCopy.watchedFailureTitle(watched: watched), message: error.localizedDescription)
            }
        }
    }

    /// The server usually refuses while the long-press menu is still closing, and `presentAlert` declines
    /// to stack on it, so this waits for the menu to finish. TODO(ds): `presentAlert` could queue behind a
    /// dismissing controller itself.
    private func presentFailure(title: String, message: String) async {
        for _ in 0..<20 {
            if alertPresenter.presentAlert(title: title, message: message) != nil { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    private func reconfigure(_ ratingKey: String) {
        var snapshot = dataSource.snapshot()
        let affected = snapshot.itemIdentifiers.filter { $0.metadata?.id == ratingKey }
        guard !affected.isEmpty else { return }
        snapshot.reconfigureItems(affected)
        dataSource.apply(snapshot, animatingDifferences: false)
    }
}
