import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// A person Trakt knows on Apple TV: their headshot and life story, then the movies and shows they are known for as poster
/// rails, each marked where it stands on the viewer's server and opening its Discover page. The header appears at once
/// from the cast card's person and fills in when the full Trakt profile answers.
@MainActor
final class TVTraktPersonViewController: TVScreenViewController {
    private enum Section: Hashable, Sendable {
        case header, loading, knownFor, movies, shows
    }

    private enum Item: Hashable, Sendable {
        case header
        case loading
        case knownFor
        case movie(String)
        case show(String)
    }

    private let env: TVAppEnvironment
    private let person: DiscoveryPerson
    private var loaded: DiscoveryPerson?
    private var isLoading = false
    private var failure: String?
    private var reloadOnAppear = false
    private var didFinishLoading = false
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private lazy var loadSlot = makeTaskSlot()
    private lazy var availability = TVDiscoveryAvailabilityLoader(api: env.api)

    init(env: TVAppEnvironment, person: DiscoveryPerson) {
        self.env = env
        self.person = person
        super.init(layout: UICollectionViewLayout())
        title = person.name
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func installViews() {
        super.installViews()
        collectionView.accessibilityIdentifier = "discover.person"
        collectionView.collectionViewLayout = makeLayout()
        configureDataSource()
        adopt(dataSource)
        availability.onResolved = { [weak self] item in
            self?.availabilityResolved(item)
        }
        applySnapshot()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        didFinishLoading = true
        load()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        guard reloadOnAppear else { return }
        reloadOnAppear = false
        if failure != nil || loaded == nil {
            load()
        } else {
            refreshAvailability()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        reloadOnAppear = true
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("discover", feature: true)
    }

    // MARK: - Loading

    private func load() {
        loadSlot.run { [weak self] in
            guard let self else { return }
            await self.fetch()
        }
    }

    private func fetch() async {
        isLoading = true
        failure = nil
        applySnapshot()
        guard person.id > 0 else {
            isLoading = false
            applySnapshot()
            return
        }
        do {
            let profile = try await DiscoveryStore.shared.person(id: person.id)
            guard !Task.isCancelled else { return }
            loaded = profile
            isLoading = false
            applySnapshot()
        } catch {
            guard !Task.isCancelled else { return }
            isLoading = false
            failure = error.localizedDescription
            applySnapshot()
        }
    }

    private var credits: DiscoveryPerson { loaded ?? person }

    private var movieItems: [DiscoveryItem] { Self.deduped(credits.movies) }
    private var showItems: [DiscoveryItem] { Self.deduped(credits.shows) }
    private var allCredits: [DiscoveryItem] { movieItems + showItems }

    private static func deduped(_ items: [DiscoveryItem]) -> [DiscoveryItem] {
        var seen = Set<String>()
        return items.filter { seen.insert($0.id).inserted }
    }

    private func entry(for item: Item) -> DiscoveryItem? {
        switch item {
        case .movie(let id): return movieItems.first { $0.id == id }
        case .show(let id): return showItems.first { $0.id == id }
        default: return nil
        }
    }

    private func entry(id: String, kind: DiscoveryKind) -> DiscoveryItem? {
        switch kind {
        case .movie: return movieItems.first { $0.id == id }
        case .show: return showItems.first { $0.id == id }
        }
    }

    // MARK: - Layout

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, _ in
            guard let self, let section = self.dataSource?.sectionIdentifier(for: index) else { return Self.block(estimated: 200) }
            switch section {
            case .header: return Self.headerSection()
            case .loading: return Self.loadingSection()
            case .knownFor: return Self.headingSection()
            case .movies, .shows: return TVShelf.poster()
            }
        }
    }

