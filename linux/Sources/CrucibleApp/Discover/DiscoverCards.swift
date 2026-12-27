import CrucibleCore
import CrucibleUI
import Foundation

/// The Discover tab's pictures, fetched the way a browser fetches them: Trakt's image host refuses a bare request, and
/// `WebArtwork`'s mark is what routes a card's artwork around the server's own headers.
enum DiscoverArt {
    static func poster(_ item: DiscoveryItem) -> ArtworkSource? {
        marked(item.posterURL)
    }

    static func backdrop(_ item: DiscoveryItem) -> ArtworkSource? {
        marked(item.backdropURL)
    }

    static func headshot(_ url: URL?) -> ArtworkSource? {
        marked(url)
    }

    static func logo(_ item: DiscoveryItem) -> ArtworkSource? {
        marked(item.logoURL)
    }

    private static func marked(_ url: URL?) -> ArtworkSource? {
        guard let url else { return nil }
        return WebArtwork.url([url.absoluteString]).map(ArtworkSource.url)
    }
}

/// The Discover feed's cards: one Trakt title mapped onto the shared card, with its chart place, score and where it stands on
/// the viewer's server drawn over the poster.
enum DiscoverCards {
    /// A chart or shelf entry as a card. `position` numbers the entries when Trakt sends no rank of its own; `showsRank` is
    /// off for the personal and related shelves, whose titles are not placed on a chart.
    static func card(for entry: DiscoveryEntry, kind: DiscoveryKind, position: Int, showsMovement: Bool, availability: DiscoveryAvailability,
                     showsRank: Bool = true) -> CardItem {
        var card = card(for: entry.item, availability: availability)
        var extras: [String] = []
        if showsRank {
            let rank = entry.rank ?? position + 1
            card.rank = rank
            extras.append(DiscoveryCopy.rank(rank))
        }
        if showsMovement, let delta = entry.delta {
            card.rankMovement = delta
            extras.append(movementWords(delta))
        }
        card.spokenExtra = join([card.spokenExtra] + extras)
        return card
    }

    /// One title as a card, whichever shelf or screen shows it.
    static func card(for item: DiscoveryItem, availability: DiscoveryAvailability) -> CardItem {
        let badge = DiscoveryCopy.badge(availability)
        let requestable = isRequestable(availability)
        let score = item.visibleRating
        var card = CardItem(
            id: item.id,
            artwork: DiscoverArt.poster(item),
            title: item.title,
            subtitle: item.metaLine,
            isDimmed: isDimmed(availability),
            placeholderSymbol: item.kind == .movie ? "film" : "tv",
            score: score?.text,
            availability: badge,
            availabilityTone: tone(availability),
            spokenExtra: join([requestable ? SeerrCopy.request : nil, badge])
        )
        card.coversScore = score?.isCovered ?? false
        card.montage = MontageSubject(item, availability: availability).map(CardMontage.init)
        card.primarySymbol = requestable ? "plus" : availability.isOnServer ? "play.fill" : DiscoverActions.requestSymbol(availability)
        card.primaryName = requestable ? SeerrCopy.request : availability.isOnServer ? nil : DiscoverActions.requestTitle(availability)
        card.canToggleWatched = false
        return card
    }

    /// Whether Seerr can still be asked for the title: the server does not play it, has no request on the way, and does not
    /// have it in part. A title nothing is known about yet keeps the plus until its answer arrives.
    static func isRequestable(_ availability: DiscoveryAvailability) -> Bool {
        guard availability.ratingKey == nil else { return false }
        guard let state = availability.seerr else { return true }
        guard state != .failed, state != .blocklisted else { return false }
        return !state.isOnItsWay && state != .available && state != .partiallyAvailable
    }

    /// A refusal dims the poster, as a watched title dims on Home.
    static func isDimmed(_ availability: DiscoveryAvailability) -> Bool {
        guard case .inSeerr(let state) = availability else { return false }
        switch state {
        case .declined, .failed, .blocklisted: return true
        default: return false
        }
    }

    /// One colour per meaning, the same on the feed and the title page: gold is on the server, green is in part, purple is
    /// on its way, and a refusal keeps the neutral badge.
    static func tone(_ availability: DiscoveryAvailability) -> DiscoverCardTone? {
        switch availability {
        case .onServer: return .onServer
        case .inSeerr(.available): return .available
        case .inSeerr(.partiallyAvailable): return .partial
        case .inSeerr(.pending), .inSeerr(.approved), .inSeerr(.downloading): return .incoming
        case .inSeerr(.declined), .inSeerr(.failed), .inSeerr(.blocklisted): return .neutral
        case .inSeerr(.notRequested), .unknown, .notAvailable: return nil
        }
    }

    /// A chart movement in the words a screen reader says.
    static func movementWords(_ delta: Int) -> String {
        if delta > 0 { return DiscoveryCopy.movementUp(delta) }
        if delta < 0 { return DiscoveryCopy.movementDown(-delta) }
        return DiscoveryCopy.movementFlat
    }

    private static func join(_ parts: [String?]) -> String? {
        let said = parts.compactMap { $0 }.filter { !$0.isEmpty }
        return said.isEmpty ? nil : said.joined(separator: ", ")
    }
}
