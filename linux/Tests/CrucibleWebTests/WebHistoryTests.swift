import Foundation
import Testing
@testable import CrucibleWeb

@Suite struct WebHistoryGuideTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    private static let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 15))!

    private func date(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        Self.calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func watch(_ id: String, _ at: Date, title: String? = nil, channel: String? = nil, position: Double = 600, duration: Double = 600,
                       finished: Bool = true, short: Bool = false, played: Double? = nil) -> WebWatch {
        WebWatch(entry: WebEntry(id: id, url: "https://www.youtube.com/watch?v=\(id)", title: title ?? id, channel: channel, duration: duration, isShort: short),
                 position: position, duration: duration, watchedAt: at, isFinished: finished, played: played)
    }

    private func guide(_ history: [WebWatch], _ filter: WebHistoryFilter = .all, query: String = "") -> WebHistoryGuide {
        WebHistoryGuide(history: history, filter: filter, query: query, now: Self.now, calendar: Self.calendar)
    }

    @Test func groupsByDayThenByMonthTheLatestFirst() {
        let history = [watch("old", date(9, 3)), watch("today", date(11, 29, 9)), watch("yesterday", date(11, 28, 22)), watch("tuesday", date(11, 24)),
                       watch("earlier", date(11, 29, 1)), watch("lastMonth", date(10, 30)), watch("sameMonth", date(11, 20))]
        let sections = guide(history).sections
        #expect(sections.map(\.id) == ["today", "yesterday", "day-\(Int(date(11, 24, 0).timeIntervalSince1970))", "month-\(Int(date(11, 1, 0).timeIntervalSince1970))",
                                       "month-\(Int(date(10, 1, 0).timeIntervalSince1970))", "month-\(Int(date(9, 1, 0).timeIntervalSince1970))"])
        #expect(sections[0].items.map(\.entry.id) == ["today", "earlier"])
        #expect(sections[3].items.map(\.entry.id) == ["sameMonth"])
    }

    @Test func aWatchFromTheFutureCountsAsToday() {
        #expect(guide([watch("a", date(12, 2))]).sections.map(\.bucket) == [.today])
    }

    @Test func keepsOnlyWhatTheFilterNames() {
        let history = [watch("done", date(11, 29)), watch("half", date(11, 29), position: 200, finished: false),
                       watch("barely", date(11, 29), position: 4, finished: false), watch("clip", date(11, 29), short: true)]
        #expect(guide(history, .all).count == 4)
        #expect(guide(history, .inProgress).sections.flatMap(\.items).map(\.entry.id) == ["half"])
        #expect(guide(history, .watched).count == 2)
        #expect(guide(history, .shorts).sections.flatMap(\.items).map(\.entry.id) == ["clip"])
        #expect(WebHistoryGuide.unfinished(in: history).map(\.entry.id) == ["half"])
    }

    @Test func searchesTitlesAndChannelsByEveryWordIgnoringCaseAndAccents() {
        let history = [watch("a", date(11, 29), title: "Café Racers of Tokyo", channel: "Moto Channel"), watch("b", date(11, 29), title: "Tokyo Nights", channel: "Cafe Moto")]
        #expect(guide(history, query: "cafe tokyo").sections.flatMap(\.items).map(\.entry.id) == ["a", "b"])
        #expect(guide(history, query: "racers moto").sections.flatMap(\.items).map(\.entry.id) == ["a"])
        #expect(guide(history, query: "zzz").isEmpty)
    }

    @Test func countsTheTimeActuallyPlayedNotTheWholeVideo() {
        let history = [watch("skipped", date(11, 29), position: 590, duration: 600, played: 120), watch("whole", date(11, 29), position: 600, duration: 600, played: 600)]
        #expect(guide(history).watchedSeconds == 720)
    }

    @Test func countsNothingForALongVideoWhoseTimeIsNotKnown() {
        let hours = 3600.0
        let history = [watch("stream", date(11, 29), position: 10 * hours, duration: 10 * hours), watch("half", date(11, 29), position: 5 * hours, duration: 10 * hours, finished: false),
                       watch("seen", date(11, 29), position: 5 * hours, duration: 10 * hours, finished: false, played: 600)]
        #expect(guide(history).watchedSeconds == 600)
    }

    @Test func countsTheTimeWatchedWholeForFinishedVideosAndAsFarAsGotForTheRest() {
        let history = [watch("done", date(11, 29), position: 590, duration: 600), watch("half", date(11, 29), position: 200, duration: 900, finished: false)]
        #expect(guide(history).watchedSeconds == 800)
        #expect(guide(history).sections[0].watchedSeconds == 800)
    }
}

@Suite struct WebHistoryLibraryTests {
    private func library() -> WebLibrary {
        WebLibrary(file: FileManager.default.temporaryDirectory.appendingPathComponent("crucible-history-\(UUID().uuidString)/library.json"))
    }

    private func entry(_ id: String) -> WebEntry {
        WebEntry(id: id, url: "https://www.youtube.com/watch?v=\(id)", title: id, duration: 600)
    }

    @Test func takesOutWhatAPredicateNamesAndPutsItBack() {
        let library = library()
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        library.record(entry("a"), position: 600, duration: 600, at: day)
        library.record(entry("b"), position: 100, duration: 600, at: day.addingTimeInterval(60))
        library.record(entry("c"), position: 600, duration: 600, at: day.addingTimeInterval(120))
        let removed = library.removeFromHistory { $0.isFinished }
        #expect(removed.map(\.entry.id) == ["c", "a"])
        #expect(library.history.map(\.entry.id) == ["b"])
        #expect(library.watch(of: "a") == nil)
        library.restoreToHistory(removed)
        #expect(library.history.map(\.entry.id) == ["c", "b", "a"])
        #expect(library.watch(of: "a")?.isFinished == true)
    }

    @Test func keepsTheTimePlayedAcrossRecordsAndAddsNoneForMarkingWatched() {
        let library = library()
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        library.record(entry("a"), position: 300, duration: 600, played: 280, at: day)
        library.record(entry("a"), position: 350, duration: 600, at: day.addingTimeInterval(60))
        #expect(library.watch(of: "a")?.played == 280)
        library.markWatched(entry("a"), at: day.addingTimeInterval(120))
        #expect(library.watch(of: "a")?.played == 280)
        #expect(library.watch(of: "a")?.isFinished == true)
        library.markWatched(entry("b"), at: day)
        #expect(library.watch(of: "b")?.played == 0)
        #expect(WebHistoryGuide(history: library.history).watchedSeconds == 280)
    }

    @Test func restoringLeavesANewerWatchOfTheSameVideoAlone() {
        let library = library()
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        library.record(entry("a"), position: 600, duration: 600, at: day)
        let removed = library.removeFromHistory { _ in true }
        library.record(entry("a"), position: 50, duration: 600, at: day.addingTimeInterval(500))
        library.restoreToHistory(removed)
        #expect(library.history.count == 1)
        #expect(library.history[0].position == 50)
    }
}
