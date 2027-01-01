import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// A person's page, the one every cast and crew bubble opens: their face as large as the screen allows, the titles they are
/// known for as a wall of stills, their life, the whole filmography by department, what the server has of theirs and the
/// rest of the cast they were opened from. It opens with what the bubble knew and fills as Plex and the server answer.
final class PersonViewController: CardCollectionViewController {
    enum Section: Hashable {
        case hero, note, knownFor, biography, biographyCredit, facts, portraits, departments, filmography, filmographyMore, library, castmates, footer
    }

    enum Item: Hashable {
        case hero
        case note(String)
        case knownFor(String)
        case biography
        case biographyCredit
        case fact(Int)
        case portrait(Int)
        case departments
        case credit(String)
        case showAll
        case library(String)
        case castmate(Int)
        case footer
    }

    let api: APIClient
    private(set) var seed: PersonSeed
    private(set) var page: PersonPage
    private(set) var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var coverWatch: CoverWatch?
    private var loadTask: Task<Void, Never>?
    private var department = 0
    private var showsWholeFilmography = false
    private var isBiographyExpanded = false
    private var barIsOpaque: Bool?
    private let refresher = UIRefreshControl()
    var retainedPlayer: AnyObject?

    init(api: APIClient, seed: PersonSeed) {
        self.api = api
        self.seed = seed
        self.page = PersonPage(seed: seed, isLoadingProfile: seed.tagKey != nil, isLoadingCredits: seed.tagKey != nil)
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { loadTask?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.backButtonTitle = seed.name
        navigationItem.largeTitleDisplayMode = .never
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.accessibilityIdentifier = "person.page"
        collectionView.allowsKeyboardFocus()
        collectionView.collectionViewLayout = makeLayout()
        refresher.addAction(UIAction { [weak self] _ in self?.load(force: true) }, for: .valueChanged)
        collectionView.refreshControl = refresher
        configureDataSource()
        coverWatch = .redrawing { [weak self] in self?.dataSource }
        applySnapshot()
        load(force: false)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateNavigationBar()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("person", feature: true)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { [weak self] _ in self?.reconfigure([.hero]) })
    }

    // MARK: - Loading

    private func load(force: Bool) {
        loadTask?.cancel()
        let seed = seed
        let api = api
        loadTask = Task { [weak self] in
            for await page in PersonPageLoader.pages(seed, api: api, force: force) {
                guard let self, !Task.isCancelled else { return }
                self.show(page)
            }
            self?.refresher.endRefreshing()
        }
    }

    private func show(_ next: PersonPage) {
        let heroChanged = next.name != page.name || next.portraitPath != page.portraitPath || next.eyebrow != page.eyebrow
            || next.lifeLine != page.lifeLine || next.links != page.links
        page = next
        navigationItem.backButtonTitle = next.name
        if department >= next.filmography.count { department = 0 }
        applySnapshot()
        if heroChanged { reconfigure([.hero]) }
        reconfigure(visibleContentItems())
    }

    private func visibleContentItems() -> [Item] {
        collectionView.indexPathsForVisibleItems.compactMap { dataSource.itemIdentifier(for: $0) }.filter { $0 != .hero }
    }

