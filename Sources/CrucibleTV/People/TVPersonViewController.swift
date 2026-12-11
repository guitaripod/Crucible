import CrucibleCore
import CrucibleDesign
import UIKit

/// A person's page on Apple TV: their portrait down the right of the screen behind their name, life and biography, then
/// the titles they are known for, their filmography by department, what the server has of theirs and the rest of the cast
/// they came from. Known For sits under the portrait; further down, the focused title's own still takes the screen behind
/// the shelves, and the portrait returns when focus comes back up. It opens with what the cast card knew and fills as Plex and the server answer.
@MainActor
final class TVPersonViewController: TVScreenViewController {
    enum Section: Hashable, Sendable {
        case header, synopsis, knownFor, department(String), library, castmates, information
    }

    enum Item: Hashable, Sendable {
        case header, synopsis, knownFor(String), credit(String, String), library(String), castmate(Int), information
    }

    private static let heroHeight: CGFloat = 520

    private let env: TVAppEnvironment
    private let seed: PersonSeed
    private var page: PersonPage
    private let backdrop = TVBackdropView()
    private let portrait = TVPersonPortraitView()
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private lazy var loadSlot = makeTaskSlot()
    private lazy var actions = TVHomeActions(env: env, onChange: { [weak self] in self?.reload() })

    init(env: TVAppEnvironment, seed: PersonSeed) {
        self.env = env
        self.seed = seed
        self.page = PersonPage(seed: seed, isLoadingProfile: seed.tagKey != nil, isLoadingCredits: seed.tagKey != nil)
        super.init(layout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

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

    private func reload() {
        let seed = seed
        let api = env.api
        loadSlot.run { [weak self] in
            for await page in PersonPageLoader.pages(seed, api: api) {
                guard let self, !Task.isCancelled else { return }
                self.page = page
                self.apply()
            }
        }
    }

    // MARK: - Content

    private func apply() {
        portrait.show(path: page.portraitPath)
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.header])
        snapshot.appendItems([.header], toSection: .header)
        if synopsisText != nil {
            snapshot.appendSections([.synopsis])
            snapshot.appendItems([.synopsis], toSection: .synopsis)
        }
        let known = page.knownFor
        if !known.isEmpty {
            snapshot.appendSections([.knownFor])
            snapshot.appendItems(known.map { .knownFor($0.id) }, toSection: .knownFor)
        }
        for department in page.filmography {
            snapshot.appendSections([.department(department.type)])
            snapshot.appendItems(department.cards.map { .credit(department.type, $0.id) }, toSection: .department(department.type))
        }
        if !page.libraryTitles.isEmpty {
            snapshot.appendSections([.library])
            snapshot.appendItems(page.libraryTitles.map { .library($0.id) }, toSection: .library)
        }
        if !page.castmates.isEmpty, !page.isLoadingProfile, !page.isLoadingCredits {
            snapshot.appendSections([.castmates])
            snapshot.appendItems(page.castmates.indices.map(Item.castmate), toSection: .castmates)
        }
        if !informationFacts.isEmpty {
            snapshot.appendSections([.information])
            snapshot.appendItems([.information], toSection: .information)
        }
        dataSource.applyReconfiguringExisting(snapshot)
        refreshHeaders()
        claimFocusIfLost()
    }

