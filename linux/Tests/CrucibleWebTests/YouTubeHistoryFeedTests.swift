import Foundation
import Testing
@testable import CrucibleWeb

@Suite struct YouTubeHistoryFeedTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private static let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 15))!

    private func date(_ month: Int, _ day: Int, _ hour: Int = 12, year: Int = 2026) -> Date {
        Self.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func lockup(_ id: String, _ title: String = "Title", channel: String = "Channel", percent: Int = 40, length: String = "10:00") -> [String: Any] {
        ["lockupViewModel": [
            "contentId": id, "contentType": "LOCKUP_CONTENT_TYPE_VIDEO",
            "contentImage": ["thumbnailViewModel": ["overlays": [["thumbnailBottomOverlayViewModel": [
                "progressBar": ["thumbnailOverlayProgressBarViewModel": ["startPercent": percent]],
                "badges": [["thumbnailBadgeViewModel": ["text": length, "animatedText": "Now playing"]]],
            ]]]]],
            "metadata": ["lockupMetadataViewModel": ["title": ["content": title],
                                                     "metadata": ["contentMetadataViewModel": ["metadataRows": [["metadataParts": [["text": ["content": channel]]]]]]]]],
        ] as [String: Any]]
    }

    private func section(_ title: String, simple: Bool = false, _ contents: [[String: Any]]) -> [String: Any] {
        ["itemSectionRenderer": ["header": ["itemSectionHeaderRenderer": ["title": simple ? ["simpleText": title] : ["runs": [["text": title]]]]], "contents": contents]]
    }

    private func page(_ sections: [[String: Any]], next: String? = nil, loggedOut: Bool = false) throws -> Data {
        var list = sections
        if let next {
            list.append(["continuationItemRenderer": ["continuationEndpoint": ["continuationCommand": ["token": next]]]])
        }
        let root: [String: Any] = ["responseContext": ["mainAppWebResponseContext": ["loggedOut": loggedOut]],
                                   "contents": ["twoColumnBrowseResultsRenderer": ["tabs": [["tabRenderer": ["content": ["sectionListRenderer": ["contents": list]]]]]]]]
        return try JSONSerialization.data(withJSONObject: root)
    }

    @Test func readsTheVideosInOrderWithTheirDayProgressAndLength() throws {
        let shelf: [String: Any] = ["reelShelfRenderer": ["items": [["shortsLockupViewModel": ["onTap": ["innertubeCommand": ["reelWatchEndpoint": ["videoId": "short"]]]]]]]]
        let feed = try YouTubeHistoryFeed(data: page([
            section("Today", [lockup("a", "First", channel: "Chan A", percent: 61, length: "24:45"), shelf, lockup("b", "Second", percent: 100, length: "1:36:36")]),
            section("Friday", simple: true, [lockup("c", percent: 10)]),
        ], next: "NEXT"))
        #expect(feed.items.map(\.id) == ["a", "b", "c"])
        #expect(feed.items.map(\.day) == ["Today", "Today", "Friday"])
        #expect(feed.items.map(\.percent) == [61, 100, 10])
        #expect(feed.items.map(\.duration) == [1485, 5796, 600])
        #expect(feed.items[0].title == "First")
        #expect(feed.items[0].channel == "Chan A")
        #expect(feed.continuation == "NEXT")
        #expect(try YouTubeHistoryFeed(data: page([section("Today", [lockup("a")])])).continuation == nil)
    }

    @Test func refusesASignedOutAccount() throws {
        #expect(throws: YouTubeError.signedOut) { try YouTubeHistoryFeed(data: page([], loggedOut: true)) }
        #expect(throws: YouTubeError.unreadable) { try YouTubeHistoryFeed(data: Data("[]".utf8)) }
    }

    @Test func namesTheDayOfASectionTitle() {
        func day(_ title: String) -> Date? { YouTubeHistoryFeed.day(of: title, now: Self.now, calendar: Self.calendar) }
        #expect(day("Today") == date(11, 29, 0))
        #expect(day("Yesterday") == date(11, 28, 0))
        #expect(day("Friday") == date(11, 27, 0))
        #expect(day("Sunday") == date(11, 22, 0))
        #expect(day("Nov 20") == date(11, 20, 0))
        #expect(day("Dec 3") == date(12, 3, 0, year: 2025))
        #expect(day("Mar 5, 2024") == date(3, 5, 0, year: 2024))
        #expect(day("Earlier") == nil)
    }

    @Test func spreadsTheVideosOfADayBetweenWhatIsKnownOfThem() throws {
        let feed = try YouTubeHistoryFeed(data: page([
            section("Today", [lockup("a"), lockup("b"), lockup("c"), lockup("d")]),
            section("Yesterday", [lockup("e"), lockup("f")]),
        ]))
        let known = date(11, 29, 9)
        let watches = feed.watches(now: Self.now, calendar: Self.calendar) { $0 == "c" ? known : nil }
        let times = watches.map(\.watchedAt)
        #expect(times[2] == known)
        #expect(times[0] > times[1] && times[1] > times[2] && times[2] > times[3])
        #expect(times[0] <= Self.now && times[3] >= date(11, 29, 0))
        #expect(times[4] > times[5] && times[4] <= date(11, 28, 23) .addingTimeInterval(3599) && times[5] >= date(11, 28, 0))
        #expect(times[3] > times[4])
    }

    @Test func dropsAKnownTimeThatBreaksTheOrderTheSiteListsThem() throws {
        let feed = try YouTubeHistoryFeed(data: page([section("Today", [lockup("a"), lockup("b")])]))
        let early = date(11, 29, 2)
        let late = date(11, 29, 11)
        let watches = feed.watches(now: Self.now, calendar: Self.calendar) { $0 == "a" ? early : ($0 == "b" ? late : nil) }
        #expect(watches[0].watchedAt == early)
        #expect(watches[1].watchedAt < early)
    }

    @Test func buildsTheEntryOfAVideo() throws {
        let feed = try YouTubeHistoryFeed(data: page([section("Today", [lockup("abc", "A Title", channel: "Chan", length: "2:05")])]))
        let watch = try #require(feed.watches(now: Self.now, calendar: Self.calendar).first)
        #expect(watch.entry.url == "https://www.youtube.com/watch?v=abc")
        #expect(watch.entry.title == "A Title")
        #expect(watch.entry.channel == "Chan")
        #expect(watch.entry.duration == 125)
        #expect(watch.entry.thumbnailCandidates.first?.contains("/vi/abc/") == true)
    }
}

