import Foundation
import Testing
@testable import CrucibleCore

/// A show of two seasons of three episodes, as the page holds it before an evening's binge.
private enum Binge {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    static func episode(_ number: Int, season: Int, watched: Bool = false, offsetMs: Int? = nil, viewedAt: Date? = nil) -> PlexMetadata {
        var fields: [String: Any] = [
            "ratingKey": "e\(season)\(number)", "type": "episode", "title": "Episode \(number)", "index": number, "parentIndex": season,
            "parentRatingKey": "s\(season)", "grandparentRatingKey": "show", "duration": 2_400_000,
        ]
        if watched { fields["viewCount"] = 1 }
        if let offsetMs { fields["viewOffset"] = offsetMs }
        if let viewedAt { fields["lastViewedAt"] = Int(viewedAt.timeIntervalSince1970) }
        return DetailFixtures.item(fields)
    }

    static var episodes: [PlexMetadata] {
        [1, 2].flatMap { season in (1...3).map { episode($0, season: season) } }
    }

    static var model: ShowDetailModel {
        ShowDetailModel(
            show: DetailFixtures.item(["ratingKey": "show", "type": "show", "leafCount": 6, "viewedLeafCount": 0]),
            seasons: [DetailFixtures.season(1, watched: 0, total: 3), DetailFixtures.season(2, watched: 0, total: 3)],
            selectedSeasonKey: "s1",
            episodes: episodes.filter { $0.parentRatingKey == "s1" },
            allEpisodes: episodes
        )
    }

    /// `number` left `minutes` into the evening; finished unless a place is named.
    static func left(_ number: Int, season: Int, minutes: Double, at position: Double? = nil, next: PlexMetadata? = nil, isLast: Bool = false) -> LeftTitle {
        LeftTitle(
            ratingKey: "e\(season)\(number)", seasonRatingKey: "s\(season)", showRatingKey: "show",
            positionSecs: position ?? 2_350, durationSecs: 2_400, finished: position == nil,
            at: start.addingTimeInterval(minutes * 60), next: next, isLast: isLast
        )
    }
}

struct PlaybackLandingTests {
    @Test func theCursorGoesToTheEpisodeTheViewerLeft() {
        let model = Binge.model
        #expect(model.landingEpisode(for: Binge.left(2, season: 1, minutes: 60, at: 900))?.id == "e12")
        #expect(model.landingEpisode(for: Binge.left(2, season: 1, minutes: 60, at: 3))?.id == "e12")
    }

    @Test func leavingInTheCreditsGoesToTheNextOne() {
        #expect(Binge.model.landingEpisode(for: Binge.left(1, season: 1, minutes: 40))?.id == "e12")
    }

    @Test func theLastEpisodeOfASeasonLandsInTheNextSeason() throws {
        let landed = try #require(Binge.model.landingEpisode(for: Binge.left(3, season: 1, minutes: 40)))
        #expect(landed.id == "e21")
        let shown = Binge.model.showingSeason(of: landed)
        #expect(shown.selectedSeasonKey == "s2")
        #expect(shown.episodes.map(\.id) == ["e21", "e22", "e23"])
    }

    @Test func theLastEpisodeOfTheShowKeepsTheCursor() {
        #expect(Binge.model.landingEpisode(for: Binge.left(3, season: 2, minutes: 40, isLast: true))?.id == "e23")
    }

    @Test func whatThePlayerOfferedCountsBeforeTheOrder() {
        let left = Binge.left(1, season: 1, minutes: 40, next: Binge.episode(3, season: 1))
        #expect(Binge.model.landingEpisode(for: left)?.id == "e13")
    }

    @Test func anEpisodeTheViewerHidIsPassedOver() {
        let left = Binge.left(1, season: 1, minutes: 40)
        #expect(left.target(among: Binge.episodes, hidden: ["e12"])?.id == "e13")
    }

    @Test func theNextOneOfAnotherShowInAPlaylistKeepsTheCursorInThisOne() {
        let stranger = DetailFixtures.item(["ratingKey": "x1", "type": "episode", "grandparentRatingKey": "another"])
        #expect(Binge.left(1, season: 1, minutes: 40, next: stranger).target(among: Binge.episodes)?.id == "e12")
    }

