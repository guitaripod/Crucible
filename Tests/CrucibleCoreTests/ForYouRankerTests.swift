import Foundation
import Testing
@testable import CrucibleCore

/// The For You order against viewers whose taste is known, since it was made up here. One test at a time: they compute for a while,
/// and side by side they would hold up the tests that wait on a clock.
@Suite(.serialized)
struct ForYouRankerTests {
    private static let day = ForYouTaste.day
    private static let start: TimeInterval = 1_700_000_000
    private static let genres = ["Noir", "Comedy", "Drama", "Horror", "Western", "Romance", "Action", "Documentary"]

    /// A library of films whose names, genres, people and ratings are spread by chance that always falls the same way.
    private static func library(_ count: Int, seed: UInt64 = 7) -> [ForYouTitle] {
        var chance = SeededChance(seed: seed)
        func roll(_ sides: Int) -> Int { Int(chance.next() % UInt64(sides)) }
        return (0..<count).map { number in
            ForYouTitle(
                id: String(1000 + number),
                name: "Film \(roll(1_000_000))",
                traits: [
                    .genre: [genres[roll(8)], genres[roll(8)]], .person: ["P\(roll(60))", "P\(roll(60))"], .collection: roll(5) == 0 ? ["C\(roll(20))"] : [],
                    .studio: ["S\(roll(12))"], .era: ["\(196 + roll(7))"],
                ],
                ratings: [Double(30 + roll(65)) / 10],
                addedAt: start - Double(roll(700)) * day
            )
        }
    }

    /// What a viewer picks who loves `loved`, follows person P7 and does not care what critics say, a film every third day.
    private static func evenings(_ count: Int, in titles: [ForYouTitle], loving loved: (Int) -> String) -> [ForYouPlay] {
        var chance = SeededChance(seed: 99)
        var seen = Set<String>()
        return (0..<count).map { evening in
            let best = titles.filter { !seen.contains($0.id) }.max { first, second in
                func pull(_ title: ForYouTitle) -> Double {
                    (title.traits[.genre]!.contains(loved(evening)) ? 3 : 0) + (title.traits[.person]!.contains("P7") ? 2.5 : 0) - title.ratings[0] / 4
                }
                return pull(first) < pull(second)
            }!
            let left = titles.filter { !seen.contains($0.id) }
            let whim = chance.next() % 5 == 0 ? left[Int(chance.next() % UInt64(left.count))] : best
            seen.insert(whim.id)
            return ForYouPlay(id: whim.id, at: start + Double(evening) * 3 * day)
        }
    }

    /// How often the film picked was among the first 24, for each evening in `range`, knowing only the evenings before it.
    private static func foretold(_ range: Range<Int>, of plays: [ForYouPlay], in titles: [ForYouTitle], weights: ForYouVector? = nil) -> Double {
        let hits = range.filter { evening in
            ForYouRanker(titles: titles, plays: Array(plays[..<evening]), weights: weights).order(at: plays[evening].at).prefix(24).contains(plays[evening].id)
        }
        return Double(hits.count) / Double(range.count)
    }

    @Test func itForetellsPicksBetterOnceItHasLearned() {
        let titles = Self.library(500)
        let plays = Self.evenings(60, in: titles) { _ in "Noir" }
        let first = Self.foretold(0..<15, of: plays, in: titles)
        let later = Self.foretold(30..<60, of: plays, in: titles)
        let laterUnlearned = Self.foretold(30..<60, of: plays, in: titles, weights: .usualFilms)
        #expect(later >= 0.5)
        #expect(later >= 2 * first)
        #expect(later >= 5 * laterUnlearned)
    }

    /// A few whims once made it drop everything it had learned and take it back a week later.
    @Test func whatWasLearnedIsNotDroppedOverAFewWhims() {
        let titles = Self.library(500)
        let plays = Self.evenings(120, in: titles) { _ in "Noir" }
        for evenings in stride(from: 40, through: 120, by: 8) {
            let weights = ForYouRanker(titles: titles, plays: Array(plays[..<evenings])).weights
            #expect(weights[.genre] > 2, "after \(evenings) evenings")
            #expect(weights[.acclaim] < 0, "after \(evenings) evenings")
        }
    }

    @Test func itFollowsATasteThatChanges() {
        let titles = Self.library(500)
        let plays = Self.evenings(80, in: titles) { $0 < 40 ? "Noir" : "Western" }
        func share(of genre: String, after evenings: Int) -> Int {
            let order = ForYouRanker(titles: titles, plays: Array(plays[..<evenings])).order(at: plays[evenings - 1].at + Self.day)
            let top = Set(order.prefix(24))
            return titles.filter { top.contains($0.id) && $0.traits[.genre]!.contains(genre) }.count
        }
        #expect(share(of: "Noir", after: 40) > share(of: "Western", after: 40))
        #expect(share(of: "Western", after: 80) > share(of: "Noir", after: 80))
    }

    @Test func everyTitleIsListedOnceInTheSameOrderEachTime() {
        let titles = Self.library(300, seed: 3)
        let plays = Self.evenings(40, in: titles) { _ in "Horror" }
        let now = Self.start + 200 * Self.day
        let order = ForYouRanker(titles: titles, plays: plays).order(at: now)
        #expect(order.count == titles.count)
        #expect(Set(order) == Set(titles.map(\.id)))
        #expect(order == ForYouRanker(titles: titles.reversed(), plays: plays.reversed()).order(at: now))
    }

