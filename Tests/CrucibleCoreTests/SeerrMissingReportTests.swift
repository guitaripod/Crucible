import Foundation
import Testing
@testable import CrucibleCore

struct SeerrMissingReportTests {
    private func issue(_ id: Int, season: Int, episode: Int, tmdb: Int = 312359, type: Int = SeerrIssueKind.other, mediaType: String = "tv") throws -> SeerrIssue {
        let json = """
        {"id": \(id), "issueType": \(type), "problemSeason": \(season), "problemEpisode": \(episode), "media": {"tmdbId": \(tmdb), "mediaType": "\(mediaType)", "ratingKey": "77"}}
        """
        return try JSONDecoder().decode(SeerrIssue.self, from: Data(json.utf8))
    }

    @Test func groupsIssuesBySeasonAndKeepsOnlyMissingEpisodesOfShows() throws {
        let issues = [
            try issue(3, season: 1, episode: 10), try issue(2, season: 1, episode: 10), try issue(1, season: 1, episode: 11),
            try issue(4, season: 2, episode: 0), try issue(5, season: 1, episode: 3, type: 1), try issue(6, season: 1, episode: 1, mediaType: "movie"),
        ]
        let entries = SeerrMissingReportEntry.entries(from: issues, details: [:])
        #expect(entries.map(\.id) == ["312359.1", "312359.2"])
        #expect(entries[0].episodes == [10, 11])
        #expect(entries[0].ratingKey == "77")
        #expect(entries[1].episodes.isEmpty)
    }

    @Test func namesOneEpisodeOrCountsSeveral() throws {
        let one = SeerrMissingReportEntry.entries(from: [try issue(1, season: 1, episode: 10)], details: [:])[0]
        #expect(one.detail == "Season 1 · Episode 10")
        let many = SeerrMissingReportEntry.entries(from: [try issue(1, season: 1, episode: 10), try issue(2, season: 1, episode: 11)], details: [:])[0]
        #expect(many.detail == "Season 1 · 2 episodes")
    }

    @Test func listsOpenIssuesNewestFirst() {
        let url = SeerrEndpoint.openIssues(take: 100).url(base: URL(string: "https://seerr.example")!)
        #expect(url?.absoluteString.contains("/api/v1/issue?take=100&skip=0&filter=open&sort=added") == true)
    }
}

struct SeerrFetchWatchTests {
    private func issue(_ id: Int, created: String) throws -> SeerrIssue {
        let json = """
        {"id": \(id), "issueType": 4, "problemSeason": 1, "problemEpisode": 10, "createdAt": "\(created)", "media": {"tmdbId": 9, "mediaType": "tv"}}
        """
        return try JSONDecoder().decode(SeerrIssue.self, from: Data(json.utf8))
    }

    @Test func aReportWarnsAnHourAfterItsFirstIssue() throws {
        let entry = SeerrMissingReportEntry.entries(from: [try issue(2, created: "2026-12-13T09:30:00.000Z"), try issue(1, created: "2026-12-13T08:00:00.000Z")], details: [:])[0]
        let first = SeerrDate.parse("2026-12-13T08:00:00.000Z")!
        #expect(entry.reportedAt == first)
        #expect(entry.unfetchedSince(now: first.addingTimeInterval(1800)) == nil)
        #expect(entry.unfetchedSince(now: first.addingTimeInterval(3600)) == first)
    }
}
