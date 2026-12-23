import Foundation

package struct HistoryRowPresentation: Hashable, Sendable {
    package let posterPath: String?
    package let title: String
    package let subtitle: String
    package let timeText: String?
}

package enum HistoryDestination: Hashable, Sendable {
    case episode(ratingKey: String, showRatingKey: String?, seasonRatingKey: String?)
    case show(ratingKey: String)
    case movie(ratingKey: String)
}

extension HistoryItem {
    /// Episodes read as the show with an "S2 · E4 · Episode title" line and the show's poster; everything
    /// else reads as its own title with a "Movie" or "Show" line. An episode whose title is covered goes by its numbers.
    package var row: HistoryRowPresentation {
        let isEpisode = type == "episode"
        var subtitleParts = [String]()
        if isEpisode {
            if let parentIndex { subtitleParts.append("S\(parentIndex)") }
            if let index { subtitleParts.append("E\(index)") }
            if index == nil || visibleTitle == title { subtitleParts.append(visibleTitle) }
        } else {
            subtitleParts.append(type == "show" ? String(localized: "Show", comment: "Media type: a TV show") : String(localized: "Movie", comment: "Media type: a film"))
        }
        return HistoryRowPresentation(
            posterPath: isEpisode ? (grandparentThumb ?? visibleThumb) : thumb,
            title: isEpisode ? (grandparentTitle ?? visibleTitle) : title,
            subtitle: subtitleParts.joined(separator: " · "),
            timeText: HistoryDay.timeText(viewedAt)
        )
    }

    /// Where selecting the row leads. Anything that is not an episode or a show opens as a movie.
    package var destination: HistoryDestination {
        switch type {
        case "episode":
            return .episode(ratingKey: ratingKey, showRatingKey: grandparentRatingKey, seasonRatingKey: parentRatingKey)
        case "show":
            return .show(ratingKey: ratingKey)
        default:
            return .movie(ratingKey: ratingKey)
        }
    }
}