    func reconfigure(_ items: [Item]) {
        guard dataSource != nil else { return }
        var snapshot = dataSource.snapshot()
        let present = items.filter { snapshot.indexOfItem($0) != nil }
        guard !present.isEmpty else { return }
        snapshot.reconfigureItems(present)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: - Content

    var isWide: Bool { Theme.Room(width: view.bounds.width, height: view.bounds.height) != .compact }

    var currentSection: PersonFilmographySection? {
        page.filmography.indices.contains(department) ? page.filmography[department] : nil
    }

    var shownCredits: [PersonCreditCard] {
        guard let section = currentSection else { return [] }
        let cards = SortableList.filmography.sorted(section.cards)
        return showsWholeFilmography ? cards : Array(cards.prefix(PersonPage.filmographyPreview))
    }

    private func applySnapshot() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.hero])
        snapshot.appendItems([.hero], toSection: .hero)
        let notes = noteTexts()
        if !notes.isEmpty {
            snapshot.appendSections([.note])
            snapshot.appendItems(notes.map(Item.note), toSection: .note)
        }
        let known = page.knownFor
        if !known.isEmpty {
            snapshot.appendSections([.knownFor])
            snapshot.appendItems(known.map { .knownFor($0.id) }, toSection: .knownFor)
        }
        if page.biography != nil {
            snapshot.appendSections([.biography])
            snapshot.appendItems([.biography], toSection: .biography)
            if page.biographyCredit != nil {
                snapshot.appendSections([.biographyCredit])
                snapshot.appendItems([.biographyCredit], toSection: .biographyCredit)
            }
        }
        if !page.facts.isEmpty {
            snapshot.appendSections([.facts])
            snapshot.appendItems(page.facts.indices.map(Item.fact), toSection: .facts)
        }
        if page.portraits.count > 1 {
            snapshot.appendSections([.portraits])
            snapshot.appendItems(page.portraits.indices.map(Item.portrait), toSection: .portraits)
        }
        if let section = currentSection {
            if page.filmography.count > 1 {
                snapshot.appendSections([.departments])
                snapshot.appendItems([.departments], toSection: .departments)
            }
            snapshot.appendSections([.filmography])
            snapshot.appendItems(shownCredits.map { .credit($0.id) }, toSection: .filmography)
            if section.cards.count > PersonPage.filmographyPreview {
                snapshot.appendSections([.filmographyMore])
                snapshot.appendItems([.showAll], toSection: .filmographyMore)
            }
        }
        if !page.libraryTitles.isEmpty {
            snapshot.appendSections([.library])
            snapshot.appendItems(page.libraryTitles.map { .library($0.id) }, toSection: .library)
        }
        if !page.castmates.isEmpty {
            snapshot.appendSections([.castmates])
            snapshot.appendItems(page.castmates.indices.map(Item.castmate), toSection: .castmates)
        }
        if page.sourceLine != nil {
            snapshot.appendSections([.footer])
            snapshot.appendItems([.footer], toSection: .footer)
        }
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// What the page says about itself under the hero: still loading, Plex knows nothing, or Plex could not be asked.
    private func noteTexts() -> [String] {
        if page.isEmpty { return [page.isFallback && !PersonProfileStore.shared.canAsk(seed.tagKey) && seed.tagKey != nil ? PersonCopy.signInForProfile : PersonCopy.noLibraryTitles] }
        guard !page.isLoading else { return [] }
        if page.isFallback, seed.tagKey != nil { return [PersonProfileStore.shared.canAsk(seed.tagKey) ? PersonCopy.profileUnavailable : PersonCopy.signInForProfile] }
        if page.profile == nil, page.groups.isEmpty, seed.tagKey != nil { return [PersonCopy.noProfile] }
        return []
    }

    func card(_ id: String) -> PersonCreditCard? {
        page.knownFor.first { $0.id == id } ?? page.filmography.lazy.flatMap(\.cards).first { $0.id == id }
    }

    func libraryTitle(_ id: String) -> PlexMetadata? {
        page.libraryTitles.first { $0.id == id }
    }

    // MARK: - Layout

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            guard let self, let section = self.dataSource?.sectionIdentifier(for: index) else {
                return DetailLayout.fullWidth(top: 0, environment: environment)
            }
            return self.layout(for: section, environment: environment)
        }
    }

    private func layout(for section: Section, environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        switch section {
        case .hero:
            let width = environment.container.effectiveContentSize.width
            let height = PersonHeroConfiguration.height(width: width, screenHeight: view.bounds.height, isWide: isWide)
            let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(height))
            let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
            return NSCollectionLayoutSection(group: group)
        case .note:
            return DetailLayout.rows(top: Theme.Space.s, header: false, environment: environment)
        case .knownFor:
            return PersonLayout.knownForRail(environment)
        case .biography:
            return PersonLayout.biography(environment)
        case .biographyCredit:
            return DetailLayout.rows(top: Theme.Space.xxs, header: false, environment: environment)
        case .facts:
            return PersonLayout.facts(environment)
        case .portraits:
            return PersonLayout.portraits(environment)
        case .departments:
            return DetailLayout.rows(top: Theme.Space.s, header: true, environment: environment)
        case .filmography:
            let rows = PersonLayout.filmography(environment)
            if page.filmography.count < 2 { rows.boundarySupplementaryItems = [DetailLayout.header()] }
            return rows
        case .filmographyMore:
            return DetailLayout.rows(top: 0, header: false, environment: environment)
        case .library:
            return DetailLayout.posterRail(environment, bottom: Theme.Space.l)
        case .castmates:
            let rail = DetailLayout.castRail(environment)
            rail.contentInsets.bottom = Theme.Space.l
            return rail
        case .footer:
            return DetailLayout.rows(top: Theme.Space.s, bottom: Theme.Space.xl, header: false, environment: environment)
        }
    }

    // MARK: - Data source

    private func configureDataSource() {
        let hero = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = self.heroConfiguration()
        }
        let note = UICollectionView.CellRegistration<UICollectionViewCell, String> { cell, _, text in
            cell.contentConfiguration = PersonNoteConfiguration(text: text, style: .message, symbol: "info.circle")
        }
        let knownFor = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let self, let card = self.card(id) else { return }
            cell.contentConfiguration = PersonLayout.knownForConfiguration(card)
        }
        let biography = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, item in
            guard let self else { return }
            if item == .biographyCredit {
                cell.contentConfiguration = PersonNoteConfiguration(
                    text: self.page.biographyCredit ?? "", style: self.page.biographyArticle == nil ? .footnote : .source,
                    symbol: self.page.biographyArticle == nil ? nil : "arrow.up.right"
                )
            } else {
                cell.contentConfiguration = self.biographyConfiguration()
            }
        }
        let fact = UICollectionView.CellRegistration<UICollectionViewCell, Int> { [weak self] cell, _, index in
            guard let self, self.page.facts.indices.contains(index) else { return }
            let fact = self.page.facts[index]
            cell.contentConfiguration = DetailFactConfiguration(key: fact.label, value: fact.value)
        }
        let portrait = UICollectionView.CellRegistration<UICollectionViewCell, Int> { [weak self] cell, _, index in
            guard let self, self.page.portraits.indices.contains(index) else { return }
            cell.contentConfiguration = PersonPortraitConfiguration(path: self.page.portraits[index], label: self.page.name)
        }
        let departments = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = PersonDepartmentsConfiguration(
                titles: self.page.filmography.map(\.title), selected: self.department,
                onSelect: { [weak self] index in self?.selectDepartment(index) }
            )
        }
        let credit = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let self, let card = self.card(id) else { return }
            cell.contentConfiguration = PersonCreditRowConfiguration(card: card)
        }
        let button = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            let count = self.currentSection?.cards.count ?? 0
            let text = self.showsWholeFilmography ? PersonCopy.showLess : "\(PersonCopy.showAll) (\(count))"
            cell.contentConfiguration = PersonNoteConfiguration(text: text, style: .button, symbol: self.showsWholeFilmography ? "chevron.up" : "chevron.down")
        }
        let library = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let self, let item = self.libraryTitle(id) else { return }
            cell.contentConfiguration = DetailLayout.posterConfiguration(for: item)
        }
        let castmate = UICollectionView.CellRegistration<UICollectionViewCell, Int> { [weak self] cell, _, index in
            guard let self, self.page.castmates.indices.contains(index) else { return }
            let mate = self.page.castmates[index]
            cell.contentConfiguration = CastContentConfiguration(thumbPath: mate.thumb, name: mate.tag ?? "", role: mate.role)
        }
        let footer = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            cell.contentConfiguration = PersonNoteConfiguration(text: self?.page.sourceLine ?? "", style: .footnote, symbol: "person.text.rectangle")
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, indexPath, item in
            switch item {
            case .hero: cv.dequeueConfiguredReusableCell(using: hero, for: indexPath, item: item)
            case .note(let text): cv.dequeueConfiguredReusableCell(using: note, for: indexPath, item: text)
            case .knownFor(let id): cv.dequeueConfiguredReusableCell(using: knownFor, for: indexPath, item: id)
            case .biography, .biographyCredit: cv.dequeueConfiguredReusableCell(using: biography, for: indexPath, item: item)
            case .fact(let index): cv.dequeueConfiguredReusableCell(using: fact, for: indexPath, item: index)
            case .portrait(let index): cv.dequeueConfiguredReusableCell(using: portrait, for: indexPath, item: index)
            case .departments: cv.dequeueConfiguredReusableCell(using: departments, for: indexPath, item: item)
            case .credit(let id): cv.dequeueConfiguredReusableCell(using: credit, for: indexPath, item: id)
            case .showAll: cv.dequeueConfiguredReusableCell(using: button, for: indexPath, item: item)
            case .library(let id): cv.dequeueConfiguredReusableCell(using: library, for: indexPath, item: id)
            case .castmate(let index): cv.dequeueConfiguredReusableCell(using: castmate, for: indexPath, item: index)
            case .footer: cv.dequeueConfiguredReusableCell(using: footer, for: indexPath, item: item)
            }
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, indexPath in
            guard let self, let section = self.dataSource.sectionIdentifier(for: indexPath.section) else { return }
            var config = SectionHeaderConfiguration(title: self.headerTitle(section))
            if section == .departments || section == .filmography, let cards = self.currentSection?.cards, cards.count > 1 {
                config.actionTitle = String(localized: "Sort")
                config.actionMenu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
                    let cards = self?.currentSection?.cards ?? []
                    completion(SortMenu.elements(SortableList.filmography.menu(for: cards)) { [weak self] key in
                        SortableList.filmography.select(key: key)
                        self?.applySnapshot()
                    })
                }])
            }
            cell.contentConfiguration = config
        }
        dataSource.supplementaryViewProvider = { cv, _, indexPath in
            cv.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private func headerTitle(_ section: Section) -> String {
        switch section {
        case .knownFor: PersonCopy.knownFor
        case .biography: PersonCopy.biography
        case .facts: PersonCopy.about
        case .portraits: PersonCopy.portraits
        case .departments, .filmography: PersonCopy.filmography
        case .library: PersonCopy.inYourLibrary
        case .castmates: seed.fromTitle.map(PersonCopy.moreFrom) ?? PersonCopy.castAndCrew
        default: ""
        }
    }

    private func heroConfiguration() -> PersonHeroConfiguration {
        PersonHeroConfiguration(
            name: page.name,
            eyebrow: page.eyebrow,
            lifeLine: page.lifeLine,
            portraitPath: page.portraitPath,
            coverPath: page.coverPath,
            links: page.links,
            accessibilityLabel: page.accessibilityLabel,
            isWide: isWide,
            onPortrait: { [weak self] in self?.openPortrait(at: 0) },
            onLink: { [weak self] link in self?.openLink(link) }
        )
    }

    private func biographyConfiguration() -> DetailOverviewConfiguration {
        let text = page.biography ?? ""
        let lines = isWide ? 6 : 4
        let width = DetailLayout.textWidth(in: view.bounds.size)
        return DetailOverviewConfiguration(
            text: text,
            collapsedLines: lines,
            isExpanded: isBiographyExpanded,
            isTruncatable: DetailOverviewConfiguration.needsTruncation(text, width: width, lines: lines),
            onToggle: { [weak self] in
                guard let self else { return }
                self.isBiographyExpanded.toggle()
                self.reconfigure([.biography])
                self.collectionView.collectionViewLayout.invalidateLayout()
            },
            translationKey: page.seed.tagKey.map { "person.\($0)" }
        )
    }

    func setShowsWholeFilmography(_ whole: Bool) {
        showsWholeFilmography = whole
        applySnapshot()
        reconfigure([.showAll])
    }

    /// Reads the page again in place after a title's state changed from its menu.
    func reloadQuietly() {
        load(force: false)
    }

    private func selectDepartment(_ index: Int) {
        guard index != department, page.filmography.indices.contains(index) else { return }
        department = index
        showsWholeFilmography = false
        applySnapshot()
        reconfigure([.showAll])
    }

    // MARK: - Scrolling

    override func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateNavigationBar()
        guard let cell = collectionView.cellForItem(at: IndexPath(item: 0, section: 0)),
              let hero = cell.contentView as? PersonHeroContentView ?? cell.contentView.subviews.first as? PersonHeroContentView else { return }
        hero.setScrollOffset(scrollView.contentOffset.y + scrollView.adjustedContentInset.top)
    }

    /// The bar stays clear over the portrait and takes its material once the name has scrolled under it.
    private func updateNavigationBar() {
        let heroHeight = PersonHeroConfiguration.height(width: view.bounds.width, screenHeight: view.bounds.height, isWide: isWide)
        let passed = collectionView.contentOffset.y > heroHeight - view.safeAreaInsets.top - 120
        guard passed != barIsOpaque else { return }
        barIsOpaque = passed
        let appearance = UINavigationBarAppearance()
        if passed {
            appearance.configureWithDefaultBackground()
        } else {
            appearance.configureWithTransparentBackground()
        }
        navigationItem.standardAppearance = appearance
        navigationItem.scrollEdgeAppearance = appearance
        navigationItem.compactAppearance = appearance
        navigationItem.title = passed ? page.name : nil
    }
}
