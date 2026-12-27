import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// A person's page on Apple TV: their portrait down the right of the screen behind their name, life and biography, their
/// links, facts, the titles they are known for, their filmography by department, portraits, what the server has of theirs
/// and the rest of the cast they came from. Known For sits under the portrait; further down, the focused title's own still
/// takes the screen behind the shelves, and the portrait returns when focus comes back up. It opens with what the cast
/// card knew and fills as Plex and the server answer.
@MainActor
final class TVPersonViewController: TVScreenViewController {
    enum Section: Hashable, Sendable {
        case header, links, synopsis, biographyCredit, facts, knownFor, portraits, departments, department(String), filmographyMore, library, castmates, footer
    }

    enum Item: Hashable, Sendable {
        case header, link(String), synopsis, biographyCredit, facts, knownFor(String), portrait(Int), department(String), credit(String, String), showAll, library(String), castmate(Int), footer
    }

    private static let heroHeight: CGFloat = 520

    private let env: TVAppEnvironment
    private let seed: PersonSeed
    private var page: PersonPage
    private var selectedDepartmentType: String?
    private var showsWholeFilmography = false
    private var needsReload = false
    private var didFinishLoading = false
    private var showsBiographyHeader = false
    private let backdrop = TVBackdropView()
    private let portrait = TVPersonPortraitView()
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private lazy var loadSlot = makeTaskSlot()
    private lazy var actions = TVHomeActions(env: env, onChange: { [weak self] in self?.reload() })

