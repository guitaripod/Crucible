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

/// What the server really has decides what the Requests list says, over Seerr's counts and its reports nobody closed.
struct SeerrHoldingsTests {
    private static let show = SeerrHeldShow(tmdbID: 9, ratingKey: "77")

    private func missing(_ season: Int, _ episodes: [Int]) -> [MissingEpisode] {
        episodes.map { MissingEpisode(season: season, episode: $0, title: "E\($0)", airDate: "2026-12-27") }
    }

    private func holdings(_ owned: [Int: ClosedRange<Int>], missing lacking: [Int: [Int]] = [:], absent: [Int] = [], compared: Set<Int>) -> SeerrHoldings {
        SeerrHoldings(
            owned: owned.mapValues { Set($0) },
            gaps: ShowGaps(
                seasons: absent.map { MissingSeason(index: $0, title: "Season \($0)", catalogueKey: "c\($0)") },
                episodes: Dictionary(uniqueKeysWithValues: lacking.map { ($0.key, missing($0.key, $0.value)) }), compared: compared.union(absent)
            )
        )
    }

    private func request(_ seasons: [Int], media: Int, status: Int = 2) -> SeerrRequestEntry {
        let request = SeerrRequest(
            id: 1, status: status, type: "tv", media: SeerrMediaInfo(tmdbId: 9, mediaType: "tv", status: media, ratingKey: "77"),
            createdAt: "2026-12-01T08:00:00.000Z", seasons: seasons.map { SeerrRequestSeason(seasonNumber: $0, status: 2) }
        )
        return SeerrRequestEntry(request: request, title: "Lost", year: 2004, posterPath: nil, availability: SeerrRequests.availability(of: request), isMine: true)
    }

    private func reports(_ filed: [(season: Int, episode: Int)]) throws -> [SeerrMissingReportEntry] {
        let issues = try filed.enumerated().map { index, issue in
            try JSONDecoder().decode(SeerrIssue.self, from: Data("""
            {"id": \(index + 1), "issueType": 4, "problemSeason": \(issue.season), "problemEpisode": \(issue.episode),
             "createdAt": "2026-12-\(String(format: "%02d", index + 1))T08:00:00.000Z", "media": {"id": 5, "tmdbId": 9, "mediaType": "tv", "ratingKey": "77"}}
            """.utf8))
        }
        return SeerrMissingReportEntry.entries(from: issues, details: [:])
    }

    @Test func aFinaleSplitInTwoFilesIsAWholeSeasonWhateverSeerrCounts() {
        let entry = request([1, 6], media: 4)
        #expect(entry.availability == .partiallyAvailable)
        let checked = entry.checked(against: holdings([1: 1...24, 6: 1...18], compared: [1, 6]))
        #expect(checked.availability == .available)
        #expect(checked.lacking.isEmpty)
        #expect(checked.ratingKey == "77")
        #expect(checked.statusLines() == ["On Your Server · 2 seasons"])
    }

    @Test func aPartialRequestNamesWhatItLacks() {
        let checked = request([1, 2, 3], media: 5).checked(against: holdings([1: 1...11, 2: 1...5], missing: [1: [12], 2: [6, 7]], absent: [3], compared: [1, 2]))
        #expect(checked.availability == .partiallyAvailable)
        #expect(checked.statusLines() == ["Partly on Your Server · Seasons 1–3", "Missing from the server: Season 1 · Episode 12, Season 2 · 2 episodes, Season 3."])
    }

    @Test func aSeasonNoneOfWhichArrivedIsNotPartlyThereBecauseAnotherSeasonIs() {
        let checked = request([2], media: 4).checked(against: holdings([1: 1...8], absent: [2], compared: [1]))
        #expect(checked.availability == .approved)
        #expect(checked.ratingKey == nil)
    }

    @Test func seerrsWordStandsWhereTheCatalogueCannotTell() {
        let entry = request([1, 2], media: 4)
        let checked = entry.checked(against: holdings([1: 1...8, 2: 1...3], compared: [1]))
        #expect(checked.availability == .partiallyAvailable)
        #expect(checked.lacking.isEmpty)
        #expect(request([1], media: 4, status: 3).heldShow == nil, "a declined request is not looked up")
    }

