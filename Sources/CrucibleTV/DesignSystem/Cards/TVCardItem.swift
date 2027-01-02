import CrucibleCore
import UIKit

/// View data for every card in the family. Screens map their Plex models onto it; the cells never
/// see a model, so the same card works for movies, episodes, people, genres and libraries.
enum TVBadgeTint: String, Hashable, Sendable {
    case neutral, trakt, gold, ok
}

struct TVCardItem: Hashable, Sendable {
    var id: String
    var artworkPath: String?
    var title: String
    var subtitle: String?
    var detail: String?
    /// What the title is about, under the caption of a style with lines for it, out of focus while the viewer has it blurred.
    var note: CoverableText?
    var eyebrow: String?
    var progress: Double?
    var isUnwatched = false
    var isWatched = false
    var isDimmed = false
    var badgeText: String?
    var badgeTint: TVBadgeTint?
    /// Draws the availability badge on the art's top-right corner, leaving the top-left for a chart rank.
    var badgeTrailing = false
    /// A chart place drawn large in purple over the front of a Discover card.
    var rankText: String?
    /// A Trakt score pill in the art's bottom-left corner, out of focus while the viewer has scores blurred.
    var rating: CoverableText?
    var placeholderSymbol = "film"
    var accessibilityHint: String?
    var highlight: String?
    /// Artwork from outside the Plex server (a title only Seerr knows), loaded as is.
    var artworkURL: URL?
    /// The card of the title whose page the shelf stands on, its title lit in the accent.
    var isCurrent = false
    /// The title whose scenes play over the artwork while the focus rests on the card.
    var montage: MontageSubject?

    init(
        id: String,
        artworkPath: String? = nil,
        title: String,
        subtitle: String? = nil,
        detail: String? = nil,
        eyebrow: String? = nil,
        progress: Double? = nil,
        isUnwatched: Bool = false,
        isWatched: Bool = false,
        isDimmed: Bool = false,
        badgeText: String? = nil,
        placeholderSymbol: String = "film",
        accessibilityHint: String? = nil,
        highlight: String? = nil
    ) {
        self.id = id
        self.artworkPath = artworkPath
        self.title = title
        self.subtitle = subtitle
        self.detail = detail
        self.eyebrow = eyebrow
        self.progress = progress
        self.isUnwatched = isUnwatched
        self.isWatched = isWatched
        self.isDimmed = isDimmed
        self.badgeText = badgeText
        self.placeholderSymbol = placeholderSymbol
        self.accessibilityHint = accessibilityHint
        self.highlight = highlight
    }

    /// The card with the scenes of `subject` to play.
    func playing(_ subject: MontageSubject?) -> TVCardItem {
        var card = self
        card.montage = subject
        return card
    }

    var hasProgress: Bool { (progress ?? 0) > 0 && (progress ?? 0) < 1 }

    var spokenLabel: String {
        [eyebrow, rankText, title, subtitle, detail, rating.map { $0.isCovered ? CoverCopy.spokenScores : $0.text }, badgeText].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    var spokenValue: String? {
        guard isCurrent else { return watchValue }
        return [String(localized: "Selected"), watchValue].compactMap { $0 }.joined(separator: ", ")
    }

    private var watchValue: String? {
        if hasProgress, let progress { return String(localized: "\(Int((progress * 100).rounded())) percent watched") }
        if isWatched { return String(localized: "Watched", comment: "Watch state of an item") }
        if isUnwatched { return String(localized: "Unwatched", comment: "Watch state of an item") }
        return nil
    }
}
