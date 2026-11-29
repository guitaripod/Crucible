import Foundation
import Testing
@testable import CrucibleWeb

@Suite struct YouTubeWatchTests {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ seconds: TimeInterval) -> Date { Self.start.addingTimeInterval(seconds) }

    private func player(loggedOut: Bool = false, tracking: Bool = true, schedule: Bool = true) throws -> Data {
        var tracked: [String: Any] = [
            "videostatsPlaybackUrl": ["baseUrl": "https://s.youtube.com/api/stats/playback?cl=1&docid=abc&ei=e%2Bi&ns=yt&plid=p&el=detailpage&len=742&of=o-f&vm=a%2Bb_c"],
            "videostatsWatchtimeUrl": ["baseUrl": "https://s.youtube.com/api/stats/watchtime?cl=1&docid=abc&ei=e%2Bi&ns=yt&plid=p&el=detailpage&len=742&of=o-f&vm=a%2Bb_c"],
        ]
        if schedule {
            tracked["videostatsScheduledFlushWalltimeSeconds"] = [5, 15]
            tracked["videostatsDefaultFlushIntervalSeconds"] = 25
        }
        var root: [String: Any] = ["responseContext": ["mainAppWebResponseContext": ["loggedOut": loggedOut]]]
        if tracking { root["playbackTracking"] = tracked }
        return try JSONSerialization.data(withJSONObject: root)
    }

    private func query(_ url: URL) -> [String: String] {
        Dictionary(URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQueryItems?.map { ($0.name, $0.value ?? "") } ?? [],
                   uniquingKeysWith: { first, _ in first })
    }

    @Test func readsTheAddressesAndScheduleOfAPlayerAnswer() throws {
        let tracking = try YouTubeWatchTracking(player: player())
        #expect(tracking.playback.path == "/api/stats/playback")
        #expect(tracking.watchtime.path == "/api/stats/watchtime")
        #expect(tracking.schedule == .init(times: [5, 15], interval: 25))
        #expect(try YouTubeWatchTracking(player: player(schedule: false)).schedule == .standard)
    }

    @Test func refusesASignedOutAccountAndAVideoWithoutTracking() throws {
        #expect(throws: YouTubeError.signedOut) { try YouTubeWatchTracking(player: player(loggedOut: true, tracking: false)) }
        #expect(throws: YouTubeError.unavailable) { try YouTubeWatchTracking(player: player(tracking: false)) }
        #expect(throws: YouTubeError.unreadable) { try YouTubeWatchTracking(player: Data("[]".utf8)) }
    }

    @Test func putsAPlaybackReportIntoTheAddressAndKeepsTheRest() throws {
        let tracking = try YouTubeWatchTracking(player: player())
        let items = query(tracking.url(for: .playback(at: 12.5), cpn: "abcdefghijklmnop"))
        #expect(items["ver"] == "2")
        #expect(items["cpn"] == "abcdefghijklmnop")
        #expect(items["cmt"] == "12.500")
        #expect(items["el"] == "detailpage")
        #expect(items["st"] == nil)
        #expect(items["docid"] == "abc")
        #expect(items["ei"] == "e%2Bi")
        #expect(items["vm"] == "a%2Bb_c")
        #expect(items["len"] == "742")
    }

    @Test func putsTheStretchesWatchedIntoAWatchtimeReport() throws {
        let tracking = try YouTubeWatchTracking(player: player())
        let url = tracking.url(for: .watchtime(spans: [.init(start: 0, end: 30.25), .init(start: 120, end: 180)], at: 180), cpn: "abcdefghijklmnop")
        let items = query(url)
        #expect(url.path == "/api/stats/watchtime")
        #expect(items["cmt"] == "180.000")
        #expect(items["st"] == "0.000,120.000")
        #expect(items["et"] == "30.250,180.000")
        #expect(items["el"] == "detailpage")
        #expect(items.keys.filter { $0 == "st" }.count == 1)
    }

    @Test func staysSilentUntilTenSecondsOfWatchingAndThenStartsTheHistory() {
        var session = YouTubeWatchSession(startingAt: 0, now: Self.start, cpn: "n")
        for second in 1...4 { session.observe(position: Double(second)) }
        #expect(session.pings(now: at(4), closing: false).isEmpty)
        for second in 5...10 { session.observe(position: Double(second)) }
        let first = session.pings(now: at(10), closing: false)
        #expect(first == [.playback(at: 0), .watchtime(spans: [.init(start: 0, end: 10)], at: 10)])
    }

    @Test func reportsOnThePlayersScheduleAndNotOftener() {
        var session = YouTubeWatchSession(startingAt: 0, now: Self.start, cpn: "n")
        var reported: [Double] = []
        for second in 1...200 {
            session.observe(position: Double(second))
            for ping in session.pings(now: at(Double(second)), closing: false) {
                if case .watchtime(_, let position) = ping { reported.append(position) }
            }
        }
        #expect(reported == [10, 20, 30, 70, 110, 150, 190])
    }

    @Test func sayNothingWhileThePlayheadStandsStill() {
        var session = YouTubeWatchSession(startingAt: 300, now: Self.start, cpn: "n")
        session.observe(position: 300)
        #expect(session.pings(now: at(30), closing: false).isEmpty)
        #expect(session.pings(now: at(30), closing: true).isEmpty)
    }

    @Test func aSeekBeginsAStretchOfItsOwn() {
        var session = YouTubeWatchSession(startingAt: 0, now: Self.start, cpn: "n")
        for second in 1...10 { session.observe(position: Double(second)) }
        session.observe(position: 500)
        for second in 1...5 { session.observe(position: 500 + Double(second)) }
        let report = session.pings(now: at(15), closing: true)
        #expect(report == [.playback(at: 0), .watchtime(spans: [.init(start: 0, end: 10), .init(start: 500, end: 505)], at: 505)])
    }

    @Test func aVideoOpenedByMistakeIsNotReported() {
        var session = YouTubeWatchSession(startingAt: 0, now: Self.start, cpn: "n")
        for second in 1...4 { session.observe(position: Double(second)) }
        #expect(session.pings(now: at(4), closing: true).isEmpty)
    }

    @Test func leavingSendsWhatIsLeftEvenOffTheSchedule() {
        var session = YouTubeWatchSession(startingAt: 0, now: Self.start, cpn: "n")
        for second in 1...12 { session.observe(position: Double(second)) }
        _ = session.pings(now: at(12), closing: false)
        for second in 13...20 { session.observe(position: Double(second)) }
        #expect(session.pings(now: at(19), closing: false).isEmpty)
        #expect(session.pings(now: at(20), closing: true) == [.watchtime(spans: [.init(start: 12, end: 20)], at: 20)])
    }

    @Test func aFinishedVideoIsReportedWatchedToJustBeforeItsEnd() {
        var session = YouTubeWatchSession(startingAt: 0, now: Self.start, cpn: "n")
        for second in stride(from: 0, through: 790, by: 1) { session.observe(position: Double(second)) }
        let report = session.pings(now: at(790), closing: true, endsAt: YouTubeWatchSession.endPosition(duration: 811.97))
        #expect(report.last == .watchtime(spans: [.init(start: 0, end: 811)], at: 811))
    }

    @Test func aShortFinishedBeforeTheFirstReportIsStillReported() {
        var session = YouTubeWatchSession(startingAt: 0, now: Self.start, cpn: "n")
        for second in 1...7 { session.observe(position: Double(second)) }
        #expect(!session.pings(now: at(7), closing: true, endsAt: 8).isEmpty)
    }

    @Test func aClipTakenAsWatchedReportsItsWholeLength() {
        let completed = YouTubeWatchSession.completed(duration: 31.2, cpn: "n")
        #expect(completed.pings == [.playback(at: 0), .watchtime(spans: [.init(start: 0, end: 30)], at: 30)])
        #expect(YouTubeWatchSession.makeNonce().count == 16)
    }

    @Test func keepsViewingsOnDiskUntilTheyAreSentAndLetsOldOnesGo() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-outbox-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("outbox.json")
        let outbox = YouTubeWatchOutbox(file: file, now: Self.start)
        let fresh = YouTubeWatchBatch(id: "fresh", videoID: "a", cpn: "n", pings: [.playback(at: 0)], queuedAt: Self.start)
        let stale = YouTubeWatchBatch(id: "stale", videoID: "b", cpn: "n", pings: [.playback(at: 0)], queuedAt: Self.start.addingTimeInterval(-8 * 86_400))
        outbox.add(fresh)
        outbox.add(stale)
        outbox.add(YouTubeWatchBatch(id: "fresh", videoID: "a", cpn: "n", pings: [.playback(at: 0), .watchtime(spans: [.init(start: 0, end: 9)], at: 9)], queuedAt: Self.start))
        #expect(outbox.batches.map(\.id) == ["stale", "fresh"])
        let reopened = YouTubeWatchOutbox(file: file, now: Self.start)
        #expect(reopened.batches.map(\.id) == ["fresh"])
        #expect(reopened.batches[0].pings.count == 2)
        reopened.remove("fresh")
        #expect(YouTubeWatchOutbox(file: file, now: Self.start).batches.isEmpty)
    }
}
