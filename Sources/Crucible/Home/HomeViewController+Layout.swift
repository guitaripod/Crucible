import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarCore
import os
@preconcurrency import UIKit

extension HomeViewController {
    // MARK: - Layout

    func createLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] sectionIndex, environment in
            guard let self,
                  let section = dataSource.snapshot().sectionIdentifiers[safe: sectionIndex] else { return nil }
            let hugeType = environment.traitCollection.preferredContentSizeCategory >= .accessibilityExtraLarge
            let room = Theme.Room(environment)
            switch section {
            case .skeleton:
                let layoutSection = Self.fullWidthSection(estimatedHeight: 420)
                layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 0, bottom: 0, trailing: 0)
                return layoutSection
            case .tonight:
                let layoutSection = Self.fullWidthSection(estimatedHeight: 72)
                layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: Theme.Space.xs, trailing: 0)
                return layoutSection
            case .nothingFits:
                let layoutSection = Self.fullWidthSection(estimatedHeight: 280)
                layoutSection.contentInsets = Theme.sideInsets(environment, maxWidth: Theme.readableWidth)
                return layoutSection
            case .stage:
                let layoutSection = Self.fullWidthSection(estimatedHeight: max(self.stageGeometry.height - self.stageTop, 240))
                layoutSection.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: Theme.Space.s, trailing: 0)
                return layoutSection
            case .serverInvite:
                let layoutSection = Self.fullWidthSection(estimatedHeight: 220)
                layoutSection.contentInsets = DetailLayout.rowInsets(top: Theme.Space.l, bottom: Theme.Space.xs, environment: environment)
                return layoutSection
            case .invitations:
                let layoutSection = Self.fullWidthSection(estimatedHeight: 96)
                var insets = Theme.sideInsets(environment)
                insets.bottom = Theme.Space.s
                layoutSection.contentInsets = insets
                layoutSection.interGroupSpacing = Theme.Space.s
                return layoutSection
            case .week:
                let layoutSection = Self.fullWidthSection(estimatedHeight: 96)
                var insets = Theme.sideInsets(environment)
                insets.top = Theme.Space.m
                insets.bottom = Theme.Space.xs
                layoutSection.contentInsets = insets
                return layoutSection
            case .clipMarks, .continueWatching:
                let width = self.railWidth(preferred: room.landscapeCardWidth, minimum: 150, room: room, environment: environment)
                return Theme.railSection(
                    width: width,
                    estimatedHeight: width * 9 / 16 + 52,
                    columns: hugeType ? 1 : nil,
                    gutter: room.gutter
                )
            case .upNext, .recentlyAdded, .watchlistReleases, .rateWatched:
                let width = self.railWidth(preferred: room.posterRailWidth, minimum: 96, room: room, environment: environment)
                return Theme.railSection(
                    width: width,
                    estimatedHeight: width * Theme.Size.posterAspect + Theme.Size.captionBlockHeight,
                    columns: hugeType ? 2 : nil,
                    gutter: room.gutter
                )
            case .topTen:
                let geometry = RankNumeralView.Geometry.self
                let width = self.railWidth(
                    preferred: geometry.cardWidth(poster: room.posterRailWidth),
                    minimum: geometry.cardWidth(poster: 96),
                    room: room,
                    environment: environment
                )
                return Theme.railSection(
                    width: width,
                    estimatedHeight: geometry.posterWidth(card: width) * Theme.Size.posterAspect + Theme.Size.captionBlockHeight,
                    columns: nil,
                    gutter: room.gutter
                )
            }
        }
    }

    /// The width a rail's cards take so a whole number of them fills the screen beside the bar rather than running under it.
    private func railWidth(
        preferred: CGFloat,
        minimum: CGFloat,
        room: Theme.Room,
        environment: NSCollectionLayoutEnvironment
    ) -> CGFloat {
        let available = environment.container.effectiveContentSize.width - room.gutter * 2
        return Theme.railWidth(preferred: preferred, minimum: minimum, available: available, gap: Theme.Space.s)
    }

    private static func fullWidthSection(estimatedHeight: CGFloat) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(estimatedHeight))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
        return NSCollectionLayoutSection(group: group)
    }
}
