import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// Compositional sections shared by the movie/episode and show detail screens.
@MainActor
enum DetailLayout {
    /// A row that insets its own content by 16 points. On a large screen the row starts at the screen's gutter and its content stops at
    /// `maxWidth`, so buttons and text keep a readable length instead of spanning the window.
    static func fullWidth(
        top: CGFloat,
        bottom: CGFloat = 0,
        environment: NSCollectionLayoutEnvironment,
        maxWidth: CGFloat? = Theme.readableWidth
    ) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(52))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = rowInsets(top: top, bottom: bottom, environment: environment, maxWidth: maxWidth)
        return section
    }

    /// The section insets that place a self-insetting row as `fullWidth` describes.
    static func rowInsets(
        top: CGFloat,
        bottom: CGFloat = 0,
        environment: NSCollectionLayoutEnvironment,
        maxWidth: CGFloat? = Theme.readableWidth
    ) -> NSDirectionalEdgeInsets {
        let width = environment.container.effectiveContentSize.width
        let row = rowFrame(width: width, room: Theme.Room(environment), maxWidth: maxWidth)
        return NSDirectionalEdgeInsets(top: top, leading: row.leading, bottom: bottom, trailing: width - row.leading - row.width)
    }

    /// Where a self-insetting row sits in a screen `width` wide: flush on a phone, from the gutter and at most `maxWidth` of content on a
    /// large screen.
    private static func rowFrame(width: CGFloat, room: Theme.Room, maxWidth: CGFloat?) -> (leading: CGFloat, width: CGFloat) {
        guard room != .compact else { return (0, width) }
        let leading = room.gutter - Theme.Space.m
        let available = width - leading * 2
        let capped = maxWidth.map { min(available, $0 + Theme.Space.m * 2) } ?? available
        return (leading, capped)
    }

    /// The width of the text inside a full-width row, for measuring where a synopsis truncates.
    static func textWidth(in bounds: CGSize) -> CGFloat {
        let room = Theme.Room(width: bounds.width, height: bounds.height)
        return rowFrame(width: bounds.width, room: room, maxWidth: Theme.readableWidth).width - Theme.Space.m * 2
    }

    /// Rows down the page at the width text reads at, under a heading: a title's where to watch and its other names.
    static func rows(
        top: CGFloat,
        bottom: CGFloat = 0,
        header: Bool,
        environment: NSCollectionLayoutEnvironment
    ) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(64))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = Theme.Space.s
        var insets = Theme.sideInsets(environment, maxWidth: Theme.readableWidth)
        insets.top = top
        insets.bottom = bottom
        section.contentInsets = insets
        if header { section.boundarySupplementaryItems = [Self.header()] }
        return section
    }

    /// A chips row whose cell already has the page's side margin: the section keeps only the header's room, so the
    /// aliases start at the same margin as the rows above instead of twice.
    static func chipsRow(top: CGFloat, bottom: CGFloat = 0, header: Bool, environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(52))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.contentInsets = rowInsets(top: top, bottom: bottom, environment: environment)
        if header { section.boundarySupplementaryItems = [Self.header()] }
        return section
    }

    /// The scores of every site for a discovery title, each card as wide as its brand and its number need.
    static func scoreRail(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let width: CGFloat = Theme.Room(environment) == .compact ? 146 : 162
        let size = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .estimated(98))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuous
        section.interGroupSpacing = Theme.Space.s
        section.contentInsets = Theme.sideInsets(environment)
        section.boundarySupplementaryItems = [header()]
        return section
    }

    static func castRail(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let gutter = Theme.Room(environment).gutter
        let size = NSCollectionLayoutSize(widthDimension: .absolute(78), heightDimension: .estimated(118))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuous
        section.interGroupSpacing = 14
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: gutter, bottom: 0, trailing: gutter)
        section.boundarySupplementaryItems = [header()]
        return section
    }

    /// Two facts to a row on a phone, three or four across a large screen.
    static func factsGrid(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let room = Theme.Room(environment)
        let columns = room == .compact ? 2 : (room == .regular ? 3 : 4)
        let itemSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1 / CGFloat(columns)), heightDimension: .estimated(52))
        let item = NSCollectionLayoutItem(layoutSize: itemSize)
        let groupSize = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(52))
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: groupSize, repeatingSubitem: item, count: columns)
        group.interItemSpacing = .fixed(Theme.Space.m)
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = 14
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: room.gutter, bottom: 0, trailing: room.gutter)
        section.boundarySupplementaryItems = [header()]
        return section
    }

    static func posterRail(_ environment: NSCollectionLayoutEnvironment, bottom: CGFloat = Theme.Space.xl) -> NSCollectionLayoutSection {
        let room = Theme.Room(environment)
        let width = room.posterRailWidth
        let size = NSCollectionLayoutSize(
            widthDimension: .absolute(width),
            heightDimension: .estimated(width * Theme.Size.posterAspect + Theme.Size.captionBlockHeight)
        )
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuous
        section.interGroupSpacing = Theme.Space.s
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: room.gutter, bottom: bottom, trailing: room.gutter)
        section.boundarySupplementaryItems = [header()]
        return section
    }

    /// A rail of 16:9 cards, wide enough to read a title under: the trailers and extras of a title.
    static func landscapeRail(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let room = Theme.Room(environment)
        let width: CGFloat = room == .compact ? 250 : 300
        let size = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .estimated(width * 9 / 16 + Theme.Size.captionBlockHeight))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuous
        section.interGroupSpacing = Theme.Space.s
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: room.gutter, bottom: Theme.Space.m, trailing: room.gutter)
        section.boundarySupplementaryItems = [header()]
        return section
    }

    /// The fight card: its rows down the page at the width text reads at, a little air between bouts, under a heading.
    static func fightCard(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let section = fullWidth(top: 0, environment: environment)
        section.interGroupSpacing = Theme.Space.xs + 2
        let heading = header()
        heading.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Theme.Space.m, bottom: 0, trailing: Theme.Space.m)
        section.boundarySupplementaryItems = [heading]
        return section
    }

    static func header() -> NSCollectionLayoutBoundarySupplementaryItem {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(52))
        return NSCollectionLayoutBoundarySupplementaryItem(layoutSize: size, elementKind: UICollectionView.elementKindSectionHeader, alignment: .top)
    }

    /// A related title Trakt knows, whose picture is a URL of its own rather than a path on the server.
    static func posterConfiguration(for item: DiscoveryItem) -> PosterContentConfiguration {
        PosterContentConfiguration(
            posterURL: item.posterURL,
            title: item.title,
            subtitle: item.metaLine,
            placeholderIcon: item.kind == .show ? "tv" : "film"
        )
    }

    /// A related title Trakt knows, carrying where it stands for the viewer's server: the badge it wears and the one action
    /// its corner offers, which opens the server's page when it holds the title and asks Seerr when it does not.
    static func posterConfiguration(for item: DiscoveryItem, availability: DiscoveryAvailability) -> PosterContentConfiguration {
        var config = posterConfiguration(for: item)
        applyRelatedAvailability(availability, to: &config)
        return config
    }

    /// One entry of the merged "More Like This" rail, drawn as the server draws its own title or as Discover draws Trakt's.
    static func posterConfiguration(for title: RelatedTitle, availability: DiscoveryAvailability) -> PosterContentConfiguration {
        switch title.source {
        case .server(let item): return posterConfiguration(for: item)
        case .trakt(let item): return posterConfiguration(for: item, availability: availability)
        }
    }

    /// The badge and the quick action of a Trakt related title: the states the viewer can do something about in a rail say so
    /// in its corner, while a state still on its way or already handled wears only its badge.
    private static func applyRelatedAvailability(_ availability: DiscoveryAvailability, to config: inout PosterContentConfiguration) {
        let state = DiscoveryRequestState(availability)
        if let text = DiscoveryCopy.badge(availability) {
            config.badgeText = text
            config.badgeTint = discoveryAvailabilityColor(availability)
        } else if availability != .unknown, state == .request {
            config.badgeText = SeerrCopy.request
            config.badgeTint = DiscoveryPalette.accentOnArt
        }
        guard availability != .unknown else { return }
        switch state {
        case .onServer:
            config.showPlayButton = true
            config.quickActionSymbol = "play.fill"
            config.quickActionLabel = DiscoveryCopy.openInCrucible
        case .request:
            config.showPlayButton = true
            config.quickActionSymbol = "plus"
            config.quickActionLabel = SeerrCopy.request
        default:
            break
        }
    }

    static func posterConfiguration(for item: PlexMetadata) -> PosterContentConfiguration {
        let card = DetailRelatedCard(item: item)
        return PosterContentConfiguration(
            posterPath: card.posterPath,
            title: card.title,
            subtitle: card.subtitle,
            progress: card.progress,
            placeholderIcon: card.isShow ? "tv" : "film",
            isUnwatched: card.isUnwatched,
            isDownloaded: DownloadManager.shared.isDownloaded(card.id)
        )
    }
}
