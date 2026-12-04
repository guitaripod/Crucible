import Foundation
import Testing
@testable import CrucibleCore

@MainActor
struct TonightBudgetTests {
    private typealias F = HomeFixtures

    private func minutes(_ value: Double) -> Int { Int(value * 60_000) }

    private func movie(_ key: String, minutes runtime: Double?, watchedMinutes: Double = 0) -> PlexMetadata {
        var fields: F.JSON = [:]
        if let runtime { fields["duration"] = minutes(runtime) }
        if watchedMinutes > 0 { fields["viewOffset"] = minutes(watchedMinutes) }
        return F.item(key, fields: fields)
    }

    private func episode(_ key: String, minutes runtime: Double, watchedMinutes: Double = 0) -> PlexMetadata {
        var fields: F.JSON = ["duration": minutes(runtime), "parentIndex": 1, "index": Int(key) ?? 1, "grandparentTitle": "Show \(key)"]
        if watchedMinutes > 0 { fields["viewOffset"] = minutes(watchedMinutes) }
        return F.item(key, type: "episode", fields: fields)
    }

    private func ids(_ items: [PlexMetadata]) -> [String] { items.map(\.id) }

    @Test func anyLengthKeepsEverythingEvenWithoutARuntime() {
        #expect(TonightBudget.any.fits(movie("1", minutes: nil), position: 0))
        #expect(TonightBudget.any.fits(movie("2", minutes: 400), position: 0))
        #expect(TonightBudget.any.seconds == nil)
    }

    @Test func endCreditsGetATenthOfTheBudgetAndAtMostFiveMinutes() {
        #expect(TonightBudget.halfHour.fits(33 * 60))
        #expect(!TonightBudget.halfHour.fits(33 * 60 + 1))
        #expect(TonightBudget.hour.fits(65 * 60))
        #expect(!TonightBudget.hour.fits(65 * 60 + 1))
        #expect(TonightBudget.twoHours.fits(125 * 60))
        #expect(!TonightBudget.twoHours.fits(125 * 60 + 1))
    }

    @Test func aStartedTitleNeedsOnlyWhatIsLeft() {
        let film = movie("1", minutes: 130, watchedMinutes: 90)
        #expect(TonightBudget.secondsNeeded(film, position: film.resumeSecs) == Double(40 * 60))
        #expect(TonightBudget.hour.fits(film, position: film.resumeSecs))
        #expect(!TonightBudget.hour.fits(film, position: 0))
    }

    @Test func aShowNeedsOneEpisodeAndATitleWithoutARuntimeNeverFitsALimit() {
        let show = F.item("9", type: "show", fields: ["duration": minutes(24)])
        #expect(TonightBudget.secondsNeeded(show, position: 0) == Double(24 * 60))
        #expect(TonightBudget.halfHour.fits(show, position: 0))
        #expect(!TonightBudget.twoHours.fits(movie("1", minutes: nil), position: 0))
        let overrun = movie("2", minutes: 50, watchedMinutes: 55)
        #expect(TonightBudget.secondsNeeded(overrun, position: overrun.positionSecs) == Double(50 * 60))
    }

    @Test func theHeroIsTheFirstStartedTitleThatStillFits() {
        let buckets = HomeBuckets(
            continueWatching: [movie("1", minutes: 140, watchedMinutes: 10), episode("2", minutes: 45, watchedMinutes: 20), movie("3", minutes: 100, watchedMinutes: 70)],
            onDeck: [episode("4", minutes: 22), episode("5", minutes: 58)],
            recent: [movie("6", minutes: 95), movie("7", minutes: 28), movie("8", minutes: nil)]
        )
        let tonight = HomeArrangement(buckets: buckets, budget: .halfHour)
        #expect(tonight.hero?.id == "2")
        #expect(tonight.heroIsContinue)
        #expect(ids(tonight.continueRail) == ["3"])
        #expect(ids(tonight.upNext) == ["4"])
        #expect(ids(tonight.recent) == ["7"])
        #expect(tonight.setAside == 4)
        #expect(tonight.budget == .halfHour)
        let everything = HomeArrangement(buckets: buckets)
        #expect(everything.hero?.id == "1")
        #expect(everything.setAside == 0)
    }

    @Test func theHeroFallsBackToUpNextWhenNothingStartedFits() {
        let buckets = HomeBuckets(
            continueWatching: [movie("1", minutes: 140, watchedMinutes: 10)],
            onDeck: [episode("4", minutes: 58), episode("5", minutes: 22)]
        )
        let tonight = HomeArrangement(buckets: buckets, budget: .halfHour)
        #expect(tonight.hero?.id == "5")
        #expect(!tonight.heroIsContinue)
        #expect(tonight.continueRail.isEmpty)
        #expect(tonight.upNext.isEmpty)
    }

    @Test func aBudgetThatLeavesNothingStillCountsAsContent() {
        let buckets = HomeBuckets(continueWatching: [movie("1", minutes: 140, watchedMinutes: 10)], recent: [movie("2", minutes: 110)])
        let tonight = HomeArrangement(buckets: buckets, budget: .halfHour)
        #expect(tonight.isEmpty)
        #expect(tonight.nothingFits)
        #expect(tonight.hasContent)
        #expect(tonight.setAside == 2)
        #expect(tonight.showsWeekCard(hasWeekActivity: true))
        #expect(!HomeArrangement(buckets: HomeBuckets(), budget: .halfHour).nothingFits)
        #expect(!HomeArrangement(buckets: HomeBuckets(), budget: .halfHour).hasContent)
    }

