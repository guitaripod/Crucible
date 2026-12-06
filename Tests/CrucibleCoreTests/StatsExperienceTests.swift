@testable import CrucibleCore
import Foundation
import Testing
@testable import CrucibleStats

struct StatsExperienceTests {
    private typealias F = StatsFixtures

    @MainActor
    @Test func eachEntryPointPrefersTheRangeItTalksAbout() {
        UserDefaults.standard.removeObject(forKey: "stats.range")
        #expect(StatsEntryPoint.homeWeek.preferredRange == .week)
        #expect(StatsEntryPoint.weeklyRecap.preferredRange == .week)
        #expect(StatsEntryPoint.yearInReview.preferredRange == .year)
        #expect(StatsEntryPoint.yearRecap.preferredRange == .year)
        #expect(StatsEntryPoint.statistics.preferredRange == nil)

        #expect(StatsEntryPoint.homeWeek.initialRange(pro: true) == .week)
        #expect(StatsEntryPoint.yearInReview.initialRange(pro: true) == .year)
        #expect(StatsEntryPoint.yearInReview.initialRange(pro: false) == .week)
        #expect(StatsEntryPoint.statistics.initialRange(pro: true) == .year)
        #expect(StatsEntryPoint.statistics.initialRange(pro: false) == .week)
    }

    @MainActor
    @Test func theLastChosenRangeIsRememberedButAPlaceItselfIsNot() {
        UserDefaults.standard.removeObject(forKey: "stats.range")
        StatsRangeChoice.remember(.month)
        #expect(StatsRangeChoice.remembered() == .month)
        #expect(StatsEntryPoint.statistics.initialRange(pro: true) == .month)
        #expect(StatsEntryPoint.homeWeek.initialRange(pro: true) == .week)
        #expect(StatsEntryPoint.yearInReview.initialRange(pro: true) == .year)
        #expect(StatsEntryPoint.statistics.initialRange(pro: false) == .week)
        UserDefaults.standard.removeObject(forKey: "stats.range")
    }

    @Test func periodTextNamesTheWindow() {
        #expect(F.page(F.baseSnapshot(), range: .week).periodText == "Jun 9 – Jun 15")
        #expect(F.page(F.baseSnapshot(), range: .month).periodText == "May 17 – Jun 15")
        #expect(F.page(F.baseSnapshot(), range: .year).periodText == "Jan 1 – Jun 15")
        let member = F.makeOverview(memberSince: F.unix(F.date(2021, 3, 1)))
        #expect(F.page(F.baseSnapshot(overview: member), range: .allTime).periodText == "Since Mar 2021")
    }

    @Test func activityNamesTheBestDay() {
        let page = F.page(F.fullSnapshot())
        #expect(page.activity.bestDayText == "Jun 15 · 3 plays")
        #expect(page.activity.summary == "2 days watched · best Jun 15 · 3 plays")
    }

    @Test func momentumDeltaComparesTheLastTwoMonths() {
        let page = F.page(F.fullSnapshot())
        #expect(page.momentum?.deltaIsUp == true)
        #expect(page.momentum?.deltaText == "Up 200% vs last month")

        var falling = F.fullSnapshot()
        falling.monthly = [MonthCount(monthEpoch: 2026 * 12 + 1, count: 30), MonthCount(monthEpoch: 2026 * 12 + 2, count: 15)]
        #expect(F.page(falling).momentum?.deltaText == "Down 50% vs last month")
    }

    @Test func rankedTitlesNameWatchedEpisodesNotPlays() {
        var snapshot = F.fullSnapshot()
        snapshot.topShows = [ShowStat(ratingKey: "s1", title: "Severance", thumb: nil, count: 145, watchedEpisodes: 11, leafCount: 20)]
        snapshot.topMovies = []
        #expect(StatsTitleRanking.top(snapshot).first?.caption == "11 episodes")
        #expect(StatsTitleRanking.top(snapshot).first?.count == 145)
    }

