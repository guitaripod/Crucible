import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarCore
import os
@preconcurrency import UIKit

extension HomeViewController {
    // MARK: - Cells

    func configureDataSource() {
        let stageReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            cell.contentConfiguration = self?.stageConfiguration()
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
            guard let entry = self?.missingNext.first(where: { $0.id == id }) else { return }
            cell.contentConfiguration = HomeMediaActions.posterConfiguration(for: entry)
            cell.accessibilityIdentifier = "home.missingNext.\(entry.showRatingKey)"
        }

        let releaseReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let release = self?.releases.first(where: { $0.id == id }) else { return }
            cell.contentConfiguration = WatchlistReleaseActions.posterConfiguration(for: release)
            cell.accessibilityIdentifier = "home.release.\(release.discoverKey)"
        }

        let topTenReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let entry = self?.topTen.entries.first(where: { $0.id == id }), let item = entry.item else { return }
            cell.contentConfiguration = TopTenCardConfiguration(entry: entry, item: item)
            cell.accessibilityIdentifier = "home.top10.\(entry.rank)"
        }

        let clipMarkReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { cell, _, id in
            guard let clip = ClipMarks.shared.waiting.first(where: { $0.id == id }) else { return }
            cell.contentConfiguration = Self.clipMarkConfiguration(for: clip)
            cell.accessibilityIdentifier = "home.clipMark.\(id)"
        }

        let weekReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            cell.contentConfiguration = HomeWeekConfiguration(model: self?.weekSummary?.cardModel)
            cell.accessibilityIdentifier = "home.week"
        }

        let invitationReg = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            cell.contentConfiguration = self?.invitations.first { $0.id == id }.map(HomeInvitationConfiguration.init)
            cell.accessibilityIdentifier = "home.invitation"
        }

        let skeletonReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = HomeSkeletonConfiguration(isUpright: stageGeometry.isUpright, stageHeight: stageRoom)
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
            case .stage:
                return collectionView.dequeueConfiguredReusableCell(using: stageReg, for: indexPath, item: item)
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
            case .invitation(let id):
                return collectionView.dequeueConfiguredReusableCell(using: invitationReg, for: indexPath, item: id)
            case .clipMark(let id):
                return collectionView.dequeueConfiguredReusableCell(using: clipMarkReg, for: indexPath, item: id)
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
            case .clipMarks:
                config.title = ClipMarkCopy.row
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
                if SharedTitles.isAvailable {
                    config.actionTitle = SharingCopy.share
                    config.onAction = { [weak self] in self?.shareTopTen() }
                }
            case .rateWatched:
                config.title = RatingAskCopy.rowTitle
                config.actionTitle = String(localized: "See All")
                config.onAction = { [weak self] in self?.showAllAsks() }
            case .skeleton, .stage, .invitations, .tonight, .nothingFits, .week, .serverInvite:
                break
            }
            config.onHold = { [weak self] in self?.arrangeRows() }
            cell.contentConfiguration = config
        }

        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerReg, for: indexPath)
        }
    }
}
