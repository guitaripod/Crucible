import Foundation
import Testing
@testable import CrucibleWeb

@Suite struct WebUpcomingTests {
    private static let now = ISO8601DateFormatter().date(from: "2026-12-13T18:00:00Z")!

    @Test func readsTheWaitFromYtDlpsWords() {
        #expect(YtDlpError.untilStart(in: "This live event will begin in 7 minutes.") == 420)
        #expect(YtDlpError.untilStart(in: "This live event will begin in 2 hours and 5 minutes.") == 7_500)
        #expect(YtDlpError.untilStart(in: "Premieres in 1 day") == 86_400)
        #expect(YtDlpError.untilStart(in: "This live event will begin soon.") == nil)
        #expect(YtDlpError.untilStart(in: "Scheduled for 2026-12-15") == nil)
    }

    @Test func classifiesAScheduledBroadcastAsUpcoming() {
        let message = "ERROR: [youtube] abc123XYZ_0: This live event will begin in 7 minutes."
        #expect(YtDlpError(standardError: message) == .upcoming(startsIn: 420))
        #expect(YtDlpError(standardError: "ERROR: [youtube] abc: Premieres in 3 hours") == .upcoming(startsIn: 10_800))
        #expect(YtDlpError(standardError: "ERROR: [youtube] abc: Video unavailable") == .unavailable("Video unavailable"))
    }

    @Test func asksAgainOnTheScheduleTheStartSetsAndPollsWhileDue() {
        let far = Self.now.addingTimeInterval(3 * 3600)
        #expect(WebUpcoming.recheckInterval(startsAt: far, now: Self.now) == WebUpcoming.farInterval)
        let soon = Self.now.addingTimeInterval(120)
        #expect(WebUpcoming.recheckInterval(startsAt: soon, now: Self.now) == 125)
        let overdue = Self.now.addingTimeInterval(-30)
        #expect(WebUpcoming.recheckInterval(startsAt: overdue, now: Self.now) == WebUpcoming.dueInterval)
        #expect(WebUpcoming.recheckInterval(startsAt: nil, now: Self.now) == WebUpcoming.unknownInterval)
    }

    @Test func aScheduledVideoCarriesItsStartIntoTheEntry() throws {
        let json = """
        {"id":"abc123XYZ_0","title":"Launch","webpage_url":"https://www.youtube.com/watch?v=abc123XYZ_0","extractor_key":"Youtube",
         "live_status":"is_upcoming","release_timestamp":1789500000,"formats":[]}
        """
        let video = try JSONDecoder().decode(WebVideo.self, from: Data(json.utf8))
        #expect(video.liveStatus == .upcoming)
        #expect(video.scheduledStart == Date(timeIntervalSince1970: 1_789_500_000))
        #expect(video.published == nil)
        #expect(WebEntry(video).startsAt == video.scheduledStart)
    }
}
