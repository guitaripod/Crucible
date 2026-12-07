import Foundation
import Testing
@testable import CrucibleCore

@Suite struct HistoryWeekTests {
    private func item(
        _ key: String,
        daysAgo: Int?,
        type: String = "movie",
        title: String = "Title",
        show: String? = nil,
        duration: Int? = nil
    ) -> HistoryItem {
        HistoryFixtures.item(
            key: key,
            type: type,
            title: title,
            viewedAt: daysAgo.map { HistoryFixtures.ago(days: $0) },
            duration: duration,
            grandparentTitle: show
        )
    }

    @Test func theWeekIsTheSevenDaysEndingToday() {
        let items = [
            item("today", daysAgo: 0),
            item("six", daysAgo: 6),
            item("seven", daysAgo: 7),
            item("undated", daysAgo: nil),
        ]
        let week = HistoryWeek.make(for: items, now: HistoryFixtures.now, calendar: HistoryFixtures.utc)
        #expect(week?.playCount == 2)
        #expect(week?.days.count == 7)
        #expect(week?.days.first?.day == HistoryFixtures.utc.startOfDay(for: HistoryFixtures.now.addingTimeInterval(-6 * 86_400)))
        #expect(week?.days.last?.day == HistoryFixtures.utc.startOfDay(for: HistoryFixtures.now))
        #expect(week?.days.map(\.count) == [1, 0, 0, 0, 0, 0, 1])
    }

    @Test func anEmptyOrOlderOnlyHistoryHasNoWeek() {
        #expect(HistoryWeek.make(for: [], now: HistoryFixtures.now, calendar: HistoryFixtures.utc) == nil)
        #expect(HistoryWeek.make(for: [item("old", daysAgo: 10)], now: HistoryFixtures.now, calendar: HistoryFixtures.utc) == nil)
    }

    @Test func theDurationIsTheWholeWeekOrNothing() {
        let timed = [item("a", daysAgo: 1, duration: 30 * 60_000), item("b", daysAgo: 2, duration: 45 * 60_000)]
        let week = HistoryWeek.make(for: timed, now: HistoryFixtures.now, calendar: HistoryFixtures.utc)
        #expect(week?.minutes == 75)

        let partial = [item("a", daysAgo: 1, duration: 30 * 60_000), item("b", daysAgo: 2)]
        #expect(HistoryWeek.make(for: partial, now: HistoryFixtures.now, calendar: HistoryFixtures.utc)?.minutes == nil)
    }

    @Test func theMostReplayedEpisodeShowNamesTheWeek() {
        let items = [
            item("1", daysAgo: 0, type: "episode", title: "Customer Survey", show: "The Office"),
            item("2", daysAgo: 1, type: "episode", title: "Employee Transfer", show: "The Office"),
            item("3", daysAgo: 2, type: "episode", title: "Crime Aid", show: "The Office"),
            item("4", daysAgo: 3, title: "Heat"),
        ]
        let week = HistoryWeek.make(for: items, now: HistoryFixtures.now, calendar: HistoryFixtures.utc)
        #expect(week?.topTitle == "The Office")
    }

    @Test func aTieGoesToTheMostRecentPlayAndASinglePlayNamesNothing() {
        let tied = [
            item("new1", daysAgo: 0, title: "Heat"),
            item("new2", daysAgo: 1, title: "Heat"),
            item("old1", daysAgo: 2, title: "Ronin"),
            item("old2", daysAgo: 3, title: "Ronin"),
        ]
        #expect(HistoryWeek.make(for: tied, now: HistoryFixtures.now, calendar: HistoryFixtures.utc)?.topTitle == "Heat")
        #expect(HistoryWeek.make(for: [item("one", daysAgo: 0, title: "Heat")], now: HistoryFixtures.now, calendar: HistoryFixtures.utc)?.topTitle == nil)
    }
}
