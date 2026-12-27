import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

extension PersonViewController {
    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch item(at: indexPath) {
        case .knownFor, .credit, .portrait, .showAll, .library: true
        case .biographyCredit: page.biographyArticle != nil
        case .castmate(let index): page.castmates.indices.contains(index) && PersonSeed(role: page.castmates[index]).canOpen
        default: false
        }
    }

    override func collectionView(_ collectionView: UICollectionView, canFocusItemAt indexPath: IndexPath) -> Bool {
        self.collectionView(collectionView, shouldSelectItemAt: indexPath)
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch item(at: indexPath) {
        case .knownFor(let id), .credit(let id):
            if let card = card(id) { open(card) }
        case .portrait(let index):
            openPortrait(at: index)
        case .showAll:
            toggleWholeFilmography()
        case .library(let id):
            if let item = libraryTitle(id) { HomeMediaActions.openDetail(item, api: api, from: navigationController) }
        case .castmate(let index):
            openCastmate(at: index)
        case .biographyCredit:
            if let article = page.biographyArticle { UIApplication.shared.open(article) }
        default:
            break
        }
    }

    override func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first else { return nil }
        switch item(at: indexPath) {
        case .library(let id):
            guard let item = libraryTitle(id) else { return nil }
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.titleMenu(for: item) })
        case .knownFor(let id), .credit(let id):
            guard let card = card(id) else { return nil }
            if let local = card.local {
                return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.titleMenu(for: local) })
            }
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.catalogueMenu(for: card) })
        case .castmate(let index):
            guard page.castmates.indices.contains(index), let name = page.castmates[index].tag else { return nil }
            return UIContextMenuConfiguration(actionProvider: { _ in
                UIMenu(title: name, children: [UIAction(title: String(localized: "Copy Name"), image: UIImage(systemName: "doc.on.doc")) { _ in
                    UIPasteboard.general.string = name
                }])
            })
        default:
            return nil
        }
    }

    private func item(at indexPath: IndexPath) -> Item? {
        dataSource.itemIdentifier(for: indexPath)
    }

    /// A title the server has opens its page; one it lacks is looked for by name first, since an older agent's copy carries
    /// no Plex id, and otherwise opens the request sheet as a watchlist title does.
    func open(_ card: PersonCreditCard) {
        Haptics.selection()
        if let local = card.local {
            HomeMediaActions.openDetail(local, api: api, from: navigationController)
            return
        }
        let api = api
        Task { @MainActor [weak self] in
            do {
                guard let local = try await WatchlistService.localMatch(for: card.target, api: api) else {
                    guard let self else { return }
                    SeerrRequestViewController.present(for: card.target, api: api, isOnServer: false, from: self)
                    return
                }
                HomeMediaActions.openDetail(local, api: api, from: self?.navigationController)
            } catch {
                self?.presentSimpleAlert(title: String(localized: "Couldn\u{2019}t Load"), message: error.localizedDescription)
            }
        }
    }

    func openPortrait(at index: Int) {
        let paths = page.portraits
        guard !paths.isEmpty else { return }
        Haptics.selection()
        present(PersonPortraitViewer(paths: paths, name: page.name, startIndex: index), animated: true)
    }

    func openLink(_ link: PlexPersonLink) {
        UIApplication.shared.open(link.url)
    }

    private func openCastmate(at index: Int) {
        guard page.castmates.indices.contains(index) else { return }
        let next = PersonSeed(role: page.castmates[index], castmates: seed.castmates, fromTitle: seed.fromTitle)
        guard next.canOpen else { return }
        Haptics.selection()
        PersonScreens.push(PersonViewController(api: api, seed: next), from: self) { [weak self] in
            PersonScreens.bubble(in: self?.collectionView, at: self?.dataSource.indexPath(for: .castmate(index)))
        }
    }

    private func toggleWholeFilmography() {
        Haptics.selection()
        guard let section = currentSection else { return }
        let wasWhole = shownCredits.count == section.cards.count
        setShowsWholeFilmography(!wasWhole)
    }

    private func titleMenu(for item: PlexMetadata) -> UIMenu {
        HomeMediaActions.contextMenu(
            for: item,
            api: api,
            navigation: { [weak self] in self?.navigationController },
            play: { [weak self] item, fromStart in
                guard let self else { return }
                self.retainedPlayer = Theme.quickPlay(api: self.api, item: item, from: self, resumePosition: fromStart ? 0 : nil)
            },
            didChange: { [weak self] in self?.reloadQuietly() }
        )
    }

    /// A title only Plex's catalogue knows: request it, or put it on the watchlist.
    private func catalogueMenu(for card: PersonCreditCard) -> UIMenu {
        var actions: [UIMenuElement] = []
        if SeerrAccount.shared.isConnected {
            actions.append(UIAction(title: SeerrCopy.request, image: UIImage(systemName: "plus.circle")) { [weak self] _ in
                guard let self else { return }
                SeerrRequestViewController.present(for: card.target, api: self.api, isOnServer: false, from: self)
            })
        }
        if let watchlist = WatchlistMenu.element(for: card.target, api: api, host: self, onChange: nil) {
            actions.append(watchlist)
        }
        actions.append(UIAction(title: String(localized: "Copy Title"), image: UIImage(systemName: "doc.on.doc")) { _ in
            UIPasteboard.general.string = card.title
        })
        return UIMenu(title: card.title, children: actions)
    }
}

