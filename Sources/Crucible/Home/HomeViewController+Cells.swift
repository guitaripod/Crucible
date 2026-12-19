import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarCore
import os
@preconcurrency import UIKit

extension HomeViewController {
    // MARK: - Cells

    func configureDataSource() {
        let heroReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let self, let item = feed.item(id: id) else { return }
            cell.contentConfiguration = heroConfiguration(for: item)
            cell.accessibilityIdentifier = "home.card.hero.\(id)"
        }

        let landscapeReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let item = self?.feed.item(id: id) else { return }
            cell.contentConfiguration = HomeMediaActions.landscapeConfiguration(for: item)
            cell.accessibilityIdentifier = "home.card.continueWatching.\(id)"
        }

        let posterReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, entry in
            guard case .media(let id, let bucket) = entry, let item = self?.feed.item(id: id) else { return }
            cell.contentConfiguration = HomeMediaActions.posterConfiguration(for: item, bucket: bucket)
            cell.accessibilityIdentifier = "home.card.\(bucket.rawValue).\(id)"
        }

        let rateReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let ask = self?.asks.first(where: { $0.id == id }) else { return }
            cell.contentConfiguration = RateAskActions.posterConfiguration(for: ask)
            cell.accessibilityIdentifier = "home.rate.\(id)"
        }

        let missingNextReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let self, let entry = self.missingNext.first(where: { $0.id == id }) else { return }
            var config = HomeMediaActions.posterConfiguration(for: entry)
            if SeerrAccount.shared.isConnected {
                config.showPlayButton = true
                config.quickActionSymbol = "plus"
                config.quickActionLabel = SeerrCopy.request
                config.onQuickPlay = { [weak self] in self?.requestMissingNext(entry) }
            }
            cell.contentConfiguration = config
            cell.accessibilityIdentifier = "home.missingNext.\(entry.showRatingKey)"
        }

        let releaseReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let self, let release = self.releases.first(where: { $0.id == id }) else { return }
            var config = WatchlistReleaseActions.posterConfiguration(for: release)
            config.onQuickPlay = { [weak self] in
                guard let self else { return }
                WatchlistReleaseActions.open(release, api: self.api, from: self)
            }
            cell.contentConfiguration = config
            cell.accessibilityIdentifier = "home.release.\(release.discoverKey)"
        }

        let topTenReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let entry = self?.topTen.entries.first(where: { $0.id == id }), let item = entry.item else { return }
            cell.contentConfiguration = TopTenCardConfiguration(entry: entry, item: item)
            cell.accessibilityIdentifier = "home.top10.\(entry.rank)"
        }

        let weekReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            cell.contentConfiguration = HomeWeekConfiguration(model: self?.weekSummary?.cardModel)
            cell.accessibilityIdentifier = "home.week"
        }

        let skeletonReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { cell, _, _ in
            cell.contentConfiguration = HomeSkeletonConfiguration()
        }

        let tonightReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = TonightChoiceConfiguration(
                budget: feed.arrangement.budget,
                onSelect: { TonightBudgetStore.set($0) },
                onClips: DemoMode.shared.isActive ? nil : { [weak self] in self?.openClips() }
            )
        }

        let nothingFitsReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = Self.nothingFitsConfiguration(for: feed.arrangement)
            cell.accessibilityIdentifier = "home.nothingFits"
        }

        let inviteReg = UICollectionView.CellRegistration<UICollectionViewCell, ServerInvite> { [weak self] cell, _, invite in
            guard let self else { return }
            cell.contentConfiguration = ServerInviteCardConfiguration.standard(invite, from: self) { [weak self] in
                self?.rebuildSnapshot(animated: true) { _ in false }
            }
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .serverInvite(let invite):
                return collectionView.dequeueConfiguredReusableCell(using: inviteReg, for: indexPath, item: invite)
            case .media(let id, .hero):
                return collectionView.dequeueConfiguredReusableCell(using: heroReg, for: indexPath, item: id)
            case .media(let id, .continueWatching):
                return collectionView.dequeueConfiguredReusableCell(using: landscapeReg, for: indexPath, item: id)
            case .media:
                return collectionView.dequeueConfiguredReusableCell(using: posterReg, for: indexPath, item: item)
            case .rate(let id):
                return collectionView.dequeueConfiguredReusableCell(using: rateReg, for: indexPath, item: id)
            case .release(let id):
                return collectionView.dequeueConfiguredReusableCell(using: releaseReg, for: indexPath, item: id)
            case .top(let id):
                return collectionView.dequeueConfiguredReusableCell(using: topTenReg, for: indexPath, item: id)
            case .missingNext(let id):
                return collectionView.dequeueConfiguredReusableCell(using: missingNextReg, for: indexPath, item: id)
            case .week:
                return collectionView.dequeueConfiguredReusableCell(using: weekReg, for: indexPath, item: item)
            case .skeleton:
                return collectionView.dequeueConfiguredReusableCell(using: skeletonReg, for: indexPath, item: item)
            case .tonight:
                return collectionView.dequeueConfiguredReusableCell(using: tonightReg, for: indexPath, item: item)
            case .nothingFits:
                return collectionView.dequeueConfiguredReusableCell(using: nothingFitsReg, for: indexPath, item: item)
            }
        }

        let headerReg = UICollectionView.SupplementaryRegistration<UICollectionViewCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, indexPath in
            guard let self, let section = dataSource.snapshot().sectionIdentifiers[safe: indexPath.section] else { return }
            var config = SectionHeaderConfiguration()
            switch section {
            case .continueWatching:
                config.title = feed.arrangement.title(for: .continueWatching)
            case .upNext:
                config.title = feed.arrangement.title(for: .upNext)
                if !feed.arrangement.upNext.isEmpty {
                    config.actionTitle = String(localized: "See All")
                    config.onAction = { [weak self] in self?.showAll(.upNext) }
                }
            case .recentlyAdded:
                config.title = feed.arrangement.title(for: .recentlyAdded)
                config.actionTitle = String(localized: "See All")
                config.onAction = { [weak self] in self?.showAll(.recentlyAdded) }
            case .watchlistReleases:
                config.title = WatchlistReleaseCopy.rowTitle
            case .topTen:
                config.title = TopTenCopy.rowTitle(server: ServerBootstrap.connection()?.serverName)
            case .rateWatched:
                config.title = RatingAskCopy.rowTitle
                config.actionTitle = String(localized: "See All")
                config.onAction = { [weak self] in self?.showAllAsks() }
            case .skeleton, .tonight, .hero, .nothingFits, .week, .serverInvite:
                break
            }
            cell.contentConfiguration = config
        }

        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerReg, for: indexPath)
        }
    }

    private func heroConfiguration(for item: PlexMetadata) -> HomeHeroConfiguration {
        let model = feed.heroModel(for: item)
        var config = HomeHeroConfiguration()
        let id = model.id
        config.artwork = model.backdropPath.map { .backdrop($0) } ?? .none
        config.eyebrow = model.eyebrow
        config.title = model.title
        config.subtitle = model.subtitle
        config.actionTitle = model.actionTitle
        config.trailingText = model.trailingText
        config.progress = model.progress
        config.spokenLabel = model.spokenLabel
        config.minimumHeight = Theme.heroHeight(width: collectionView.bounds.width, height: collectionView.bounds.height)
        config.onPrimary = { [weak self] in self?.play(id: id) }
        config.onPrimaryTouch = { [weak self] in self?.warm(id: id, intent: .poised) }
        config.onDetails = { [weak self] in self?.openDetail(id: id) }
        return config
    }
}


extension HomeViewController {
    /// Requests the aired episode the server lacks at once, reporting it to Seerr when no season can be requested.
    func requestMissingNext(_ entry: MissingNext) {
        Haptics.selection()
        SeerrPhoneQuickRequest.send(
            entry.showMetadata, api: api, isOnServer: true, missing: [entry.seerrMissing], from: self
        )
    }
}