    init(env: TVAppEnvironment, seed: PersonSeed) {
        self.env = env
        self.seed = seed
        page = Self.initialPage(seed: seed)
        super.init(layout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The page the loader hands back first: the cached face, the loading flags the loader starts with, and library loading
    /// switched on for anyone whose server titles can be listed, so the opening frame never claims to be empty.
    private static func initialPage(seed: PersonSeed) -> PersonPage {
        let tagKey = seed.tagKey.flatMap { PersonProfileStore.shared.hasAccount ? $0 : nil }
        let cached = tagKey.flatMap { PersonProfileStore.shared.cachedProfile($0) } ?? nil
        let readsLibrary = PersonFilmography.canOpen(seed.role)
        return PersonPage(
            seed: seed,
            profile: cached,
            isLoadingProfile: tagKey != nil,
            isLoadingCredits: tagKey != nil,
            isLoadingLibrary: readsLibrary,
            isFallback: tagKey == nil
        )
    }

    override func installViews() {
        super.installViews()
        [backdrop, portrait].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        view.insertSubview(backdrop, at: 0)
        view.insertSubview(portrait, aboveSubview: backdrop)
        NSLayoutConstraint.activate([backdrop, portrait].flatMap { layer in [
            layer.topAnchor.constraint(equalTo: view.topAnchor),
            layer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            layer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            layer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ] })
        collectionView.accessibilityIdentifier = "person.page"
        collectionView.collectionViewLayout = makeLayout()
        configureDataSource()
        adopt(dataSource)
        apply()
        showContent()
        reload()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        didFinishLoading = true
        updateEmptyState()
        claimFocusIfLost()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if needsReload {
            needsReload = false
            reload()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        needsReload = true
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("person", feature: true)
        claimFocusIfLost()
    }

    private func reload(force: Bool = false) {
        let seed = seed
        let api = env.api
        loadSlot.run { [weak self] in
            for await page in PersonPageLoader.pages(seed, api: api, force: force) {
                guard let self, !Task.isCancelled else { return }
                self.page = page
                self.apply()
            }
        }
    }

    private func refresh() {
        reload(force: true)
    }

    // MARK: - Content

    private var currentSection: PersonFilmographySection? {
        if let selectedDepartmentType, let chosen = page.filmography.first(where: { $0.type == selectedDepartmentType }) {
            return chosen
        }
        return page.filmography.first
    }

    private func shownCredits(in section: PersonFilmographySection) -> [PersonCreditCard] {
        let cards = SortableList.filmography.sorted(section.cards)
        return showsWholeFilmography ? cards : Array(cards.prefix(PersonPage.filmographyPreview))
    }

    private var showAllTitle: String {
        let count = currentSection?.cards.count ?? 0
        return showsWholeFilmography ? PersonCopy.showLess : "\(PersonCopy.showAll) (\(count))"
    }

    private func apply() {
        portrait.setName(page.name)
        portrait.show(path: page.portraitPath)
        portrait.showCover(path: page.coverPath)

        let biographyHeader = page.biography != nil
        let headerChanged = biographyHeader != showsBiographyHeader
        showsBiographyHeader = biographyHeader

        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.header])
        snapshot.appendItems([.header], toSection: .header)

        let links = uniqueLinks(page.links)
        if !links.isEmpty {
            snapshot.appendSections([.links])
            snapshot.appendItems(links.map { .link($0.kind.rawValue) }, toSection: .links)
        }
        let known = uniqueKnownFor(page.knownFor)
        if !known.isEmpty {
            snapshot.appendSections([.knownFor])
            snapshot.appendItems(known.map { .knownFor($0.id) }, toSection: .knownFor)
        }
        if let text = synopsisText, !text.isEmpty {
            snapshot.appendSections([.synopsis])
            snapshot.appendItems([.synopsis], toSection: .synopsis)
        }
        if let credit = page.biographyCredit, !credit.isEmpty {
            snapshot.appendSections([.biographyCredit])
            snapshot.appendItems([.biographyCredit], toSection: .biographyCredit)
        }
        if !informationFacts.isEmpty {
            snapshot.appendSections([.facts])
            snapshot.appendItems([.facts], toSection: .facts)
        }
        let portraits = page.portraits
        if portraits.count > 1 {
            snapshot.appendSections([.portraits])
            snapshot.appendItems(portraits.indices.map(Item.portrait), toSection: .portraits)
        }
        let filmography = page.filmography
        if filmography.count > 1 {
            snapshot.appendSections([.departments])
            snapshot.appendItems(filmography.map { .department($0.type) }, toSection: .departments)
        }
        if let section = currentSection {
            snapshot.appendSections([.department(section.type)])
            let cards = uniqueCredits(shownCredits(in: section))
            snapshot.appendItems(cards.map { .credit(section.type, $0.id) }, toSection: .department(section.type))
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
        snapshot.appendSections([.footer])
        snapshot.appendItems([.footer], toSection: .footer)
        dataSource.applyReconfiguringExisting(snapshot)
        if headerChanged {
            collectionView.collectionViewLayout.invalidateLayout()
        }
        refreshHeaders()
        if didFinishLoading {
            updateEmptyState()
            claimFocusIfLost()
        }
    }

    private func uniqueLinks(_ links: [PlexPersonLink]) -> [PlexPersonLink] {
        var seen = Set<PlexPersonLink.Kind>()
        return links.filter { seen.insert($0.kind).inserted }
    }

    private func uniqueKnownFor(_ cards: [PersonCreditCard]) -> [PersonCreditCard] {
        uniqueCredits(cards)
    }

    private func uniqueCredits(_ cards: [PersonCreditCard]) -> [PersonCreditCard] {
        var seen = Set<String>()
        return cards.filter { seen.insert($0.id).inserted }
    }

    /// A page with nothing to show says so across the middle of the screen, so the portrait steps back from behind the words.
    private func updateEmptyState() {
        guard page.isEmpty else {
            if isShowingState {
                showContent()
                portrait.setReceded(false)
            }
            return
        }
        portrait.setReceded(true)
        let noun = page.name.isEmpty ? String(localized: "Nothing to Show") : page.name
        show(state: .empty(
            title: noun,
            message: noteText ?? PersonCopy.noLibraryTitles,
            symbol: "person.crop.circle",
            action: emptyAction()
        ))
    }

    private func emptyAction() -> TVStateView.Action {
        if canRetryEmptyPage {
            return TVStateView.Action(title: String(localized: "Refresh")) { [weak self] in self?.refresh() }
        }
        return TVStateView.Action(title: String(localized: "Back")) { [weak self] in
            guard let self else { return }
            TVNavigation.pop(from: self)
        }
    }

    private var canRetryEmptyPage: Bool {
        if page.isFallback, !PersonProfileStore.shared.hasAccount, seed.tagKey != nil { return false }
        return seed.tagKey != nil || PersonFilmography.canOpen(seed.role)
    }

    /// Takes the focus once the page has something to focus: the person's titles arrive after the push, by which time the
    /// card that opened the page has left the screen and nothing on it holds the focus. A viewer in the tab bar keeps it.
    private func claimFocusIfLost() {
        guard !isShowingState, initialFocusIndexPath() != nil else { return }
        let focused = UIFocusSystem.focusSystem(for: view)?.focusedItem as? UIView
        if let focused, focused.window != nil, focused.isDescendant(of: view) || focused.isDescendant(of: tabBarController?.tabBar ?? UIView()) {
            return
        }
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }

    private var heroInfo: TVHeroInfo {
        TVHeroInfo(
            eyebrow: page.eyebrow,
            title: page.name,
            metaParts: [page.lifeLine, page.profile?.birthplace].compactMap { $0 },
            synopsis: page.isEmpty ? CoverableText(noteText) : nil,
            titleStyle: .title1,
            accessibilityText: page.accessibilityLabel
        )
    }

    /// The biography the synopsis cell shows; More opens it whole with its source sentence. A page without one says why.
    private var synopsisText: String? {
        if let biography = page.biography, !biography.isEmpty { return biography }
        return page.isEmpty ? nil : noteText
    }

    private var noteText: String? {
        if page.isEmpty {
            return page.isFallback && !PersonProfileStore.shared.hasAccount && seed.tagKey != nil
                ? PersonCopy.signInForProfile
                : PersonCopy.noLibraryTitles
        }
        guard !page.isLoading else { return nil }
        if page.isFallback, seed.tagKey != nil {
            return PersonProfileStore.shared.hasAccount ? PersonCopy.profileUnavailable : PersonCopy.signInForProfile
        }
        if page.profile == nil, page.groups.isEmpty, seed.tagKey != nil { return PersonCopy.noProfile }
        return nil
    }

    private var footerText: String {
        var parts: [String] = []
        if let source = page.sourceLine, !source.isEmpty { parts.append(source) }
        if !parts.contains(PersonCopy.sourcePlex) { parts.append(PersonCopy.sourcePlex) }
        return parts.joined(separator: "\n")
    }

    private var informationFacts: [DetailFact] {
        page.facts.map { DetailFact(key: $0.label, value: $0.value) }
    }

    private func card(_ id: String) -> PersonCreditCard? {
        page.knownFor.first { $0.id == id } ?? page.filmography.lazy.flatMap(\.cards).first { $0.id == id }
    }

    private func knownForCard(_ card: PersonCreditCard) -> TVCardItem {
        var item = TVCardItem(
            id: "known.\(card.id)", artworkPath: card.backdropPath, title: card.title, subtitle: card.caption, progress: card.progress,
            badgeText: card.isOnServer ? PersonCopy.onServer.localizedUppercase : nil, placeholderSymbol: card.isShow ? "tv" : "film"
        )
        item.accessibilityHint = card.spokenText
        item.montage = card.local.flatMap(MontageSubject.init)
        return item
    }

    private func creditCard(_ card: PersonCreditCard) -> TVCardItem {
        var item = TVCardItem(
            id: "credit.\(card.id)", artworkPath: card.posterPath, title: card.title, subtitle: card.caption, progress: card.progress,
            badgeText: card.isOnServer ? PersonCopy.onServer.localizedUppercase : nil, placeholderSymbol: card.isShow ? "tv" : "film"
        )
        item.accessibilityHint = card.spokenText
        item.montage = card.local.flatMap(MontageSubject.init)
        return item
    }

    // MARK: - Layout

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, _ in
            guard let self, let section = self.dataSource?.sectionIdentifier(for: index) else { return TVShelf.poster() }
            switch section {
            case .header: return TVShelf.hero(height: Self.heroHeight)
            case .links: return Self.actionRow(top: 0, bottom: TVMetrics.shelfTopInset)
            case .synopsis: return Self.synopsisSection(header: self.showsBiographyHeader)
            case .biographyCredit: return Self.noteSection(bottom: TVMetrics.shelfTopInset)
            case .facts: return Self.headedBlock()
            case .knownFor: return TVShelf.landscape()
            case .portraits: return TVShelf.tile(TVPersonPortraitCell.size, header: true)
            case .departments: return TVShelf.chips(header: true)
            case .department: return TVShelf.poster()
            case .filmographyMore: return Self.actionRow(top: 0, bottom: TVMetrics.shelfBottomInset)
            case .library: return TVShelf.poster()
            case .castmates: return TVShelf.person()
            case .footer: return Self.noteSection(bottom: TVMetrics.shelfBottomInset)
            }
        }
    }

