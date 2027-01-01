import CrucibleCore
import UIKit

enum TVHomeSection: Hashable {
    case hero
    case invitations
    case nothingFits
    case continueWatching
    case upNext
    case week
    case recentlyAdded
    case watchlistReleases
    case rateWatched
    case topTen

    var bucket: HomeBucket? {
        switch self {
        case .continueWatching: .continueWatching
        case .upNext: .upNext
        case .recentlyAdded: .recentlyAdded
        case .hero, .invitations, .nothingFits, .week, .watchlistReleases, .rateWatched, .topTen: nil
        }
    }

    /// The row of the viewer's Home order this section draws.
    var homeRow: HomeRow? {
        switch self {
        case .continueWatching: .continueWatching
        case .upNext: .upNext
        case .week: .thisWeek
        case .recentlyAdded: .recentlyAdded
        case .watchlistReleases: .watchlistReleases
        case .rateWatched: .rateWatched
        case .topTen: .topTen
        case .hero, .invitations, .nothingFits: nil
        }
    }
}

enum TVHomeItem: Hashable {
    case hero
    case card(String, HomeBucket)
    case rate(String)
    case release(String)
    case top(String)
    case missingNext(String)
    case invitation(String)
    case week
    case clips
    case whatToWatch
    case surprise
    case showEverything
}

/// Numbers only Home uses.
enum TVHomeMetrics {
    static let backdropDimmingDistance: CGFloat = 520
    static let weekTileSize = CGSize(width: 960, height: 260)
    static let invitationSize = CGSize(width: 960, height: 200)
}

/// Maps the shared Home models onto the tvOS design-system data.
@MainActor
enum TVHomeContent {
    static func card(for media: PlexMetadata, bucket: HomeBucket) -> TVCardItem {
        let layout: HomeCardModel.Layout = bucket == .recentlyAdded ? .poster : .landscape
        let model = HomeCardModel(item: media, bucket: bucket, layout: layout)
        return TVCardItem(
            id: model.id,
            artworkPath: model.imagePath,
            title: model.title,
            subtitle: model.subtitle,
            detail: model.trailingText,
            eyebrow: model.news?.eyebrow,
            progress: model.progress,
            isUnwatched: model.isUnwatched,
            badgeText: model.news?.badge.localizedUppercase,
            placeholderSymbol: model.usesSeriesPlaceholder ? "tv" : "film"
        ).playing(MontageSubject(media))
    }

    static func card(for ask: RatingAsk, now: Date = Date()) -> TVCardItem {
        TVCardItem(
            id: ask.id,
            artworkPath: ask.posterPath,
            title: ask.title,
            subtitle: ask.caption(now: now),
            placeholderSymbol: ask.isShow ? "tv" : "film",
            accessibilityHint: UserRatingCopy.rate
        ).playing(MontageSubject(ratingKey: ask.ratingKey, type: ask.mediaType))
    }

    /// The dimmed card Up Next ends with for a show the viewer is caught up on whose next episode the server lacks.
    static func card(for entry: MissingNext) -> TVCardItem {
        TVCardItem(
            id: entry.id,
            artworkPath: entry.artPath ?? entry.posterPath,
            title: entry.showTitle,
            subtitle: entry.caption,
            isDimmed: true,
            placeholderSymbol: "tv"
        )
    }

    static func card(for release: WatchlistRelease, now: Date = Date()) -> TVCardItem {
        TVCardItem(
            id: release.id,
            artworkPath: release.posterPath,
            title: release.title,
            subtitle: release.caption(now: now),
            badgeText: release.news.badge.localizedUppercase,
            placeholderSymbol: "tv"
        )
    }

    /// A place on Top 10 on Your Server: the title's poster, who watched it this week and its move since the week before.
    static func topTen(_ entry: ServerTopTen.Entry, item: PlexMetadata) -> TVTopTenCard {
        let model = HomeCardModel(item: item, bucket: .recentlyAdded, layout: .poster)
        let card = TVCardItem(
            id: entry.id,
            artworkPath: model.imagePath,
            title: model.title,
            subtitle: TopTenCopy.caption(entry),
            isUnwatched: model.isUnwatched,
            badgeText: TopTenCopy.badge(entry.movement)?.localizedUppercase,
            placeholderSymbol: model.usesSeriesPlaceholder ? "tv" : "film"
        ).playing(MontageSubject(item))
        return TVTopTenCard(rank: entry.rank, card: card, spokenLabel: TopTenCopy.spoken(entry, title: model.title))
    }

    /// The row under the hero already says why its title is there, so the eyebrow speaks only of news ("New Season").
    static func heroInfo(for media: PlexMetadata, model: HomeHeroModel) -> TVHeroInfo {
        var info = TVHeroInfo(
            eyebrow: model.isNews ? model.eyebrow : nil,
            title: model.title,
            metaParts: model.metaParts,
            badges: model.badges,
            synopsis: media.visibleSynopsis,
            progress: model.progress,
            titleStyle: .title1,
            accessibilityText: model.accessibilityText
        )
        info.inlinesBadges = true
        info.logoPath = model.logoPath
        return info
    }
}