    private static func block(estimated: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(estimated))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        return NSCollectionLayoutSection(group: group)
    }

    private static func headerSection() -> NSCollectionLayoutSection {
        let section = block(estimated: 460)
        section.contentInsets = NSDirectionalEdgeInsets(top: TVMetrics.tabBarClearance, leading: 0, bottom: 0, trailing: 0)
        return section
    }

    private static func headingSection() -> NSCollectionLayoutSection {
        let section = block(estimated: 100)
        section.contentInsets = NSDirectionalEdgeInsets(top: TVMetrics.shelfTopInset, leading: 0, bottom: 0, trailing: 0)
        return section
    }

    private static func loadingSection() -> NSCollectionLayoutSection {
        let height = TVCardStyle.poster.artworkSize.height + 2 * TVMetrics.shelfVerticalInset
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: TVMetrics.shelfTopInset, leading: 0, bottom: TVMetrics.shelfBottomInset, trailing: 0)
        return section
    }

    // MARK: - Snapshot

    private func applySnapshot() {
        guard let dataSource else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.header])
        snapshot.appendItems([.header], toSection: .header)
        let movies = movieItems
        let shows = showItems
        if isLoading, movies.isEmpty, shows.isEmpty, failure == nil {
            snapshot.appendSections([.loading])
            snapshot.appendItems([.loading], toSection: .loading)
        } else if failure == nil, !movies.isEmpty || !shows.isEmpty {
            snapshot.appendSections([.knownFor])
            snapshot.appendItems([.knownFor], toSection: .knownFor)
            if !movies.isEmpty {
                snapshot.appendSections([.movies])
                snapshot.appendItems(movies.map { .movie($0.id) }, toSection: .movies)
            }
            if !shows.isEmpty {
                snapshot.appendSections([.shows])
                snapshot.appendItems(shows.map { .show($0.id) }, toSection: .shows)
            }
        }
        let existing = Set(dataSource.snapshot().itemIdentifiers)
        let survivors = snapshot.itemIdentifiers.filter { existing.contains($0) }
        var updated = snapshot
        updated.reconfigureItems(survivors)
        dataSource.apply(updated, animatingDifferences: false)
        if failure == nil, !allCredits.isEmpty {
            availability.resolve(allCredits)
        }
        if didFinishLoading {
            renderState()
        }
    }

    private func renderState() {
        if let failure {
            show(state: .error(
                title: DiscoveryCopy.loadFailed,
                message: failure,
                retryTitle: String(localized: "Retry"),
                retry: { [weak self] in self?.load() },
                secondary: TVStateView.Action(title: String(localized: "Back")) { [weak self] in
                    guard let self else { return }
                    TVNavigation.pop(from: self)
                }
            ))
            return
        }
        let movies = movieItems
        let shows = showItems
        if isLoading, movies.isEmpty, shows.isEmpty {
            if isShowingState { showContent() }
            return
        }
        if movies.isEmpty, shows.isEmpty {
            show(state: .empty(
                title: DiscoveryCopy.emptyTitle,
                message: nil,
                symbol: "film.stack",
                action: TVStateView.Action(title: String(localized: "Back")) { [weak self] in
                    guard let self else { return }
                    TVNavigation.pop(from: self)
                }
            ))
            return
        }
        if isShowingState { showContent() }
        claimFocusIfLost()
    }

    // MARK: - Cells

    private func configureDataSource() {
        let header = TVTraktPersonHeaderCell.registration { [weak self] in
            self?.credits ?? DiscoveryPerson(id: 0, name: "")
        }
        let loading = TVHostCell.registration { (_: Int) -> UIView in
            TVSkeletonShelfView(style: .poster, count: TVCardStyle.poster.gridColumns)
        }
        let heading = TVTraktPersonHeadingCell.registration { DiscoveryCopy.knownFor }
        let poster = TVPosterCell.registration()
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            switch item {
            case .header:
                return collectionView.dequeueConfiguredReusableCell(using: header, for: indexPath, item: 0)
            case .loading:
                return collectionView.dequeueConfiguredReusableCell(using: loading, for: indexPath, item: 0)
            case .knownFor:
                return collectionView.dequeueConfiguredReusableCell(using: heading, for: indexPath, item: 0)
            case .movie(let id):
                let entry = self?.entry(id: id, kind: .movie)
                let card = entry.map { self?.card(for: $0) ?? TVCardItem(id: id, title: "") } ?? TVCardItem(id: id, title: "")
                let cell = collectionView.dequeueConfiguredReusableCell(using: poster, for: indexPath, item: card)
                cell.accessibilityIdentifier = "discover.person.card.\(id)"
                return cell
            case .show(let id):
                let entry = self?.entry(id: id, kind: .show)
                let card = entry.map { self?.card(for: $0) ?? TVCardItem(id: id, title: "") } ?? TVCardItem(id: id, title: "")
                let cell = collectionView.dequeueConfiguredReusableCell(using: poster, for: indexPath, item: card)
                cell.accessibilityIdentifier = "discover.person.card.\(id)"
                return cell
            }
        }
        let sectionHeader = TVSectionHeaderView.registration { [weak self] indexPath in self?.sectionHeader(at: indexPath) }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: sectionHeader, for: indexPath)
        }
    }

    private func sectionHeader(at indexPath: IndexPath) -> TVSectionHeader? {
        guard let section = dataSource.sectionIdentifier(for: indexPath.section) else { return nil }
        switch section {
        case .movies: return TVSectionHeader(title: DiscoveryCopy.movies)
        case .shows: return TVSectionHeader(title: DiscoveryCopy.shows)
        default: return nil
        }
    }

    // MARK: - Cards and availability

    private func card(for item: DiscoveryItem) -> TVCardItem {
        let answer = availability.state(for: item)
        let displayed = Self.displayedAvailability(answer)
        var card = TVCardItem(
            id: item.id,
            title: item.title,
            subtitle: item.metaLine,
            placeholderSymbol: item.kind == .show ? "tv" : "film"
        )
        card.artworkURL = item.posterURL ?? item.thumbURL
        card.badgeText = DiscoveryCopy.badge(displayed)
        card.badgeTint = answer.isOnServer ? .gold : .trakt
        card.badgeTrailing = true
        card.rating = item.visibleRating
        return card
    }

    /// A card's badge says nothing while nobody has asked: Seerr's "Not Requested" is the absence of a state, not a state.
    private static func displayedAvailability(_ availability: DiscoveryAvailability) -> DiscoveryAvailability {
        if case .inSeerr(.notRequested) = availability { return .notAvailable }
        return availability
    }

    private func availabilityResolved(_ item: DiscoveryItem) {
        guard let dataSource else { return }
        let identifier: Item = item.kind == .movie ? .movie(item.id) : .show(item.id)
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(identifier) != nil else { return }
        snapshot.reconfigureItems([identifier])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func refreshAvailability() {
        availability.forget()
        let entries = allCredits
        availability.resolve(entries)
        guard let dataSource else { return }
        var snapshot = dataSource.snapshot()
        let cards = snapshot.itemIdentifiers.filter { item in
            switch item {
            case .movie, .show: true
            default: false
            }
        }
        guard !cards.isEmpty else { return }
        snapshot.reconfigureItems(cards)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: - Selection and focus

    override func initialFocusIndexPath() -> IndexPath? {
        let first = dataSource.snapshot().itemIdentifiers.first { item in
            switch item {
            case .header, .movie, .show: true
            default: false
            }
        }
        return first.flatMap { dataSource.indexPath(for: $0) }
    }

    private func claimFocusIfLost() {
        guard !isShowingState, initialFocusIndexPath() != nil else { return }
        let focused = UIFocusSystem.focusSystem(for: view)?.focusedItem as? UIView
        if let focused, focused.window != nil, focused.isDescendant(of: view) || focused.isDescendant(of: tabBarController?.tabBar ?? UIView()) {
            return
        }
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath), let entry = entry(for: item) else { return }
        availability.resolve([entry])
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .movie, .show: true
        default: false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath), let entry = entry(for: item) else { return }
        TVDiscoveryActions.open(entry, env: env, from: self)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first,
              let item = dataSource.itemIdentifier(for: indexPath),
              let entry = entry(for: item)
        else { return nil }
        let menu = TVDiscoveryActions.menu(for: entry, env: env, host: self, onChange: { [weak self] in
            self?.refreshAvailability()
        })
        return TVContextMenu.configuration(menu: menu)
    }
}
