import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

extension TVDiscoverViewController {
    func configureDataSource() {
        let chipCell = TVChipCell.registration { [weak self] chip in
            self?.chipSelected(chip)
        }
        let heroCell = TVHeroCell.registration { [weak self] info in
            info.configure(self?.currentHeroInfo())
        }
        let actionCell = UICollectionView.CellRegistration<TVDiscoverHeroActionCell, HeroAction> { [weak self] cell, _, action in
            guard let self else {
                cell.clear()
                return
            }
            self.configure(actionCell: cell, action: action)
        }
        let posterCell = TVPosterCell.registration()
        let noticeCell = TVHostCell.registration { [weak self] (_: Item) -> UIView in
            TVDiscoverMessageView(text: self?.offlineNotice ?? "", symbol: "wifi.exclamationmark")
        }

        dataSource = DataSource(collectionView: collectionView) { [weak self] collectionView, indexPath, item in
            guard let self else { return nil }
            switch item {
            case .control, .genre:
                guard let chip = self.chip(for: item) else { return nil }
                let cell = collectionView.dequeueConfiguredReusableCell(using: chipCell, for: indexPath, item: chip)
                cell.accessibilityIdentifier = chip.id
                return cell
            case .notice:
                return collectionView.dequeueConfiguredReusableCell(using: noticeCell, for: indexPath, item: item)
            case .hero:
                return collectionView.dequeueConfiguredReusableCell(using: heroCell, for: indexPath, item: 0)
            case .action(let action):
                return collectionView.dequeueConfiguredReusableCell(using: actionCell, for: indexPath, item: action)
            case .card(let key):
                guard let entry = self.cards[key] else { return nil }
                let cell = collectionView.dequeueConfiguredReusableCell(using: posterCell, for: indexPath, item: self.card(for: key, entry: entry))
                cell.accessibilityIdentifier = "discover.card.\(entry.entry.id)"
                return cell
            }
        }
        adopt(dataSource)

        let header = TVSectionHeaderView.registration { [weak self] indexPath in
            self?.sectionHeader(at: indexPath)
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    func sectionHeader(at indexPath: IndexPath) -> TVSectionHeader? {
        guard let identifier = dataSource.sectionIdentifier(for: indexPath.section),
              case .shelf(let shelfID) = identifier,
              let shelf = shelves[shelfID] else { return nil }
        if case .chart(let chart) = shelf.kind {
            return TVSectionHeader(
                title: shelf.title,
                secondaryText: shelf.subtitle,
                seeAllAction: { [weak self] in
                    guard let self else { return }
                    TVNavigation.push(TVScreens.discoverBrowse(self.env, chart: chart, kind: self.kind), from: self)
                },
                usesTraktAccent: true
            )
        }
        return TVSectionHeader(title: shelf.title, secondaryText: shelf.subtitle, usesTraktAccent: true)
    }

    func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, _ in
            guard let self, let section = self.dataSource?.sectionIdentifier(for: index) else {
                return Self.placeholderSection()
            }
            switch section {
            case .controls: return Self.controlsSection()
            case .genres: return Self.genresSection()
            case .notice: return Self.noticeSection()
            case .hero: return Self.heroSection()
            case .actions: return Self.actionsSection()
            case .shelf: return TVShelf.poster()
            }
        }
    }