    @Test func aTitleInTwoRowsIsSetAsideOnce() {
        let long = movie("1", minutes: 140)
        let tonight = HomeArrangement(buckets: HomeBuckets(onDeck: [long], recent: [long]), budget: .hour)
        #expect(tonight.setAside == 1)
    }

    @Test func aRowTurnedOffSetsNothingAside() {
        let buckets = HomeBuckets(recent: [movie("1", minutes: 140)])
        let tonight = HomeArrangement(buckets: buckets, rows: [.continueWatching, .upNext], budget: .hour)
        #expect(tonight.setAside == 0)
        #expect(!tonight.hasContent)
    }

    @Test func theFeedAppliesTheBudgetAndKeepsSurpriseMeInsideIt() async throws {
        var budget = TonightBudget.any
        let feed = HomeFeed(environment: HomeFeed.Environment(
            fetchHubs: { F.hubsContainer([]) },
            fetchRecentlyAdded: {
                F.metadataContainer([
                    F.raw("20", fields: ["duration": 7_200_000]),
                    F.raw("21", fields: ["duration": 1_500_000]),
                ])
            },
            loadSnapshot: { nil },
            saveSnapshot: { _ in },
            machineIdentifier: { "machine-1" },
            excludedLibraries: { [] },
            now: { Date(timeIntervalSince1970: 1_000) },
            budget: { budget }
        ))
        feed.apply(container: F.hubsContainer([
            F.hub("home.recent", [F.raw("1", fields: ["duration": 7_200_000]), F.raw("2", fields: ["duration": 1_200_000])]),
        ]))
        #expect(ids(feed.arrangement.recent) == ["1", "2"])
        budget = .halfHour
        feed.reapplyLibraryVisibility()
        #expect(ids(feed.arrangement.recent) == ["2"])
        #expect(!feed.isEmpty)
        for _ in 0 ..< 12 {
            let pick = try await feed.surprise(.movie)
            #expect(pick == .movie("21") || pick == .movie("2"))
        }
        budget = .any
        feed.reapplyLibraryVisibility()
        #expect(ids(feed.arrangement.recent) == ["1", "2"])
    }

    @Test func aNothingFitsHomeIsNotAnEmptyServer() {
        let feed = HomeFeed(environment: HomeFeed.Environment(
            fetchHubs: { F.hubsContainer([]) },
            fetchRecentlyAdded: { F.metadataContainer([]) },
            loadSnapshot: { nil },
            saveSnapshot: { _ in },
            machineIdentifier: { "machine-1" },
            excludedLibraries: { [] },
            now: { Date(timeIntervalSince1970: 1_000) },
            budget: { .halfHour }
        ))
        feed.apply(container: F.hubsContainer([F.hub("home.recent", [F.raw("1", fields: ["duration": 7_200_000])])]))
        #expect(!feed.isEmpty)
        #expect(feed.arrangement.nothingFits)
    }

    private func isolatedDefaults() -> UserDefaults {
        let name = "TonightBudgetTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test func tonightEndsAtFiveInTheMorning() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Helsinki")!
        let defaults = isolatedDefaults()
        let setAt = date(4, 21, calendar: calendar)
        TonightBudgetStore.set(.hour, in: defaults, now: setAt)
        #expect(TonightBudgetStore.current(in: defaults, now: date(4, 23, 30, calendar: calendar), calendar: calendar) == .hour)
        #expect(TonightBudgetStore.current(in: defaults, now: date(5, 4, 59, calendar: calendar), calendar: calendar) == .hour)
        #expect(TonightBudgetStore.current(in: defaults, now: date(5, 5, 0, calendar: calendar), calendar: calendar) == .any)
        TonightBudgetStore.set(.halfHour, in: defaults, now: date(5, 2, calendar: calendar))
        #expect(TonightBudgetStore.current(in: defaults, now: date(5, 4, calendar: calendar), calendar: calendar) == .halfHour)
        #expect(TonightBudgetStore.nightStart(before: date(5, 2, calendar: calendar), calendar: calendar) == date(4, 5, calendar: calendar))
    }

    @Test func aBudgetFromTheFutureOrAnyLengthIsNotKept() {
        let calendar = Calendar(identifier: .gregorian)
        let defaults = isolatedDefaults()
        let now = date(4, 21, calendar: calendar)
        TonightBudgetStore.set(.twoHours, in: defaults, now: now.addingTimeInterval(3_600))
        #expect(TonightBudgetStore.current(in: defaults, now: now, calendar: calendar) == .any)
        TonightBudgetStore.set(.twoHours, in: defaults, now: now)
        TonightBudgetStore.set(.any, in: defaults, now: now)
        #expect(defaults.data(forKey: TonightBudgetStore.storageKey) == nil)
    }

    @Test func choosingABudgetTellsEveryScreen() {
        let defaults = isolatedDefaults()
        var told = 0
        let token = TonightBudgetStore.addObserver { told += 1 }
        TonightBudgetStore.set(.hour, in: defaults)
        TonightBudgetStore.removeObserver(token)
        TonightBudgetStore.set(.any, in: defaults)
        #expect(told == 1)
    }

    @Test func theCopyNamesTheLatestEnd() {
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(TonightCopy.endsBy(.any, now: now) == nil)
        #expect(TonightCopy.endsBy(.hour, now: now)?.isEmpty == false)
        #expect(TonightCopy.nothingFitsTitle(.halfHour).contains(TonightBudget.halfHour.title))
    }
}
