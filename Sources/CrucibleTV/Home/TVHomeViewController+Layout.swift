import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarCore
import UIKit

extension TVHomeViewController {
    static func makeLayout(_ source: LayoutSource) -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [source] index, _ in
            guard let section = source.screen?.dataSource.snapshot().sectionIdentifiers[safe: index] else { return nil }
            switch section {
            case .hero:
                let hero = TVShelf.hero()
                hero.contentInsets = NSDirectionalEdgeInsets(top: TVMetrics.Hero.topClearance, leading: 0, bottom: 0, trailing: 0)
                return hero
            case .continueWatching, .upNext:
                return TVShelf.landscape()
            case .week:
                return Self.weekSection()
            case .invitations:
                return TVShelf.tile(TVHomeMetrics.invitationSize)
            case .nothingFits:
                return TVShelf.tile(TVHomeMetrics.weekTileSize)
            case .recentlyAdded, .watchlistReleases, .rateWatched:
                return TVShelf.poster()
            case .topTen:
                return TVShelf.tile(TVTopTenCell.size)
            }
        }
    }

    private static func weekSection() -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(
            widthDimension: .absolute(TVHomeMetrics.weekTileSize.width),
            heightDimension: .absolute(TVHomeMetrics.weekTileSize.height)
        )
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
}
