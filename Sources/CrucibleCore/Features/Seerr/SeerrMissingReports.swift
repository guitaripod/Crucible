import Foundation

/// An issue as Seerr lists it: what kind, which season and episode, and the title it is on.
package struct SeerrIssue: Decodable, Sendable, Equatable {
    package let id: Int
    package let issueType: Int?
    package let problemSeason: Int?
    package let problemEpisode: Int?
    package let media: SeerrMediaInfo?
    package let createdBy: SeerrUser?
    package let createdAt: String?
}

/// How long a request or report may sit with nothing downloading it before the Requests screen warns.
package enum SeerrFetchWatch {
    package static let grace: TimeInterval = 3600
}

/// A season reported as missing episodes and still open, as the Requests screen lists it under its requests: the show,
/// the season and the episodes named, however many issues named them.
package struct SeerrMissingReportEntry: Equatable, Sendable, Identifiable {
    package let tmdbID: Int
    package let season: Int
    package let episodes: [Int]
    package let title: String
    package let year: Int?
    package let posterPath: String?
    package let ratingKey: String?
    /// When the season was first reported missing.
    package let reportedAt: Date?

    package var id: String { "\(tmdbID).\(season)" }

    /// When to warn that nothing is fetching what was reported: an hour after the report, while it stays open.
    package func unfetchedSince(now: Date = Date()) -> Date? {
        guard let reportedAt, now.timeIntervalSince(reportedAt) >= SeerrFetchWatch.grace else { return nil }
        return reportedAt
    }

    /// "Season 1 · Episode 10" or "Season 1 · 3 episodes", or the season alone when no episode was named.
    package var detail: String {
        let season = String(localized: "Season \(season)", comment: "A show request for one season, e.g. Season 2")
        switch episodes.count {
        case 0: return season
        case 1: return season + " · " + String(localized: "Episode \(episodes[0])", comment: "One missing episode, e.g. Episode 10")
        default: return season + " · " + String(localized: "\(episodes.count) episodes", comment: "Number of episodes in a season")
        }
    }

    /// The open issues for missing episodes grouped by show and season, newest first, with the titles `details` names.
    package static func entries(from issues: [SeerrIssue], details: [Int: SeerrTitleDetails]) -> [SeerrMissingReportEntry] {
        var order: [String] = []
        var grouped: [String: (tmdb: Int, season: Int, episodes: Set<Int>, ratingKey: String?, reportedAt: Date?)] = [:]
        for issue in issues where issue.issueType == SeerrIssueKind.other {
            guard let season = issue.problemSeason, season > 0, let media = issue.media, media.mediaType == "tv", let tmdb = media.tmdbId else { continue }
            let key = "\(tmdb).\(season)"
            if grouped[key] == nil {
                order.append(key)
                grouped[key] = (tmdb, season, [], media.ratingKey, nil)
            }
            if let reported = issue.createdAt.flatMap(SeerrDate.parse), grouped[key]?.reportedAt.map({ reported < $0 }) ?? true {
                grouped[key]?.reportedAt = reported
            }
            if let episode = issue.problemEpisode, episode > 0 { grouped[key]?.episodes.insert(episode) }
        }
        return order.compactMap { key in
            guard let group = grouped[key] else { return nil }
            let found = details[group.tmdb]
            return SeerrMissingReportEntry(
                tmdbID: group.tmdb, season: group.season, episodes: group.episodes.sorted(),
                title: found?.displayTitle ?? String(localized: "Untitled", comment: "A Seerr request whose title could not be loaded"),
                year: found?.year, posterPath: found?.posterPath, ratingKey: group.ratingKey, reportedAt: group.reportedAt
            )
        }
    }
}

extension SeerrRequests {
    /// The seasons reported missing that are still open, for everyone who may see issues; none when Seerr refuses.
    package func missingReports() async -> [SeerrMissingReportEntry] {
        guard SeerrAccount.shared.isConnected,
              let page = try? await SeerrClient.shared.send(.openIssues(take: 100), as: SeerrPage<SeerrIssue>.self) else { return [] }
        let shows = Set(page.results.compactMap { $0.media?.mediaType == "tv" ? $0.media?.tmdbId : nil })
        var details: [Int: SeerrTitleDetails] = [:]
        for tmdb in shows {
            details[tmdb] = try? await SeerrTitles.shared.details(tmdbID: tmdb, kind: .tv)
        }
        return SeerrMissingReportEntry.entries(from: page.results, details: details)
    }
}
