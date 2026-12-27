import Foundation
import MidgarCore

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

extension SeerrIssue {
    /// How long a report stands before the same one may be filed again as a reminder.
    static let repeatAfter: TimeInterval = 86_400

    /// Whether this open issue already says what `report` would about the title Seerr knows as `mediaID`.
    func alreadySays(_ report: SeerrMissingReport, about mediaID: Int, now: Date) -> Bool {
        guard issueType == SeerrIssueKind.other, media?.id == mediaID, problemSeason == report.season, (problemEpisode ?? 0) == report.episode,
              let filed = createdAt.flatMap(SeerrDate.parse) else { return false }
        return now.timeIntervalSince(filed) < Self.repeatAfter
    }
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
    /// When what is still missing was first reported.
    package let reportedAt: Date?
    /// The issues the entry stands for, each with the episode it names, 0 for the season as a whole.
    let filings: [Filing]
    /// The download bringing what was reported, while one runs.
    package private(set) var arriving: SeerrAvailability?

    struct Filing: Equatable, Sendable {
        let episode: Int
        let at: Date?
    }

    package var heldShow: SeerrHeldShow? {
        ratingKey.map { SeerrHeldShow(tmdbID: tmdbID, ratingKey: $0) }
    }

    /// The report by what the server really has: nil once everything reported has arrived, else only the episodes still
    /// missing. A report of the whole season names every aired episode it lacks.
    package func checked(against holdings: SeerrHoldings) -> SeerrMissingReportEntry? {
        let open: [Int]
        switch holdings.standing(ofSeason: season) {
        case .whole: return nil
        case .partial(let missing):
            let numbers = missing.map(\.episode)
            open = filings.contains { $0.episode == 0 } ? numbers : numbers.filter(episodes.contains)
        case .absent: return self
        case .unknown:
            open = episodes.filter { !holdings.has(season: season, episode: $0) }
            if filings.contains(where: { $0.episode == 0 }) { return keeping(open) }
        }
        return open.isEmpty ? nil : keeping(open)
    }

    /// The report of `episodes` alone, dated by the issues that name them.
    private func keeping(_ episodes: [Int]) -> SeerrMissingReportEntry {
        let kept = filings.filter { $0.episode == 0 || episodes.contains($0.episode) }
        return SeerrMissingReportEntry(
            tmdbID: tmdbID, season: season, episodes: episodes, title: title, year: year, posterPath: posterPath, ratingKey: ratingKey,
            reportedAt: kept.compactMap(\.at).min(), filings: kept
        )
    }

    /// The report with the download that brings its season, as the torrent client says now.
    @MainActor
    package func fused(with arrivals: SeerrArrivals = .shared) -> SeerrMissingReportEntry {
        var copy = self
        copy.arriving = arrivals.underWay(tmdbID: tmdbID, title: title, year: year, seasons: [season])
        return copy
    }

    /// The lines under the title: what was reported, then how its download moves or that nothing fetches it.
    package func statusLines(now: Date = Date()) -> [String] {
        [
            SeerrCopy.reportedMissing + " · " + detail,
            arriving.map { SeerrCopy.arriving($0, now: now) } ?? unfetchedSince(now: now).map { SeerrCopy.notFetched(since: $0, now: now) },
        ].compactMap { $0 }
    }

    package var id: String { "\(tmdbID).\(season)" }

    /// When to warn that nothing is fetching what was reported: an hour after the report, while it stays open.
    package func unfetchedSince(now: Date = Date()) -> Date? {
        guard arriving == nil, let reportedAt, now.timeIntervalSince(reportedAt) >= SeerrFetchWatch.grace else { return nil }
        return reportedAt
    }

    /// "Season 1 · Episode 10" or "Season 1 · 3 episodes", or the season alone when no episode was named.
    package var detail: String {
        SeerrCopy.missing(season: season, episodes: episodes)
    }

    /// The open issues for missing episodes grouped by show and season, newest first, with the titles `details` names.
    package static func entries(from issues: [SeerrIssue], details: [Int: SeerrTitleDetails]) -> [SeerrMissingReportEntry] {
        var order: [String] = []
        var grouped: [String: (tmdb: Int, season: Int, filings: [Filing], ratingKey: String?)] = [:]
        for issue in issues where issue.issueType == SeerrIssueKind.other {
            guard let season = issue.problemSeason, season > 0, let media = issue.media, media.mediaType == "tv", let tmdb = media.tmdbId else { continue }
            let key = "\(tmdb).\(season)"
            if grouped[key] == nil {
                order.append(key)
                grouped[key] = (tmdb, season, [], media.ratingKey)
            }
            grouped[key]?.filings.append(Filing(episode: issue.problemEpisode ?? 0, at: issue.createdAt.flatMap(SeerrDate.parse)))
        }
        return order.compactMap { key in
            guard let group = grouped[key] else { return nil }
            let found = details[group.tmdb]
            return SeerrMissingReportEntry(
                tmdbID: group.tmdb, season: group.season, episodes: Set(group.filings.map(\.episode)).subtracting([0]).sorted(),
                title: found?.displayTitle ?? String(localized: "Untitled", comment: "A Seerr request whose title could not be loaded"),
                year: found?.year, posterPath: found?.posterPath, ratingKey: group.ratingKey,
                reportedAt: group.filings.compactMap(\.at).min(), filings: group.filings
            )
        }
    }
}

extension SeerrRequests {
    /// The seasons reported missing that are still open, the viewer's own or everyone's; none when Seerr refuses.
    package func missingReports(scope: Scope) async -> [SeerrMissingReportEntry] {
        guard SeerrAccount.shared.isConnected else { return [] }
        let page: SeerrPage<SeerrIssue>
        do {
            page = try await SeerrClient.shared.send(.openIssues(take: 100), as: SeerrPage<SeerrIssue>.self)
        } catch {
            MidgarLog.notice("Seerr reports not read: \(error.localizedDescription)", category: .seerr)
            return []
        }
        let viewer = SeerrAccount.shared.connection?.user?.id
        let issues = page.results.filter { scope == .everyone || $0.createdBy == nil || $0.createdBy?.id == viewer }
        let lookups = Set(issues.compactMap { $0.media?.mediaType == "tv" ? $0.media?.tmdbId : nil }).map { tmdb in
            (tmdb, Task { try? await SeerrTitles.shared.details(tmdbID: tmdb, kind: .tv) })
        }
        var details: [Int: SeerrTitleDetails] = [:]
        for (tmdb, lookup) in lookups { details[tmdb] = await lookup.value }
        return SeerrMissingReportEntry.entries(from: issues, details: details)
    }
}
