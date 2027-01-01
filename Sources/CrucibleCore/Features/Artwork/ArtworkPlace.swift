import Foundation

/// One picture of a title its owner can change: whose it is and which of its two kinds. An episode's card may show its own
/// still, its season's poster or its show's, so its menu reaches all of them.
package struct ArtworkPlace: Hashable, Sendable, Identifiable {
    package enum Role: String, Sendable {
        case poster
        case background
        case episode
        case season
        case show
    }

    package let ratingKey: String
    package let role: Role

    package var id: String { role.rawValue }
    package var kind: ArtworkKind { role == .background ? .background : .poster }
    /// Whether the picture is as wide as the film rather than a poster.
    package var isWide: Bool { role == .background || role == .episode }

    package var title: String {
        switch role {
        case .poster: String(localized: "Poster", comment: "Change Artwork: the tab with a title's posters")
        case .background: String(localized: "Background", comment: "Change Artwork: the tab with a title's background pictures")
        case .episode: String(localized: "Episode", comment: "Change Artwork: the tab with the pictures of the episode itself")
        case .season: String(localized: "Season", comment: "Change Artwork: the tab with the posters of the episode's season")
        case .show: String(localized: "Show", comment: "Change Artwork: the tab with the posters of the show")
        }
    }

    /// The pictures `item`'s card may show, the likeliest first; none for what the signed-in account may not change. An
    /// episode whose picture the viewer keeps covered leaves its own out, since every choice would give it away.
    @MainActor
    package static func places(of item: PlexMetadata, isOwner: Bool? = nil) -> [ArtworkPlace] {
        guard isOwner ?? ServerOwnership.allows(.artwork, on: item.id), ServerSeat.isTitle(item.id) else { return [] }
        switch item.mediaType {
        case "movie", "show":
            return [ArtworkPlace(ratingKey: item.id, role: .poster), ArtworkPlace(ratingKey: item.id, role: .background)]
        case "season":
            return [ArtworkPlace(ratingKey: item.id, role: .season)] + ofShow(item.parentRatingKey)
        case "episode":
            let own = MontagePlan.isCovered(item) ? [] : [ArtworkPlace(ratingKey: item.id, role: .episode)]
            return own + (item.parentRatingKey.map { [ArtworkPlace(ratingKey: $0, role: .season)] } ?? []) + ofShow(item.grandparentRatingKey)
        default:
            return []
        }
    }

    private static func ofShow(_ key: String?) -> [ArtworkPlace] {
        guard let key, !key.isEmpty else { return [] }
        return [ArtworkPlace(ratingKey: key, role: .show), ArtworkPlace(ratingKey: key, role: .background)]
    }
}

package enum ArtworkCopy {
    package static let symbol = "photo.on.rectangle"

    package static var menuTitle: String {
        String(localized: "Change Artwork…", comment: "Menu item of a title that opens its posters and backgrounds to choose from")
    }

    package static var title: String {
        String(localized: "Change Artwork", comment: "Title of the screen where a title's poster or background is chosen")
    }

    package static var use: String {
        String(localized: "Use This Picture", comment: "Button that makes the picture shown a title's artwork")
    }

    package static var inUse: String {
        String(localized: "In Use", comment: "Caption of the artwork a title uses now")
    }

    package static var empty: String {
        String(localized: "Nothing to Choose From", comment: "Artwork picker empty state")
    }

    package static var save: String {
        String(localized: "Save to Photos", comment: "Button that saves a poster or background to the photo library")
    }

    package static var share: String { String(localized: "Share", comment: "Button that shares the Wrapped image") }
    package static var copy: String { String(localized: "Copy") }
    package static var copied: String { String(localized: "Copied") }
    package static var close: String { String(localized: "Close", comment: "Button that dismisses the paywall") }

    package static var saved: String {
        String(localized: "Saved to Photos", comment: "Confirmation after the watch card was saved to the photo library")
    }

    package static var saveFailed: String {
        String(localized: "Couldn't Save to Photos", comment: "Shown when the watch card could not be saved to the photo library")
    }

    package static var shareFailed: String {
        String(localized: "Couldn’t Share", comment: "Title of the alert shown when a title or list could not be shared as a link")
    }

    package static var allowPhotos: String {
        String(localized: "To save pictures, let Crucible add photos in Settings.", comment: "Message of the alert shown when Crucible may not save a poster or background to the photo library")
    }
}