    @Test func aPageThatKnowsOnlyItsOwnEpisodeFollowsTheOffer() {
        let own = [Binge.episode(1, season: 1)]
        #expect(Binge.left(1, season: 1, minutes: 40, next: Binge.episode(2, season: 1)).target(among: own)?.id == "e12")
        #expect(Binge.left(1, season: 1, minutes: 40).target(among: own)?.id == "e11")
        #expect(Binge.left(2, season: 1, minutes: 40).target(among: own) == nil)
    }

    @Test func aTitleOfAnotherShowLandsNowhere() {
        let left = LeftTitle(ratingKey: "x", positionSecs: 10, durationSecs: 100, finished: true)
        #expect(Binge.model.landingEpisode(for: left) == nil)
    }

    @Test func theLandingWorksFromTheSeasonAloneWhenTheRestNeverArrived() {
        let model = ShowDetailModel(
            show: Binge.model.show, seasons: Binge.model.seasons, selectedSeasonKey: "s1", episodes: Binge.model.episodes
        )
        #expect(model.landingEpisode(for: Binge.left(2, season: 1, minutes: 40))?.id == "e13")
        #expect(model.landingEpisode(for: Binge.left(3, season: 1, minutes: 40))?.id == "e13")
    }

    @Test func aBingeAcrossTwoSeasonsIsMarkedWithoutTheServer() {
        let evening = [
            Binge.left(2, season: 1, minutes: 40), Binge.left(3, season: 1, minutes: 80),
            Binge.left(1, season: 2, minutes: 120), Binge.left(2, season: 2, minutes: 130, at: 600),
        ]
        let model = Binge.model.applying(evening)
        #expect(model.allEpisodes.filter(\.isWatched).map(\.id) == ["e12", "e13", "e21"])
        #expect(model.episodes.map(\.isWatched) == [false, true, true])
        #expect(model.seasons.map(\.viewedLeafCount) == [2, 1])
        #expect(model.show.viewedLeafCount == 3)
        #expect(model.upNext?.episode.id == "e22")
        #expect(model.upNext?.kind == .resume)
        #expect(model.upNext?.episode.positionSecs == 600)
        #expect(model.applying(evening).show.viewedLeafCount == 3)
    }

    @Test func anEpisodeOnlyPassedThroughStaysAsItWas() {
        let model = Binge.model.applying([Binge.left(1, season: 1, minutes: 40), Binge.left(2, season: 1, minutes: 41, at: 4)])
        #expect(model.episodes[1].viewOffset == nil)
        #expect(model.upNext?.episode.id == "e12")
        #expect(model.upNext?.kind == .next)
    }

    @Test func anotherDeviceThatMovedOnLaterIsBelieved() {
        let elsewhere = Binge.episode(1, season: 1, offsetMs: 1_800_000, viewedAt: Binge.start.addingTimeInterval(3_600))
        #expect(elsewhere.applying(Binge.left(1, season: 1, minutes: 10, at: 600)).positionSecs == 1_800)
        let before = Binge.episode(1, season: 1, offsetMs: 300_000, viewedAt: Binge.start)
        #expect(before.applying(Binge.left(1, season: 1, minutes: 10, at: 600)).positionSecs == 600)
    }

    @Test func aPlaceInTheEndIsTheOneTheServerIsTold() {
        let left = Binge.left(1, season: 1, minutes: 40, at: 2_250)
        #expect(Binge.episode(1, season: 1).applying(left).positionSecs == 2_159)
    }
}

@MainActor
struct RecentPlaybackTests {
    @Test func aBookmarkHearsOfEachSittingOnce() {
        let center = RecentPlayback()
        center.left(Binge.left(1, season: 1, minutes: 1))
        var page = PlaybackBookmark(center: center)
        #expect(page.take(inShow: "show").isEmpty)
        center.left(Binge.left(2, season: 1, minutes: 40))
        center.left(Binge.left(3, season: 1, minutes: 50, at: 600))
        let news = page.take(inShow: "show")
        #expect(news.titles.map(\.ratingKey) == ["e12", "e13"])
        #expect(news.landing?.ratingKey == "e13")
        #expect(page.take(inShow: "show").isEmpty)
    }

    @Test func aPageKeepsItsOwnShowWhateverWasPlayedSince() {
        let center = RecentPlayback()
        var page = PlaybackBookmark(center: center)
        center.left(Binge.left(2, season: 1, minutes: 40))
        center.left(LeftTitle(ratingKey: "film", positionSecs: 100, durationSecs: 6_000, finished: false))
        var home = page
        #expect(page.take(inShow: "show").landing?.ratingKey == "e12")
        #expect(home.take().landing?.ratingKey == "film")
    }