    @Test func genresCarryTheirShareOfPlays() {        guard case .ranked(let genres) = F.page(F.fullSnapshot()).genres else {
            Issue.record("Expected ranked genres")
            return
        }
        #expect(genres.map(\.title) == ["Drama", "Sci-Fi"])
        #expect(genres[0].share == 0.8)
        #expect(genres[1].share == 0.2)
    }

    @Test func theJourneyWalksThePageInOrder() {
        let journey = StatsJourney(page: F.page(F.fullSnapshot()))
        #expect(journey.steps.map(\.kind) == [.hours, .personality, .title, .taste, .rhythm, .finale])
        #expect(journey.steps.first?.headline == "120 hours")
        #expect(journey.steps[2].headline == "Severance")
        #expect(journey.steps.first?.eyebrow == "THE HOURS")
        #expect(journey.isEmpty == false)
    }

    @Test func anEmptyPageHasNoJourney() {
        let journey = StatsJourney(page: F.page(StatsSnapshot()))
        #expect(journey.steps.map(\.kind) == [.hours, .finale])
        #expect(journey.isEmpty)
    }

    @Test func aPageWithoutTitlesSkipsThatStop() {
        var snapshot = F.fullSnapshot()
        snapshot.topShows = []
        snapshot.topMovies = []
        let journey = StatsJourney(page: F.page(snapshot))
        #expect(!journey.steps.map(\.kind).contains(.title))
    }

    @Test func oneViewKeepsOnlyTheChosenBlocks() {
        let page = F.page(F.fullSnapshot())
        let card = StatsOneView(page: page, modules: [.vitals, .titles], time: F.time, now: F.now)
        #expect(card.hasHero == false)
        #expect(card.cells.map(\.module) == [.vitals, .titles])
        #expect(card.cells.first?.figures.first?.value == "40")
        #expect(card.cells.last?.titles.first?.name == "Severance")
        #expect(card.period == "2026")
        #expect(card.headline == "My 2026 in Crucible")
        #expect(card.heroUnit == "hours")
    }

    @Test func oneViewDefaultsFollowTheRange() {
        #expect(StatsOneViewModule.defaults(for: .week) == [.hours, .vitals, .titles, .taste])
        #expect(StatsOneViewModule.defaults(for: .year) == Set(StatsOneViewModule.allCases))
        let page = F.page(F.fullSnapshot(), range: .week)
        let card = StatsOneView(page: page, modules: [.hours, .rhythm], time: F.time, now: F.now)
        #expect(card.hasHero)
        #expect(card.cells.map(\.module) == [.rhythm])
        #expect(card.period == "LAST 7 DAYS")
    }

    @Test func oneViewLeavesOutBlocksThePageCannotFill() {
        let page = F.page(F.baseSnapshot())
        #expect(StatsOneViewModule.titles.isAvailable(in: page) == false)
        #expect(StatsOneViewModule.taste.isAvailable(in: page) == false)
        #expect(StatsOneViewModule.hours.isAvailable(in: page))
        #expect(StatsOneViewModule.vitals.isAvailable(in: page))
    }

    @MainActor
    @Test func oneViewKeepsItsPicksAndDropsWhatThePageCannotFill() {
        let modulesKey = "stats.oneView.modules"
        let formatKey = "stats.oneView.format"
        UserDefaults.standard.removeObject(forKey: modulesKey)
        UserDefaults.standard.removeObject(forKey: formatKey)
        let picks: Set<StatsOneViewModule> = [.hours, .titles, .libraries]
        StatsOneViewChoice.remember(picks, format: .square)
        #expect(StatsOneViewChoice.format() == .square)
        #expect(StatsOneViewChoice.modules(for: F.page(F.fullSnapshot())) == picks)

        let bare = F.page(F.baseSnapshot())
        #expect(StatsOneViewChoice.modules(for: bare) == [.hours])
        #expect(StatsOneViewChoice.modules(for: F.page(F.fullSnapshot())) == picks)

        StatsOneViewChoice.reset()
        #expect(StatsOneViewChoice.format() == .portrait)
        #expect(StatsOneViewChoice.modules(for: bare) == [.hours, .vitals])
    }
}
