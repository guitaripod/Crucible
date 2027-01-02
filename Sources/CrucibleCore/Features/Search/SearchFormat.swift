import Foundation

package enum SearchFormat {
    package static func episodeCode(_ item: PlexMetadata) -> String? {
        episodeCode(season: item.parentIndex, episode: item.index)
    }

    /// "S2 E5" with the letters of the app's language, or nothing where either number is missing.
    package static func episodeCode(season: Int?, episode: Int?) -> String? {
        guard let season, let episode else { return nil }
        return String(localized: "S\(season) E\(episode)")
    }

    /// The "S# E# · Title" line shown under an episode's show name.
    package static func episodeSubtitle(_ item: PlexMetadata) -> String {
        [episodeCode(item), item.visibleTitle].compactMap { $0 }.joined(separator: " · ")
    }

    /// The line under a found title: which episode it is, or what kind of title and from when.
    package static func foundSubtitle(_ item: PlexMetadata) -> String {
        item.mediaType == "episode" ? episodeSubtitle(item) : typeLine(for: item)
    }

    package static func typeLine(for item: PlexMetadata) -> String {
        var parts = [String]()
        switch item.mediaType {
        case "show":
            parts.append(String(localized: "Show"))
            if let year = item.year { parts.append("\(year)") }
            if let seasons = item.childCount, seasons > 0 {
                parts.append(seasons == 1 ? String(localized: "1 season") : String(localized: "\(seasons) seasons"))
            }
        case "episode":
            parts.append(String(localized: "Episode"))
            if let code = episodeCode(item) { parts.append(code) }
            if item.grandparentTitle != nil { parts.append(item.visibleTitle) }
        default:
            parts.append(String(localized: "Movie"))
            if let year = item.year { parts.append("\(year)") }
            let duration = Formatters.duration(item.durationSecs)
            if !duration.isEmpty { parts.append(duration) }
        }
        return parts.joined(separator: " · ")
    }
}