    @Test func aShrunkenPlayerLandsWithoutMarkingAnything() {
        let center = RecentPlayback()
        var page = PlaybackBookmark(center: center)
        var untouched = page
        center.shrank(Binge.left(2, season: 1, minutes: 40, at: 600))
        let news = page.take(inShow: "show")
        #expect(news.titles.isEmpty)
        #expect(news.landing?.ratingKey == "e12")

        center.left(Binge.left(3, season: 1, minutes: 80), landsCursor: false)
        let closed = page.take(inShow: "show")
        #expect(closed.landing == nil)
        #expect(closed.titles.map(\.ratingKey) == ["e13"])
        #expect(untouched.take(inShow: "show").landing?.ratingKey == "e13")
    }

    @Test func whatIsOwedEndsWhenTheServerHasIt() {
        let center = RecentPlayback()
        let now = Date()
        center.left(LeftTitle(ratingKey: "a", positionSecs: 100, durationSecs: 1_000, finished: false, at: now))
        center.left(LeftTitle(ratingKey: "b", positionSecs: 100, durationSecs: 1_000, finished: true, at: now))
        #expect(center.owed(now: now).map(\.ratingKey) == ["a", "b"])
        center.landed("a")
        #expect(center.owed(now: now).map(\.ratingKey) == ["b"])
        #expect(center.owed(now: now.addingTimeInterval(RecentPlayback.owedLifetime + 1)).isEmpty)
        #expect(center.titles(since: 0).map(\.ratingKey) == ["a", "b"])
    }

    @Test func markingASeasonUnwatchedOverrulesTheSitting() {
        let center = RecentPlayback()
        center.left(Binge.left(1, season: 1, minutes: 1))
        center.left(Binge.left(1, season: 2, minutes: 2))
        center.forget("s1")
        #expect(center.titles(since: 0).map(\.ratingKey) == ["e21"])
        center.forget("show")
        #expect(center.titles(since: 0).isEmpty)
    }

    @Test func anotherViewerStartsWithNothing() {
        let center = RecentPlayback()
        center.follow(session: "one")
        center.left(Binge.left(1, season: 1, minutes: 1))
        center.follow(session: "one")
        #expect(center.owed(now: Binge.start).count == 1)
        center.follow(session: "two")
        #expect(center.owed(now: Binge.start).isEmpty)
        #expect(center.landing(inShow: "show", since: 0) == nil)
    }

    @Test func anEpisodeKeepsTheCardItWasOfferedWith() {
        let center = RecentPlayback()
        center.left(Binge.left(1, season: 1, minutes: 1, next: Binge.episode(2, season: 1)))
        center.left(Binge.left(2, season: 1, minutes: 9, at: 600))
        #expect(center.landing(inShow: "show", since: 0)?.item?.id == "e12")
    }

    @Test func memoryStaysBounded() {
        let center = RecentPlayback()
        for index in 0..<500 {
            center.left(LeftTitle(ratingKey: "\(index)", showRatingKey: "show\(index)", positionSecs: 1, durationSecs: 2, finished: true))
        }
        #expect(center.titles(since: 0).count == 60)
        #expect(center.landing(inShow: "show0", since: 0) == nil)
        #expect(center.landing(inShow: "show499", since: 0) != nil)
    }
}

/// A screen that follows what is watched here, as each client's pages do.
@MainActor
struct PlaybackFollowerTests {
    private final class Page {
        var isOnScreen = false
        var heard: [PlaybackBookmark.News] = []
        var confirmations = 0
    }

    private func follower(_ page: Page, _ center: RecentPlayback) -> PlaybackFollower {
        PlaybackFollower(center: center, show: { "show" }, isOnScreen: { page.isOnScreen }, catchUp: { page.heard.append($0) }, confirmed: { page.confirmations += 1 })
    }

    private func sitting(_ key: String, finished: Bool = true) -> LeftTitle {
        LeftTitle(ratingKey: key, showRatingKey: "show", positionSecs: 900, durationSecs: 1_000, finished: finished)
    }