    private static func synopsisSection(header: Bool) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(160))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: TVMetrics.shelfTopInset, trailing: 0)
        if header { section.boundarySupplementaryItems = [headerItem()] }
        return section
    }

    private static func headedBlock() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(200))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: TVMetrics.shelfTopInset, trailing: 0)
        section.boundarySupplementaryItems = [headerItem()]
        return section
    }

    private static func noteSection(bottom: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(64))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: bottom, trailing: 0)
        return section
    }

    private static func actionRow(top: CGFloat, bottom: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .estimated(260), heightDimension: .absolute(TVMetrics.Control.primaryHeight))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
        section.interGroupSpacing = Theme.Space.m
        section.contentInsets = NSDirectionalEdgeInsets(top: top, leading: 0, bottom: bottom, trailing: 0)
        return section
    }

    private static func headerItem() -> NSCollectionLayoutBoundarySupplementaryItem {
        NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(TVMetrics.shelfHeaderHeight)),
            elementKind: TVShelf.headerKind,
            alignment: .top
        )
    }

    // MARK: - Data source

    private func configureDataSource() {
        let hero = TVHeroCell.registration { [weak self] info in info.configure(self?.heroInfo) }
        let synopsis = TVDetailSynopsisCell.registration(
            text: { [weak self] in CoverableText(self?.synopsisText) },
            onMore: { [weak self] in self?.presentSynopsis() }
        )
        let link = TVPersonLinkCell.registration { [weak self] kind in self?.openLink(kind) }
        let landscape = TVLandscapeCell.registration()
        let poster = TVPosterCell.registration()
        let person = TVDetailPersonCell.registration()
        let information = TVDetailInformationCell.registration { [weak self] in self?.informationFacts ?? [] }
        let portrait = TVPersonPortraitCell.registration()
        let chip = TVChipCell.registration { [weak self] chip in self?.selectDepartment(chip.id) }
        let note = TVPersonNoteCell.registration()
        let footer = TVPersonNoteCell.registration(symbol: "person.text.rectangle")
        let showAll = TVPersonActionCell.registration(
            title: { [weak self] in self?.showAllTitle ?? "" },
            symbol: { [weak self] in self?.showsWholeFilmography == true ? "chevron.up" : "chevron.down" },
            identifier: "person.filmography.showAll",
            onSelect: { [weak self] in self?.toggleWholeFilmography() }
        )
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            switch item {
            case .header:
                return collectionView.dequeueConfiguredReusableCell(using: hero, for: indexPath, item: 0)
            case .link(let raw):
                return collectionView.dequeueConfiguredReusableCell(using: link, for: indexPath, item: PlexPersonLink.Kind(rawValue: raw) ?? .website)
            case .synopsis:
                return collectionView.dequeueConfiguredReusableCell(using: synopsis, for: indexPath, item: 0)
            case .biographyCredit:
                return collectionView.dequeueConfiguredReusableCell(using: note, for: indexPath, item: self?.page.biographyCredit ?? "")
            case .facts:
                return collectionView.dequeueConfiguredReusableCell(using: information, for: indexPath, item: 0)
            case .knownFor(let id):
                let card = self?.card(id).map { self?.knownForCard($0) } ?? nil
                let cell = collectionView.dequeueConfiguredReusableCell(using: landscape, for: indexPath, item: card ?? TVCardItem(id: id, title: ""))
                cell.accessibilityIdentifier = "person.knownFor.\(id)"
                return cell
            case .portrait(let index):
                let cell = collectionView.dequeueConfiguredReusableCell(using: portrait, for: indexPath, item: self?.portraitCard(at: index) ?? TVPersonPortraitCard(path: "", label: ""))
                cell.accessibilityIdentifier = "person.portrait.\(index)"
                return cell
            case .department(let type):
                let cell = collectionView.dequeueConfiguredReusableCell(using: chip, for: indexPath, item: self?.departmentChip(type) ?? TVChipItem(id: type, title: ""))
                cell.accessibilityIdentifier = "person.department.\(type)"
                return cell
            case .credit(_, let id):
                let card = self?.card(id).map { self?.creditCard($0) } ?? nil
                let cell = collectionView.dequeueConfiguredReusableCell(using: poster, for: indexPath, item: card ?? TVCardItem(id: id, title: ""))
                cell.accessibilityIdentifier = "person.credit.\(id)"
                return cell
            case .showAll:
                return collectionView.dequeueConfiguredReusableCell(using: showAll, for: indexPath, item: 0)
            case .library(let id):
                let title = self?.page.libraryTitles.first { $0.id == id }
                let cell = collectionView.dequeueConfiguredReusableCell(using: poster, for: indexPath, item: title.map(TVScreens.titleCard) ?? TVCardItem(id: id, title: ""))
                cell.accessibilityIdentifier = "person.library.\(id)"
                return cell
            case .castmate(let index):
                let mate = self?.page.castmates[safe: index]
                let model = TVDetailPerson(id: "mate.\(index)", name: mate?.tag ?? "", role: mate?.role, photoPath: mate?.thumb,
                                           isOpenable: mate.map { PersonSeed(role: $0).canOpen } ?? false)
                let cell = collectionView.dequeueConfiguredReusableCell(using: person, for: indexPath, item: model)
                cell.accessibilityIdentifier = "person.castmate.\(index)"
                return cell
            case .footer:
                return collectionView.dequeueConfiguredReusableCell(using: footer, for: indexPath, item: self?.footerText ?? PersonCopy.sourcePlex)
            }
        }
        let header = TVSectionHeaderView.registration { [weak self] indexPath in self?.sectionHeader(at: indexPath) }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private func portraitCard(at index: Int) -> TVPersonPortraitCard {
        let paths = page.portraits
        guard paths.indices.contains(index) else { return TVPersonPortraitCard(path: "", label: page.name) }
        let label = paths.count > 1 ? "\(page.name), \(index + 1) / \(paths.count)" : page.name
        return TVPersonPortraitCard(path: paths[index], label: label)
    }

    private func departmentChip(_ type: String) -> TVChipItem {
        guard let section = page.filmography.first(where: { $0.type == type }) else {
            return TVChipItem(id: type, title: "", isSelected: false)
        }
        return TVChipItem(id: type, title: section.title, isSelected: section.type == currentSection?.type)
    }

    private func filmographySorted() {
        apply()
        for path in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: TVShelf.headerKind) {
            let header = collectionView.supplementaryView(forElementKind: TVShelf.headerKind, at: path) as? TVSectionHeaderView
            header?.configure(sectionHeader(at: path))
        }
    }

    private func sectionHeader(at indexPath: IndexPath) -> TVSectionHeader? {
        guard let section = dataSource.sectionIdentifier(for: indexPath.section) else { return nil }
        switch section {
        case .synopsis:
            return page.biography != nil ? TVSectionHeader(title: PersonCopy.biography) : nil
        case .facts: return TVSectionHeader(title: PersonCopy.about)
        case .knownFor: return TVSectionHeader(title: PersonCopy.knownFor)
        case .portraits: return TVSectionHeader(title: PersonCopy.portraits)
        case .departments: return TVSectionHeader(title: PersonCopy.filmography)
        case .department(let type):
            guard let department = page.filmography.first(where: { $0.type == type }) else { return nil }
            return TVSectionHeader(
                title: department.title,
                secondaryText: PersonCopy.credits(department.cards.count),
                choice: TVSortChoice(.filmography, items: department.cards) { [weak self] in self?.filmographySorted() }?.headerChoice
            )
        case .library: return TVSectionHeader(title: PersonCopy.inYourLibrary, secondaryText: PersonCopy.titles(page.libraryTitles.count))
        case .castmates: return TVSectionHeader(title: seed.fromTitle.map(PersonCopy.moreFrom) ?? PersonCopy.castAndCrew)
        default: return nil
        }
    }

    private func refreshHeaders() {
        for indexPath in collectionView.indexPathsForVisibleSupplementaryElements(ofKind: TVShelf.headerKind) {
            (collectionView.supplementaryView(forElementKind: TVShelf.headerKind, at: indexPath) as? TVSectionHeaderView)?.configure(sectionHeader(at: indexPath))
        }
        for indexPath in collectionView.indexPathsForVisibleItems where dataSource.itemIdentifier(for: indexPath) == .header {
            (collectionView.cellForItem(at: indexPath) as? TVHeroCell)?.infoView.configure(heroInfo)
        }
    }

    /// The first of the person's titles; the biography only takes focus through its More button, which a short one lacks.
    override func initialFocusIndexPath() -> IndexPath? {
        let items = dataSource.snapshot().itemIdentifiers
        let first = items.first { item in
            switch item {
            case .link, .knownFor, .credit, .library, .castmate: true
            default: false
            }
        } ?? items.first { item in
            switch item {
            case .link, .portrait, .showAll, .department, .facts: true
            default: false
            }
        }
        return first.flatMap { dataSource.indexPath(for: $0) }
    }

    // MARK: - Selection

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .knownFor, .credit, .library, .portrait, .link, .showAll: true
        case .castmate(let index): page.castmates[safe: index].map { PersonSeed(role: $0).canOpen } ?? false
        default: false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .knownFor(let id), .credit(_, let id):
            if let card = card(id) { open(card) }
        case .library(let id):
            if let title = page.libraryTitles.first(where: { $0.id == id }) { actions.openDetail(title, from: self) }
        case .castmate(let index):
            guard let mate = page.castmates[safe: index] else { return }
            let next = PersonSeed(role: mate, castmates: seed.castmates, fromTitle: seed.fromTitle)
            guard next.canOpen else { return }
            if let tagKey = mate.tagKey { PersonProfileStore.shared.prefetch(tagKey) }
            TVNavigation.push(TVScreens.person(env, person: mate, castmates: seed.castmates, fromTitle: seed.fromTitle), from: self)
        case .portrait(let index):
            openPortrait(at: index)
        case .link(let raw):
            if let kind = PlexPersonLink.Kind(rawValue: raw) { openLink(kind) }
        case .showAll:
            toggleWholeFilmography()
        default:
            break
        }
    }

    override func playFocused(at indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .library(let id):
            guard let title = page.libraryTitles.first(where: { $0.id == id }) else { return false }
            actions.playPause(title, from: self)
            return true
        case .knownFor(let id), .credit(_, let id):
            guard let local = card(id)?.local else { return false }
            actions.playPause(local, from: self)
            return true
        default:
            return false
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let item = dataSource.itemIdentifier(for: indexPath) else { return nil }
        switch item {
        case .library(let id):
            guard let title = page.libraryTitles.first(where: { $0.id == id }) else { return nil }
            return TVContextMenu.configuration(menu: actions.menu(for: title, from: self))
        case .knownFor(let id), .credit(_, let id):
            guard let card = card(id) else { return nil }
            if let local = card.local {
                return TVContextMenu.configuration(menu: actions.menu(for: local, from: self))
            }
            return TVContextMenu.configuration(menu: catalogueMenu(for: card))
        default:
            return nil
        }
    }

    /// A title the server has opens its page; one it lacks is looked for by name first, then opens the request screen.
    private func open(_ card: PersonCreditCard) {
        if let local = card.local {
            actions.openDetail(local, from: self)
            return
        }
        let env = env
        Task { [weak self] in
            do {
                let local = try await WatchlistService.localMatch(for: card.target, api: env.api)
                guard let self else { return }
                if let local {
                    self.actions.openDetail(local, from: self)
                } else {
                    TVSeerrRequestViewController.open(card.target, env: env, isOnServer: false, from: self)
                }
            } catch {
                self?.presentAlert(title: String(localized: "Couldn\u{2019}t Load"), message: error.localizedDescription)
            }
        }
    }

    /// A catalogue title only Plex knows: request it through Seerr when it can be identified, put it on the watchlist, or
    /// both. Copy Title is left out: tvOS has no pasteboard.
    private func catalogueMenu(for card: PersonCreditCard) -> UIMenu? {
        var elements: [UIMenuElement] = []
        if let target = requestTarget(for: card) {
            if SeerrAccount.shared.isConnected {
                elements.append(UIAction(title: SeerrCopy.request, image: UIImage(systemName: "plus.circle")) { [weak self] _ in
                    guard let self else { return }
                    TVSeerrRequestViewController.open(target, env: self.env, isOnServer: false, from: self)
                })
            }
            if let guid = target.guid, ["movie", "show"].contains(target.mediaType) {
                elements.append(watchlistElement(guid: guid))
            }
        }
        guard !elements.isEmpty else { return nil }
        return UIMenu(title: card.title, children: elements)
    }

    /// What Seerr can be asked for: the catalogue entry has a movie or show kind, a name and a Plex guid with its key.
    private func requestTarget(for card: PersonCreditCard) -> PlexMetadata? {
        let target = card.target
        guard ["movie", "show"].contains(target.mediaType), !target.title.isEmpty,
              let guid = target.guid, WatchlistService.discoverKey(fromGuid: guid) != nil
        else { return nil }
        return target
    }

    private func watchlistElement(guid: String) -> UIMenuElement {
        UIDeferredMenuElement.uncached { [weak self] completion in
            Task { @MainActor in
                guard let self else {
                    completion([])
                    return
                }
                let token = self.env.api.token
                let listed = await WatchlistBook.shared.contains(guid, token: token) ?? false
                let title = listed ? WatchlistService.remove : WatchlistService.add
                let image = UIImage(systemName: listed ? "bookmark.slash" : "bookmark")
                completion([UIAction(title: title, image: image) { [weak self] _ in
                    guard let self else { return }
                    Task { @MainActor in
                        do {
                            if listed {
                                try await WatchlistService.remove(guid: guid, token: token)
                            } else {
                                try await WatchlistService.add(guid: guid, token: token)
                            }
                            self.reload()
                        } catch {
                            self.presentAlert(title: String(localized: "Couldn\u{2019}t Update"), message: error.localizedDescription)
                        }
                    }
                }])
            }
        }
    }

    private func selectDepartment(_ type: String) {
        guard page.filmography.contains(where: { $0.type == type }) else { return }
        selectedDepartmentType = type
        showsWholeFilmography = false
        apply()
    }

    private func toggleWholeFilmography() {
        showsWholeFilmography.toggle()
        apply()
    }

    private func openPortrait(at index: Int) {
        let paths = page.portraits
        guard !paths.isEmpty else { return }
        present(TVPersonPortraitViewerViewController(paths: paths, name: page.name, startIndex: index), animated: TVMotion.animationsEnabled)
    }

    private func openLink(_ kind: PlexPersonLink.Kind) {
        guard let link = page.links.first(where: { $0.kind == kind }) else { return }
        TVNavigation.push(TVWebViewController(url: link.url, title: PersonCopy.linkTitle(kind)), from: self)
    }

    private func presentSynopsis() {
        guard let body = synopsisText else { return }
        var text = body
        if let credit = page.biographyCredit, !credit.isEmpty, body != credit {
            text += "\n\n" + credit
        }
        present(TVSynopsisViewController(title: page.name, text: text), animated: TVMotion.animationsEnabled)
    }

    // MARK: - Focus and backdrop

    override func collectionView(_ collectionView: UICollectionView, didUpdateFocusIn context: UICollectionViewFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.collectionView(collectionView, didUpdateFocusIn: context, with: coordinator)
        guard let next = context.nextFocusedIndexPath, let item = dataSource.itemIdentifier(for: next) else { return }
        let art: String? = switch item {
        case .credit(_, let id): card(id)?.backdropPath
        case .library(let id): page.libraryTitles.first { $0.id == id }.flatMap { $0.art ?? $0.thumb }
        default: nil
        }
        backdrop.show(path: art)
        portrait.setReceded(art != nil)
        if case .castmate(let index) = item, let mate = page.castmates[safe: index], let tagKey = mate.tagKey {
            PersonProfileStore.shared.prefetch(tagKey)
        }
        if item == .synopsis {
            coordinator.addCoordinatedAnimations({
                collectionView.contentOffset = CGPoint(x: collectionView.contentOffset.x, y: -collectionView.adjustedContentInset.top)
            })
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === collectionView else { return }
        backdrop.dimming = scrollView.contentOffset.y / Self.heroHeight
    }
}
