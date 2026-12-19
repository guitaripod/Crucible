import CrucibleCore
import UIKit

/// One button in a detail screen's action row. Its `kind` is the stable identity, so a refreshed
/// title or menu reconfigures the focused button in place instead of replacing it.
struct TVDetailAction {
    enum Kind: String, Hashable, Sendable {
        case primary
        case startOver
        case watched
        case rate
        case playlist
        case watchlist
        case collection
        case audio
        case subtitles
        case goToShow
        case nextEpisode
        case manage
        case copies
        case essentialsOffer
        case essentials
        case previouslyOn
        case checkIn
        case request
        case incompatible
        case titleRules
    }

    enum Appearance: Sendable {
        case primary
        case glass
    }

    var kind: Kind
    var title: String
    var symbol: String?
    var appearance: Appearance = .glass
    var isEnabled = true
    var menu: UIMenu?
    var accessibilityLabel: String?
    var handler: @MainActor () -> Void = {}
}

/// A cast or crew member: the photo when Plex has one, otherwise a monogram.
struct TVDetailPerson: Hashable, Sendable {
    var id: String
    var name: String
    var role: String?
    var photoPath: String?
    var isOpenable = false
}

/// Everything a detail screen shows, as plain values. The screens map their models onto it; the
/// base class turns it into sections, so movie, episode and show detail share one layout.
struct TVDetailContent {
    /// Where the selected season's episodes stand: shown, still being fetched, or not fetchable.
    enum EpisodesState: Equatable, Sendable {
        case loaded
        case loading
        case failed
    }

    var artwork: DetailArtwork
    var header: TVHeroInfo
    var synopsis: String?
    var synopsisTitle: String
    var actions: [TVDetailAction]
    var seasons: [TVChipItem] = []
    var episodesHeader: TVSectionHeader?
    var episodes: [TVCardItem] = []
    var showsEpisodes = false
    var episodesState = EpisodesState.loaded
    var extras: [TVCardItem] = []
    var cast: [TVDetailPerson] = []
    var related: [TVCardItem] = []
    var facts: [DetailFact] = []
}

/// Maps Plex models onto the card family and the hero block.
@MainActor
enum TVDetailMapping {
    static func heroInfo(_ info: DetailHeroInfo, progress: Double?, synopsis: String? = nil) -> TVHeroInfo {
        TVHeroInfo(
            eyebrow: info.eyebrow,
            title: info.title,
            metaParts: info.meta.leading,
            ratings: info.meta.ratings,
            badges: info.badges,
            synopsis: synopsis,
            progress: progress,
            titleStyle: .title1,
            accessibilityText: info.accessibilityText
        )
    }

    static func people(_ roles: [PlexRole]) -> [TVDetailPerson] {
        roles.enumerated().map { index, role in
            TVDetailPerson(id: "cast.\(index)", name: role.tag ?? "", role: role.role, photoPath: role.thumb, isOpenable: PersonSeed(role: role).canOpen)
        }
    }

    static func related(_ items: [PlexMetadata]) -> [TVCardItem] {
        items.map { item in
            let card = DetailRelatedCard(item: item)
            return TVCardItem(
                id: "related.\(card.id)",
                artworkPath: card.posterPath,
                title: card.title,
                subtitle: card.subtitle,
                progress: card.progress,
                isUnwatched: card.isUnwatched,
                placeholderSymbol: card.isShow ? "tv" : "film"
            )
        }
    }

    /// The merged related rail: server titles keep their Plex cards, Trakt titles wear the availability badge and score.
    static func related(
        _ titles: [RelatedTitle],
        availability: (DiscoveryItem) -> DiscoveryAvailability
    ) -> [TVCardItem] {
        titles.map { relatedCard($0, availability: availability) }
    }

    static func relatedCard(
        _ title: RelatedTitle,
        availability: (DiscoveryItem) -> DiscoveryAvailability
    ) -> TVCardItem {
        switch title.source {
        case .server:
            let card = title.card
            return TVCardItem(
                id: title.cardID,
                artworkPath: card.posterPath,
                title: card.title,
                subtitle: card.subtitle,
                progress: card.progress,
                isUnwatched: card.isUnwatched,
                placeholderSymbol: card.isShow ? "tv" : "film"
            )
        case .trakt(let item):
            let card = title.card
            let state = availability(item)
            var cardItem = TVCardItem(
                id: title.cardID,
                title: card.title,
                subtitle: card.subtitle,
                badgeText: DiscoveryCopy.badge(state),
                placeholderSymbol: item.kind == .show ? "tv" : "film"
            )
            cardItem.artworkURL = card.posterURL ?? item.posterURL ?? item.backdropURL
            cardItem.badgeTint = state.isOnServer ? .gold : .trakt
            cardItem.badgeTrailing = true
            cardItem.ratingText = DiscoveryCopy.rating(item.rating)
            if TVDiscoveryRequestState(state).canRequestQuickly {
                cardItem.quickActionSymbol = "plus"
                cardItem.quickActionLabel = SeerrCopy.request
            }
            return cardItem
        }
    }

    private static func eyebrow(for marker: EpisodeStatus.Marker) -> String? {
        switch marker {
        case .inProgress: String(localized: "Continue", comment: "Action title that resumes a partly watched item")
        case .upNext: String(localized: "Up Next")
        case .missing: ShowGapsCopy.notOnServer
        default: nil
        }
    }

    /// An episode that aired and the server lacks: dimmed, with when it aired, and a press asks Seerr for it.
    static func missingEpisode(_ missing: MissingEpisode, shielded: Bool = false) -> TVCardItem {
        let status = EpisodeStatus(missing: missing, shielded: shielded)
        var card = TVCardItem(
            id: missing.id,
            artworkPath: shielded ? nil : missing.thumb,
            title: shielded ? status.title : "\(missing.episode)  ·  " + status.title,
            subtitle: status.metaText.isEmpty ? nil : status.metaText,
            eyebrow: eyebrow(for: status.marker),
            isDimmed: true,
            placeholderSymbol: "tv",
            accessibilityHint: SeerrAccount.shared.isConnected ? SeerrCopy.request : nil
        )
        if SeerrAccount.shared.isConnected {
            card.quickActionSymbol = "plus"
            card.quickActionLabel = SeerrCopy.request
        }
        return card
    }

    static func episode(_ episode: PlexMetadata, status: EpisodeStatus, shielded: Bool = false) -> TVCardItem {
        let number = status.episodeNumber.map { "\($0)  ·  " } ?? ""
        return TVCardItem(
            id: "episode.\(episode.id)",
            artworkPath: shielded ? nil : episode.thumb,
            title: shielded ? status.title : number + status.title,
            subtitle: status.metaText.isEmpty ? nil : status.metaText,
            eyebrow: eyebrow(for: status.marker),
            progress: status.progress,
            isWatched: status.isWatched,
            isDimmed: status.isWatched || status.isSkipped,
            placeholderSymbol: "tv",
            accessibilityHint: String(localized: "Press and hold for more options")
        )
    }
}