/// The page's own sections: the Known For wall, the filmography's list, the facts and the portraits.
@MainActor
enum PersonLayout {
    /// Wide stills, the first bleeding off the edge on a phone so the row reads as one that scrolls.
    static func knownForRail(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let room = Theme.Room(environment)
        let width: CGFloat = switch room {
        case .compact: environment.container.effectiveContentSize.width * 0.82
        case .regular: 420
        case .wide: 480
        }
        let size = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .estimated(width * 9 / 16 + Theme.Size.captionBlockHeight))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
        section.interGroupSpacing = Theme.Space.s
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: room.gutter, bottom: Theme.Space.l, trailing: room.gutter)
        section.boundarySupplementaryItems = [DetailLayout.header()]
        return section
    }

    static func knownForConfiguration(_ card: PersonCreditCard) -> LandscapeContentConfiguration {
        var config = LandscapeContentConfiguration()
        config.imagePath = card.backdropPath
        config.title = card.title
        config.subtitle = card.caption
        config.progress = card.progress
        config.badgeText = card.isOnServer ? PersonCopy.onServer : nil
        config.showsPlayChip = false
        config.placeholderIcon = card.isShow ? "tv" : "film"
        config.montage = card.local.flatMap(MontageSubject.init)
        return config
    }

    /// The filmography's rows at the width text reads at, two columns across a large screen.
    static func filmography(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let room = Theme.Room(environment)
        let columns = room == .wide ? 2 : 1
        let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: .estimated(80))
        let item = NSCollectionLayoutItem(layoutSize: itemSize)
        let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(80))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
        group.interItemSpacing = .fixed(Theme.Space.l)
        let section = NSCollectionLayoutSection(group: group)
        var insets = Theme.sideInsets(environment, maxWidth: columns == 1 ? Theme.readableWidth : nil)
        insets.bottom = Theme.Space.s
        section.contentInsets = insets
        return section
    }

    /// The biography, whose text row brings its own side margin: the section sits where a self-insetting row does and
    /// moves only the heading in to the page's margin.
    static func biography(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let section = DetailLayout.fullWidth(top: Theme.Space.xs, environment: environment)
        let header = DetailLayout.header()
        header.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Theme.Space.m, bottom: 0, trailing: Theme.Space.m)
        section.boundarySupplementaryItems = [header]
        return section
    }

    static func facts(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let section = DetailLayout.factsGrid(environment)
        section.contentInsets.bottom = Theme.Space.l
        return section
    }

    /// The person's photographs as two large 3:4 cards side by side, at most as wide as text reads.
    static func portraits(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let insets = Theme.sideInsets(environment, maxWidth: Theme.readableWidth)
        let available = environment.container.effectiveContentSize.width - insets.leading - insets.trailing
        let width = (available - Theme.Space.s) / 2
        let size = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .absolute(width * 4 / 3))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuous
        section.interGroupSpacing = Theme.Space.s
        var sectionInsets = insets
        sectionInsets.bottom = Theme.Space.l
        section.contentInsets = sectionInsets
        section.boundarySupplementaryItems = [DetailLayout.header()]
        return section
    }
}