@Suite struct WebAccountMergeTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int = 12) -> Date {
        Self.calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour))!
    }

    private func library() -> WebLibrary {
        WebLibrary(file: FileManager.default.temporaryDirectory.appendingPathComponent("crucible-merge-\(UUID().uuidString)/library.json"))
    }

    private func entry(_ id: String, duration: Double? = 1000) -> WebEntry {
        WebEntry(id: id, url: "https://www.youtube.com/watch?v=\(id)", title: id, duration: duration)
    }

    private func account(_ id: String, _ percent: Double, _ at: Date, duration: Double? = 1000) -> YouTubeAccountWatch {
        YouTubeAccountWatch(entry: entry(id, duration: duration), percent: percent, watchedAt: at)
    }

    @Test func bringsInAVideoWatchedElsewhereWithHowFarItGot() {
        let library = library()
        #expect(library.mergeAccountWatches([account("a", 61, date(29, 10))], calendar: Self.calendar))
        let watch = library.watch(of: "a")
        #expect(watch?.position == 610)
        #expect(watch?.isFinished == false)
        #expect(library.continueWatching(asOf: date(30)).map(\.entry.id) == ["a"])
        #expect(library.resumePosition(of: "a") == 610)
    }

    @Test func countsALittleAsBegunAndANearEndAsFinishedAndLeavesWatchLater() {
        let library = library()
        library.saveForLater(entry("done"))
        library.mergeAccountWatches([account("begun", 10, date(29)), account("done", 100, date(29))], calendar: Self.calendar)
        #expect(library.watch(of: "begun")?.position == 0)
        #expect(library.watch(of: "begun")?.isFinished == false)
        #expect(library.watch(of: "done")?.isFinished == true)
        #expect(library.watchLater.isEmpty)
    }

    @Test func movesAWatchOnWhenTheAccountIsFurtherOrLaterAndOtherwiseLeavesIt() {
        let library = library()
        library.record(entry("a"), position: 200, duration: 1000, at: date(29, 9))
        library.record(entry("b"), position: 800, duration: 1000, at: date(29, 9))
        library.record(entry("c"), position: 100, duration: 1000, at: date(28, 9))
        let changed = library.mergeAccountWatches([account("a", 70, date(29, 11)), account("b", 30, date(29, 11)), account("c", 50, date(29, 8))], calendar: Self.calendar)
        #expect(changed)
        #expect(library.watch(of: "a")?.position == 700)
        #expect(library.watch(of: "b")?.position == 800)
        #expect(library.watch(of: "c")?.position == 500)
        #expect(library.watch(of: "c")?.watchedAt == date(29, 8))
    }

    @Test func aSecondReadingOfTheSameThingChangesNothing() {
        let library = library()
        let items = [account("a", 61, date(29, 10)), account("b", 100, date(29, 9))]
        #expect(library.mergeAccountWatches(items, calendar: Self.calendar))
        #expect(!library.mergeAccountWatches(items, calendar: Self.calendar))
    }

    @Test func keepsOutWhatWasTakenOutByHandUntilItIsWatchedOnALaterDay() {
        let library = library()
        library.record(entry("a"), position: 600, duration: 1000, at: Date())
        library.removeFromHistory("a")
        let today = Self.calendar.startOfDay(for: Date()).addingTimeInterval(3600)
        #expect(!library.mergeAccountWatches([account("a", 100, today)], calendar: Self.calendar))
        #expect(library.watch(of: "a") == nil)
        let later = today.addingTimeInterval(2 * 86_400)
        #expect(library.mergeAccountWatches([account("a", 100, later)], calendar: Self.calendar))
        #expect(library.watch(of: "a")?.isFinished == true)
    }

    @Test func anUndoneClearLetsTheVideoBackIn() {
        let library = library()
        library.record(entry("a"), position: 600, duration: 1000, at: Date())
        let removed = library.removeFromHistory { _ in true }
        library.restoreToHistory(removed)
        library.record(entry("b"), position: 600, duration: 1000, at: Date())
        #expect(library.history.count == 2)
    }

    @Test func aClearedHistoryBringsNothingBackFromBeforeIt() {
        let library = library()
        library.record(entry("a"), position: 600, duration: 1000, at: Date())
        library.clearHistory()
        let today = Self.calendar.startOfDay(for: Date()).addingTimeInterval(3600)
        #expect(!library.mergeAccountWatches([account("a", 100, today), account("z", 50, today)], calendar: Self.calendar))
        #expect(library.history.isEmpty)
        let later = today.addingTimeInterval(2 * 86_400)
        #expect(library.mergeAccountWatches([account("z", 50, later)], calendar: Self.calendar))
    }

    @Test func keepsTheTombstonesAcrossRestarts() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-merge-\(UUID().uuidString)/library.json")
        let library = WebLibrary(file: file)
        library.record(entry("a"), position: 600, duration: 1000, at: Date())
        library.removeFromHistory("a")
        library.flush()
        let reopened = WebLibrary(file: file)
        let today = Self.calendar.startOfDay(for: Date()).addingTimeInterval(3600)
        #expect(!reopened.mergeAccountWatches([account("a", 100, today)], calendar: Self.calendar))
    }
}

@Suite struct YouTubeWatchPauseTests {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func aPauseSendsWhereTheViewerStoppedOnceTheVideoHasBeenReportedAndNotSooner() {
        var session = YouTubeWatchSession(startingAt: 0, now: Self.start, cpn: "n")
        for second in 1...6 { session.observe(position: Double(second)) }
        #expect(session.pings(now: Self.start.addingTimeInterval(6), closing: false, pausing: true).isEmpty)
        for second in 7...12 { session.observe(position: Double(second)) }
        _ = session.pings(now: Self.start.addingTimeInterval(12), closing: false)
        for second in 13...14 { session.observe(position: Double(second)) }
        #expect(session.pings(now: Self.start.addingTimeInterval(13), closing: false, pausing: true).isEmpty)
        for second in 15...20 { session.observe(position: Double(second)) }
        let paused = session.pings(now: Self.start.addingTimeInterval(16), closing: false, pausing: true)
        #expect(paused == [.watchtime(spans: [.init(start: 12, end: 20)], at: 20)])
        #expect(session.pings(now: Self.start.addingTimeInterval(17), closing: false, pausing: true).isEmpty)
    }
}