    /// Takes the focus once the page has something to focus: the person's titles arrive after the push, by which time the
    /// card that opened the page has left the screen and nothing on it holds the focus. A viewer in the tab bar keeps it.
    private func claimFocusIfLost() {
        guard initialFocusIndexPath() != nil else { return }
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
            synopsis: page.isEmpty ? noteText : nil,
            titleStyle: .title1,
            accessibilityText: page.accessibilityLabel
        )
    }

    /// The biography the synopsis cell shows; More opens it whole with its source sentence. A page without one says why.
    private var synopsisText: String? {
        page.biography ?? (page.isEmpty ? nil : noteText)
    }

    private var noteText: String? {
        guard !page.isLoading, seed.tagKey != nil else { return page.isEmpty ? PersonCopy.noLibraryTitles : nil }
        if page.isFallback { return PersonProfileStore.shared.hasAccount ? PersonCopy.profileUnavailable : PersonCopy.signInForProfile }
        if page.profile == nil, page.groups.isEmpty { return page.isEmpty ? PersonCopy.noLibraryTitles : PersonCopy.noProfile }
        return nil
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
        return item
    }

    private func creditCard(_ card: PersonCreditCard) -> TVCardItem {
        var item = TVCardItem(
            id: "credit.\(card.id)", artworkPath: card.posterPath, title: card.title, subtitle: card.caption, progress: card.progress,
            badgeText: card.isOnServer ? PersonCopy.onServer.localizedUppercase : nil, placeholderSymbol: card.isShow ? "tv" : "film"
        )
        item.accessibilityHint = card.spokenText
        return item
    }

    // MARK: - Layout

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, _ in
            guard let section = self?.dataSource?.sectionIdentifier(for: index) else { return TVShelf.poster() }
            switch section {
            case .header: return TVShelf.hero(height: Self.heroHeight)
            case .synopsis: return Self.block()
            case .knownFor: return TVShelf.landscape()
            case .department, .library: return TVShelf.poster()
            case .castmates: return TVShelf.person()
            case .information: return Self.headedBlock()
            }
        }
    }

    private static func block() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(0.55), heightDimension: .estimated(160))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: TVMetrics.shelfTopInset, trailing: 0)
        return section
    }

    private static func headedBlock() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(200))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: TVMetrics.shelfTopInset, trailing: 0)
        section.boundarySupplementaryItems = [NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(TVMetrics.shelfHeaderHeight)),
            elementKind: TVShelf.headerKind, alignment: .top
        )]
        return section
    }

    // MARK: - Data source

    private func configureDataSource() {
        let hero = TVHeroCell.registration { [weak self] info in info.configure(self?.heroInfo) }
        let synopsis = TVDetailSynopsisCell.registration(
            text: { [weak self] in self?.synopsisText },
            onMore: { [weak self] in self?.presentBiography() }
        )
        let landscape = TVLandscapeCell.registration()
        let poster = TVPosterCell.registration()
        let person = TVDetailPersonCell.registration()
        let information = TVDetailInformationCell.registration { [weak self] in self?.informationFacts ?? [] }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            switch item {
            case .header:
                return collectionView.dequeueConfiguredReusableCell(using: hero, for: indexPath, item: 0)
            case .synopsis:
                return collectionView.dequeueConfiguredReusableCell(using: synopsis, for: indexPath, item: 0)
            case .knownFor(let id):
                let card = self?.card(id).map { self?.knownForCard($0) } ?? nil
                return collectionView.dequeueConfiguredReusableCell(using: landscape, for: indexPath, item: card ?? TVCardItem(id: id, title: ""))
            case .credit(_, let id):
                let card = self?.card(id).map { self?.creditCard($0) } ?? nil
                return collectionView.dequeueConfiguredReusableCell(using: poster, for: indexPath, item: card ?? TVCardItem(id: id, title: ""))
            case .library(let id):
                let title = self?.page.libraryTitles.first { $0.id == id }
                return collectionView.dequeueConfiguredReusableCell(using: poster, for: indexPath, item: title.map(TVScreens.titleCard) ?? TVCardItem(id: id, title: ""))
            case .castmate(let index):
                let mate = self?.page.castmates[safe: index]
                let model = TVDetailPerson(id: "mate.\(index)", name: mate?.tag ?? "", role: mate?.role, photoPath: mate?.thumb,
                                           isOpenable: mate.map { PersonSeed(role: $0).canOpen } ?? false)
                return collectionView.dequeueConfiguredReusableCell(using: person, for: indexPath, item: model)
            case .information:
                return collectionView.dequeueConfiguredReusableCell(using: information, for: indexPath, item: 0)
            }
        }
        let header = TVSectionHeaderView.registration { [weak self] indexPath in self?.sectionHeader(at: indexPath) }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private func sectionHeader(at indexPath: IndexPath) -> TVSectionHeader? {
        guard let section = dataSource.sectionIdentifier(for: indexPath.section) else { return nil }
        switch section {
        case .knownFor: return TVSectionHeader(title: PersonCopy.knownFor)
        case .department(let type):
            guard let department = page.filmography.first(where: { $0.type == type }) else { return nil }
            return TVSectionHeader(title: department.title, secondaryText: PersonCopy.credits(department.cards.count))
        case .library: return TVSectionHeader(title: PersonCopy.inYourLibrary, secondaryText: PersonCopy.titles(page.libraryTitles.count))
        case .castmates: return TVSectionHeader(title: seed.fromTitle.map(PersonCopy.moreFrom) ?? PersonCopy.castAndCrew)
        case .information: return TVSectionHeader(title: PersonCopy.about, secondaryText: page.sourceLine)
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
        let first = dataSource.snapshot().itemIdentifiers.first { item in
            switch item {
            case .knownFor, .credit, .library, .castmate: true
            default: false
            }
        }
        return first.flatMap { dataSource.indexPath(for: $0) }
    }

    // MARK: - Selection

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .knownFor, .credit, .library: true
        case .castmate(let index): page.castmates[safe: index].map { PersonSeed(role: $0).canOpen } ?? false
        default: false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .knownFor(let id), .credit(_, let id):
            if let card = card(id) { open(card) }
        case .library(let id):
            if let title = page.libraryTitles.first(where: { $0.id == id }) { actions.openDetail(title, from: self) }
        case .castmate(let index):
            guard let mate = page.castmates[safe: index] else { return }
            let next = PersonSeed(role: mate, castmates: seed.castmates, fromTitle: seed.fromTitle)
            TVNavigation.push(TVPersonViewController(env: env, seed: next), from: self)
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
        guard let indexPath = indexPaths.first else { return nil }
        let title: PlexMetadata? = switch dataSource.itemIdentifier(for: indexPath) {
        case .library(let id): page.libraryTitles.first { $0.id == id }
        case .knownFor(let id), .credit(_, let id): card(id)?.local
        default: nil
        }
        guard let title else { return nil }
        return TVContextMenu.configuration(menu: actions.menu(for: title, from: self))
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

    private func presentBiography() {
        guard let body = page.biography else { return }
        let text = [body, page.biographyCredit].compactMap { $0 }.joined(separator: "\n\n")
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