    @Test func aReportListsOnlyTheEpisodesStillMissing() throws {
        let report = try #require(try reports([(1, 7), (1, 9), (1, 10), (1, 11), (1, 12)]).first)
        #expect(report.detail == "Season 1 · 5 episodes")
        let checked = try #require(report.checked(against: holdings([1: 1...11], missing: [1: [12]], compared: [1])))
        #expect(checked.detail == "Season 1 · Episode 12")
        #expect(checked.reportedAt == SeerrDate.parse("2026-12-05T08:00:00.000Z"), "dated by the report of what is still missing")
        #expect(report.checked(against: holdings([1: 1...12], compared: [1])) == nil)
        #expect(report.checked(against: holdings([1: 1...12], compared: [])) == nil, "the server having each named episode is enough")
        #expect(report.checked(against: holdings([1: 1...11], compared: []))?.episodes == [12])
    }

    @Test func aReportOfAWholeSeasonCountsWhatItLacksAndGoesOnceItIsThere() throws {
        let report = try #require(try reports([(1, 0)]).first)
        #expect(report.checked(against: holdings([1: 1...1], missing: [1: [2, 3, 4]], compared: [1]))?.detail == "Season 1 · 3 episodes")
        #expect(report.checked(against: holdings([1: 1...1], compared: []))?.detail == "Season 1")
        #expect(report.checked(against: holdings([1: 1...4], compared: [1])) == nil)
    }

    @Test func theListSaysItIsCheckingAndHoldsReportsBackUntilTheServerAnswers() throws {
        var board = SeerrRequestBoard(entries: [request([1], media: 4)], reports: try reports([(1, 7)]))
        #expect(board.isChecking)
        #expect(board.entries[0].statusLines() == ["Checking… · Season 1"])
        #expect(board.reports.isEmpty)
        var silent = board
        silent.settle(Self.show, with: nil)
        #expect(!silent.isChecking)
        #expect(silent.entries[0].availability == .partiallyAvailable && silent.reports.count == 1, "Seerr's word stands when Plex does not answer")
        board.settle(Self.show, with: holdings([1: 1...8], compared: [1]))
        #expect(board.entries[0].availability == .available && board.reports.isEmpty)
        board.settle(Self.show, with: nil)
        #expect(board.entries[0].availability == .available, "a later silence keeps the last answer")
    }

    @Test func theRequestSheetsSeasonsFollowTheServer() {
        let details = SeerrFixtures.details(#"""
        {"id":9,"name":"Lost","seasons":[{"seasonNumber":1},{"seasonNumber":2}],
         "mediaInfo":{"id":5,"status":4,"ratingKey":"77","seasons":[{"seasonNumber":1,"status":5},{"seasonNumber":2,"status":4}]}}
        """#)
        let state = SeerrTitleState(details: details, kind: .tv, viewerID: 1)
        let whole = state.checked(against: holdings([1: 1...8, 2: 1...18], compared: [1, 2]))
        #expect(whole.availability == .available)
        #expect(!whole.offersReport(missing: [], permissions: [.admin]))
        let lacking = state.checked(against: holdings([1: 1...7, 2: 1...18], missing: [1: [8]], compared: [1, 2]))
        #expect(lacking.availability == .partiallyAvailable)
        #expect(lacking.partlyAvailableSeasons == [1])
    }

    @Test func theSameReportIsNotFiledTwiceInADay() throws {
        let issue = try JSONDecoder().decode(SeerrIssue.self, from: Data("""
        {"id": 1, "issueType": 4, "problemSeason": 1, "problemEpisode": 10, "createdAt": "2026-12-13T07:41:56.000Z", "media": {"id": 5, "tmdbId": 9, "mediaType": "tv"}}
        """.utf8))
        let filed = try #require(SeerrDate.parse("2026-12-13T07:41:56.000Z"))
        let same = SeerrMissingReport(season: 1, episode: 10, message: "")
        #expect(issue.alreadySays(same, about: 5, now: filed.addingTimeInterval(600)))
        #expect(!issue.alreadySays(same, about: 5, now: filed.addingTimeInterval(2 * 86_400)))
        #expect(!issue.alreadySays(same, about: 6, now: filed.addingTimeInterval(600)))
        #expect(!issue.alreadySays(SeerrMissingReport(season: 1, episode: 11, message: ""), about: 5, now: filed.addingTimeInterval(600)))
    }
}