    static func placeholderSection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .absolute(1))
        let item = NSCollectionLayoutItem(layoutSize: size)
        return NSCollectionLayoutSection(group: .horizontal(layoutSize: size, subitems: [item]))
    }

    static func controlsSection() -> NSCollectionLayoutSection {
        let section = TVShelf.chips()
        section.contentInsets = NSDirectionalEdgeInsets(top: TVMetrics.tabBarClearance, leading: 0, bottom: Theme.Space.s, trailing: 0)
        return section
    }

    static func genresSection() -> NSCollectionLayoutSection {
        let section = TVShelf.chips()
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: Theme.Space.s, trailing: 0)
        return section
    }

    static func noticeSection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(64))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: Theme.Space.s, trailing: 0)
        return section
    }

    static func heroSection() -> NSCollectionLayoutSection {
        let section = TVShelf.hero(height: heroHeight)
        section.contentInsets = .zero
        return section
    }

    static func actionsSection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(
            widthDimension: .estimated(360),
            heightDimension: .absolute(TVMetrics.Control.primaryHeight)
        )
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
        section.interGroupSpacing = Theme.Space.m
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: Theme.Space.m, trailing: 0)
        return section
    }

    func chip(for item: Item) -> TVChipItem? {
        switch item {
        case .control(let id): return controlChip(id)
        case .genre(let slug): return genreChip(slug)
        default: return nil
        }
    }

    func controlChip(_ id: String) -> TVChipItem? {
        switch id {
        case ControlID.movies:
            return TVChipItem(id: id, title: DiscoveryCopy.movies, symbol: "film", isSelected: kind == .movie, isTrakt: true)
        case ControlID.shows:
            return TVChipItem(id: id, title: DiscoveryCopy.shows, symbol: "tv", isSelected: kind == .show, isTrakt: true)
        case ControlID.search:
            return TVChipItem(id: id, title: DiscoveryCopy.searchTitle, symbol: "magnifyingglass", isTrakt: true)
        case ControlID.filters:
            return TVChipItem(
                id: id,
                title: DiscoveryCopy.filters,
                symbol: filtersLoading ? "hourglass" : "line.3.horizontal.decrease",
                isSelected: filters.isActive,
                isDimmed: filtersLoading,
                isTrakt: true,
                accessibilityLabel: DiscoveryCopy.filters
            )
        case ControlID.refresh:
            return TVChipItem(
                id: id,
                title: String(localized: "Refresh", comment: "Button that reloads the Discover feed"),
                symbol: "arrow.clockwise",
                isTrakt: true
            )
        case ControlID.requests:
            return TVChipItem(
                id: id,
                title: DiscoveryCopy.requestsOnTheirWay(requestCount),
                symbol: "arrow.down.circle",
                isTrakt: true
            )
        default:
            return nil
        }
    }

    func genreChip(_ slug: String) -> TVChipItem {
        let title: String
        if slug == Self.allGenreSlug {
            title = DiscoveryCopy.allGenres
        } else if let option = options[kind]?.genres.first(where: { $0.slug == slug }) {
            title = option.name
        } else {
            title = slug.replacingOccurrences(of: "-", with: " ").capitalized
        }
        let selected = slug == Self.allGenreSlug ? filters.genres.isEmpty : filters.genres.contains(slug)
        return TVChipItem(id: ControlID.genrePrefix + slug, title: title, isSelected: selected, isTrakt: true)
    }

    func chipSelected(_ chip: TVChipItem) {
        if chip.id.hasPrefix(ControlID.genrePrefix) {
            let slug = String(chip.id.dropFirst(ControlID.genrePrefix.count))
            selectGenre(slug == Self.allGenreSlug ? nil : slug)
            return
        }
        switch chip.id {
        case ControlID.movies:
            selectKind(.movie)
        case ControlID.shows:
            selectKind(.show)
        case ControlID.search:
            openSearch()
        case ControlID.filters:
            openFilters()
        case ControlID.refresh:
            refresh()
        case ControlID.requests:
            openRequests()
        default:
            break
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .card(let key):
            if let entry = cards[key] {
                TVDiscoveryActions.open(entry.entry.item, env: env, from: self)
            }
        case .hero:
            if let hero = feed?.hero?.item {
                TVDiscoveryActions.open(hero, env: env, from: self)
            }
        default:
            break
        }
    }

    /// The rows narrower than the screen, which the focus guides lead into from anywhere across it.
    func guidedSections() -> [Int] {
        guard let dataSource else { return [] }
        return [Section.controls, .genres, .actions].compactMap { dataSource.index(for: $0) }
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .card(let key):
            if let entry = cards[key] {
                availability.resolve([entry.entry.item])
            }
        case .hero:
            if let hero = feed?.hero?.item {
                availability.resolve([hero])
            }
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
        switch item {
        case .card(let key):
            guard let entry = cards[key] else { return nil }
            let discoveryItem = entry.entry.item
            let extra: [UIMenuElement] = entry.isRecommendation ? [notInterestedAction(for: discoveryItem)] : []
            let menu = TVDiscoveryActions.menu(for: discoveryItem, env: env, host: self, extra: extra, onChange: { [weak self] in
                self?.requestDidChange(discoveryItem)
            })
            return TVContextMenu.configuration(menu: menu)
        case .hero, .action:
            guard let hero = feed?.hero?.item else { return nil }
            let extra: [UIMenuElement] = isHeroInRecommendations(hero) ? [notInterestedAction(for: hero)] : []
            let menu = TVDiscoveryActions.menu(for: hero, env: env, host: self, extra: extra, onChange: { [weak self] in
                self?.requestDidChange(hero)
            })
            return TVContextMenu.configuration(menu: menu)
        default:
            return nil
        }
    }
}