    @Test func aViewerWithFewPlaysKeepsTheUsualWeights() {
        let titles = Self.library(100)
        #expect(ForYouRanker(titles: titles, plays: []).weights == .usualFilms)
        #expect(ForYouRanker(titles: titles, plays: Self.evenings(12, in: titles) { _ in "Noir" }).weights == .usualFilms)
    }

    @Test func withoutPlaysWhatIsNewAndWellLikedLeads() {
        let old = Self.start - 900 * Self.day
        let titles = [
            ForYouTitle(id: "1", ratings: [5], addedAt: old), ForYouTitle(id: "2", ratings: [9], addedAt: old),
            ForYouTitle(id: "3", ratings: [5], addedAt: Self.start - Self.day), ForYouTitle(id: "4", addedAt: old), ForYouTitle(id: "5"),
        ]
        let order = ForYouRanker(titles: titles, plays: []).order(at: Self.start)
        #expect(order.first == "3")
        #expect(order[1] == "2")
        #expect(order.last == "1")
    }

    @Test func aFilmLeftHalfwayLeadsAndOneJustFinishedDoesNot() {
        var titles = (1...6).map { ForYouTitle(id: String($0), traits: [.genre: ["Drama"]], ratings: [7]) }
        titles[0].progress = 0.5
        titles[0].lastPlayedAt = Self.start - Self.day
        titles[1].plays = 1
        titles[1].lastPlayedAt = Self.start - Self.day
        let order = ForYouRanker(titles: titles, plays: [ForYouPlay(id: "2", at: Self.start - Self.day)]).order(at: Self.start)
        #expect(order.first == "1")
        #expect(order.last == "2")
    }

    @Test func theShowOfLastNightLeadsAnEveningOfEpisodesBeingOnePick() {
        var titles = (1...6).map { ForYouTitle(id: String($0), traits: [.genre: ["Drama"]], ratings: [7], episodes: 20) }
        titles[3].progress = 0.3
        let evening = (0..<6).map { ForYouPlay(id: "4", at: Self.start - Self.day + Double($0) * 1500) }
        #expect(ForYouRanker(titles: titles, plays: evening).order(at: Self.start).first == "4")
        let folded = ForYouLearner.picks(evening, in: ForYouCatalog(titles))
        #expect(folded.reduce(0) { $0 + $1.count } == 6)
        #expect(folded.count <= 2)
    }

    @Test func aLowRatingTurnsTheViewerAwayFromWhatAFilmIsMadeOf() {
        func library(stars: Double) -> [ForYouTitle] {
            var titles = (1...10).map { ForYouTitle(id: String($0), traits: [.genre: [$0 <= 5 ? "Horror" : "Comedy"]], ratings: [7]) }
            titles[0].stars = stars
            titles[0].plays = 1
            return titles
        }
        let play = [ForYouPlay(id: "1", at: Self.start - 5 * Self.day)]
        #expect(["2", "3", "4", "5"].contains(ForYouRanker(titles: library(stars: 10), plays: play).order(at: Self.start)[0]))
        #expect(["6", "7", "8", "9", "10"].contains(ForYouRanker(titles: library(stars: 1), plays: play).order(at: Self.start)[0]))
    }

    @Test func aTitlePassedOverDayAfterDayMakesRoom() {
        var titles = (1...30).map { ForYouTitle(id: String(100 + $0), ratings: [7]) }
        titles[0].ratings = [8]
        #expect(ForYouRanker(titles: titles, plays: []).order(at: Self.start).first == "101")
        #expect(ForYouRanker(titles: titles, plays: [], passes: ["101": 9]).order(at: Self.start).last == "101")
    }

    @Test func aSeriesDoesNotTakeTheWholeTop() {
        let titles = (1...40).map { number -> ForYouTitle in
            let isSaga = number <= 10
            return ForYouTitle(id: String(100 + number), traits: [.collection: [isSaga ? "Saga" : "Lot \(number % 7)"]], ratings: [isSaga ? 8 : 7.8])
        }
        let top = ForYouRanker(titles: titles, plays: []).order(at: Self.start).prefix(10)
        #expect(top.first.map { Int($0)! <= 110 } == true)
        #expect((2...6).contains(top.filter { Int($0)! <= 110 }.count))
    }

    @Test func aBigLibraryIsLearnedAndRankedQuickly() {
        let titles = Self.library(5000)
        let plays = Self.evenings(150, in: titles) { _ in "Noir" }
        let started = ContinuousClock.now
        _ = ForYouRanker(titles: titles, plays: plays).order(at: Self.start + 600 * Self.day)
        #expect(ContinuousClock.now - started < .seconds(15))
    }

    @Test func passesAreCountedOncePerDayAndForgivenOnceWatchedOrLeftAlone() {
        var record = ForYouRecord()
        let ids = (1...20).map(String.init)
        record.pass(over: ids, on: 10)
        record.pass(over: ids, on: 10)
        record.pass(over: ["1"], on: 11)
        #expect(record.passes.count == ForYouRecord.led)
        #expect(record.passes["1"]?.days == 2)
        #expect(record.passes["2"]?.days == 1)
        record.forgive(watched: { $0 == "1" ? 11.5 * Self.day : nil }, today: 12)
        #expect(record.passes["1"] == nil)
        #expect(record.passes["2"] != nil)
        record.forgive(watched: { _ in nil }, today: 41)
        #expect(record.passes.isEmpty)
    }

    @Test func releaseDatesReadAsDays() throws {
        let day = try #require(ForYouTitle.day("2021-10-22"))
        #expect(abs(day - 1_634_860_800) < 3 * Self.day)
        #expect(ForYouTitle.day("1999") != nil)
        #expect(ForYouTitle.day(nil) == nil)
        #expect(ForYouTitle.day("") == nil)
    }
}
