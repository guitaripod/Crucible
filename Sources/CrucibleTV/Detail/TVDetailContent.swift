import CrucibleCore
import CrucibleDesign
import UIKit

/// One button in a detail screen's action row. Its `kind` is the stable identity, so a refreshed
/// title or menu reconfigures the focused button in place instead of replacing it.
struct TVDetailAction {
    enum Kind: String, Hashable, Sendable {
        case primary
        case startOver
        case together
        case uncover
        case watched
        case rate
        case playlist
        case channel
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
        case covers
        case share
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

@MainActor
extension TVDetailAction {
    /// Show What's Blurred while something about `subject` is, Blur Again once it was shown for now; nil when nothing is blurred.
    static func uncover(_ subject: CoverSubject?) -> TVDetailAction? {
        guard let subject else { return nil }
        let isCovered = CoverBook.shared.coversAnything(of: subject)
        guard isCovered || CoverBook.shared.isOpenForNow(subject) else { return nil }
        return TVDetailAction(kind: .uncover, title: isCovered ? CoverCopy.openAll : CoverCopy.closeAll, symbol: isCovered ? "eye" : "eye.slash", handler: {
            if isCovered { CoverBook.shared.openAll(of: subject) } else { CoverBook.shared.close(subject) }
        })
    }

    /// Spoilers & Scores: the title's own answer in place of the settings.
    static func covers(_ subject: CoverSubject, isShow: Bool) -> TVDetailAction {
        TVDetailAction(kind: .covers, title: CoverCopy.title, menu: CoverMenu.menu(for: subject, isShow: isShow))
    }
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
    var synopsis: CoverableText?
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
    static func heroInfo(_ info: DetailHeroInfo, progress: Double?, synopsis: CoverableText? = nil) -> TVHeroInfo {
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
            ).playing(MontageSubject(item))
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
        case .server(let item):
            let card = title.card
            return TVCardItem(
                id: title.cardID,
                artworkPath: card.posterPath,
                title: card.title,
                subtitle: card.subtitle,
                progress: card.progress,
                isUnwatched: card.isUnwatched,
                placeholderSymbol: card.isShow ? "tv" : "film"
            ).playing(MontageSubject(item))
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
            cardItem.rating = item.visibleRating
            cardItem.montage = MontageSubject(item, availability: state)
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
    static func missingEpisode(_ missing: MissingEpisode, showKey: String) -> TVCardItem {
        let status = EpisodeStatus(missing: missing, showKey: showKey)
        return TVCardItem(
            id: missing.id,
            artworkPath: missing.visibleThumb(showKey: showKey),
            title: status.isTitleCovered ? status.title : "\(missing.episode)  ·  " + status.title,
            subtitle: status.metaText.isEmpty ? nil : status.metaText,
            eyebrow: eyebrow(for: status.marker),
            isDimmed: true,
            placeholderSymbol: "tv",
            accessibilityHint: SeerrAccount.shared.isConnected ? SeerrCopy.request : nil
        )
    }

    static func episode(_ episode: PlexMetadata, status: EpisodeStatus) -> TVCardItem {
        let number = status.episodeNumber.map { "\($0)  ·  " } ?? ""
        return TVCardItem(
            id: "episode.\(episode.id)",
            artworkPath: episode.visibleThumb,
            title: status.isTitleCovered ? status.title : number + status.title,
            subtitle: status.metaText.isEmpty ? nil : status.metaText,
            eyebrow: eyebrow(for: status.marker),
            progress: status.progress,
            isWatched: status.isWatched,
            isDimmed: status.isWatched || status.isSkipped,
            placeholderSymbol: "tv",
            accessibilityHint: String(localized: "Press and hold for more options")
        ).playing(MontageSubject(episode))
    }
}