    @Test func aCoveredPageHearsWhenItShows() {
        let center = RecentPlayback(), page = Page()
        let follower = follower(page, center)
        center.left(sitting("e11"))
        center.left(sitting("e12", finished: false))
        #expect(page.heard.isEmpty)
        #expect(follower.peek().landing?.ratingKey == "e12")
        #expect(!follower.settle())
        #expect(page.heard.map { $0.titles.map(\.ratingKey) } == [["e11", "e12"]])
        #expect(follower.settle())
        #expect(page.heard.count == 1)
    }

    @Test func aPageOnScreenHearsAtOnceAndReadsAgainOnceTheServerHasEverything() {
        let center = RecentPlayback(), page = Page()
        let follower = follower(page, center)
        page.isOnScreen = true
        center.left(sitting("e11"))
        center.left(sitting("e12"), landsCursor: false)
        #expect(page.heard.count == 2)
        #expect(page.heard.last?.landing == nil)
        center.landed("e11")
        #expect(page.confirmations == 0)
        center.landed("e12")
        center.landed("e12")
        #expect(page.confirmations == 1)
        withExtendedLifetime(follower) {}
    }

    @Test func aPageAsksTheServerWhenNothingIsOwed() {
        let center = RecentPlayback(), page = Page()
        let follower = follower(page, center)
        center.left(LeftTitle(ratingKey: "e11", showRatingKey: "show", positionSecs: 2, durationSecs: 1_000, finished: false))
        #expect(follower.settle())
        center.left(sitting("e12"))
        center.landed("e12")
        #expect(follower.settle())
    }

    @Test func aPageOnlyScrollsForAViewerWhoMovedOn() {
        let center = RecentPlayback()
        var bookmark = PlaybackBookmark(center: center)
        center.left(sitting("e11", finished: false))
        let same = bookmark.take(inShow: "show")
        #expect(!same.movedOn(to: "e11"))
        center.left(sitting("e11"))
        center.shrank(sitting("e12", finished: false))
        let next = bookmark.take(inShow: "show")
        #expect(next.movedOn(to: "e12"))
    }
}

struct HomeAfterPlaybackTests {
    private let film = DetailFixtures.item(["ratingKey": "film", "type": "movie", "duration": 6_000_000, "viewOffset": 1_200_000])
    private var buckets: HomeBuckets {
        HomeBuckets(
            continueWatching: [film, Binge.episode(1, season: 1, offsetMs: 600_000)],
            onDeck: [DetailFixtures.item(["ratingKey": "other", "type": "episode", "grandparentRatingKey": "another"])],
            recent: [Binge.episode(1, season: 1), Binge.episode(2, season: 1)]
        )
    }

    @Test func theShowsCardMovesOnWithTheViewer() {
        var second = Binge.left(2, season: 1, minutes: 50, at: 700)
        second = LeftTitle(
            ratingKey: second.ratingKey, seasonRatingKey: "s1", showRatingKey: "show", positionSecs: 700, durationSecs: 2_400,
            finished: false, at: second.at, item: Binge.episode(2, season: 1)
        )
        let after = buckets.applying([Binge.left(1, season: 1, minutes: 40, next: Binge.episode(2, season: 1)), second])
        #expect(after.continueWatching.map(\.id) == ["e12", "film"])
        #expect(after.continueWatching.first?.positionSecs == 700)
        #expect(after.recent.map(\.isWatched) == [true, false])
    }

    @Test func aFinishedEpisodeGivesWayToTheNextInUpNext() {
        let after = buckets.applying([Binge.left(1, season: 1, minutes: 40, next: Binge.episode(2, season: 1))])
        let arrangement = HomeArrangement(buckets: after)
        #expect(arrangement.shelf(for: .continueWatching).map(\.id) == ["film"])
        #expect(arrangement.shelf(for: .upNext).map(\.id) == ["other", "e12"])
    }

    @Test func aFinishedFilmOrShowLeaves() {
        let watched = LeftTitle(ratingKey: "film", positionSecs: 5_900, durationSecs: 6_000, finished: true, at: Binge.start)
        let after = buckets.applying([watched, Binge.left(1, season: 1, minutes: 40, isLast: true)])
        #expect(after.continueWatching.isEmpty)
        #expect(after.onDeck.map(\.id) == ["other"])
    }

    @Test func aFinishedEpisodeWhoseNextIsUnknownWaitsForTheServer() {
        #expect(buckets.applying([Binge.left(1, season: 1, minutes: 40)]).continueWatching.map(\.id) == ["film", "e11"])
    }
}
