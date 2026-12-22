import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import CrucibleCore

/// Every test here reads or writes what the viewer chose last, which is kept in one place, so they run one after another.
@MainActor
@Suite(.serialized)
struct AfterwordTests {
    private static let keys = ["view.comments.sort", "player.afterword.scope", "player.afterword.spoilers", "player.afterword.atCredits"]

    init() { Self.keys.forEach(UserDefaults.standard.removeObject) }

    private struct Rig {
        let script = TraktScript()
        let community: TraktCommunity
        let account: TraktAccount
        let subject = TraktCommunitySubject.movie(id: 1, slug: nil)

        @MainActor init(connected: Bool = true) async {
            let store = TraktTokenStore(keychain: .memory(), owner: { "player-afterword" })
            let client = TraktClient(transport: script.transport, tokens: store, sleep: { _ in }, clientID: { "client" })
            let defaults = UserDefaults(suiteName: "player-afterword-\(UUID().uuidString)")!
            account = TraktAccount(tokens: store, defaults: defaults, client: client)
            community = TraktCommunity(client: client, account: account, resolver: TraktResolver(storage: nil), defaults: defaults)
            guard connected else { return }
            script.queue("/users/settings", 200, #"{"user":{"username":"sam"}}"#)
            await account.connect(with: TraktFixtures.token())
        }

        func queue(_ ids: ClosedRange<Int>, sort: TraktCommentSort = .likes, pages: Int, spoiler: Bool = false) {
            let body = ids.map { CommunityFixtures.comment(id: $0, spoiler: spoiler) }.joined(separator: ",")
            script.queue("/movies/1/comments/\(sort.rawValue)", 200, "[\(body)]", headers: ["X-Pagination-Page-Count": "\(pages)"])
        }

        func comment(_ id: Int, spoiler: Bool = false, text: String = "Gorgeous to look at, a little slow in the middle.") -> TraktComment {
            try! JSONDecoder().decode(TraktComment.self, from: Data(CommunityFixtures.comment(id: id, text: text, spoiler: spoiler).utf8))
        }
    }

    /// Waits for what `condition` reads to come true, which a request answered in memory makes at once.
    private func settle(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    private func request(show: String? = "40", mediaType: String = "episode") -> PlaybackRequest {
        PlaybackRequest(
            ratingKey: "41", mediaType: mediaType, showRatingKey: show, seasonRatingKey: nil, resumePosition: 0,
            metadata: PlaybackMetadata(title: "Low Tide", showName: "Dry Season", seasonNumber: 2, episodeNumber: 5, posterPath: nil, duration: 2_400)
        )
    }

    // MARK: - Comments

    @Test func theOrderPickedLastIsTheOneTheNextListOpensIn() async {
        let rig = await Rig()
        #expect(TraktCommentFeed(subject: rig.subject, community: rig.community).sort == .likes)
        rig.queue(1...2, sort: .newest, pages: 1)
        let feed = TraktCommentFeed(subject: rig.subject, community: rig.community)
        feed.setSort(.newest)
        await settle { feed.state == .ready }
        #expect(feed.comments.map(\.id) == [1, 2])
        #expect(TraktCommentFeed(subject: rig.subject, community: rig.community).sort == .newest)
        #expect(UserDefaults.standard.string(forKey: "view.comments.sort") == "newest")
    }

    @Test func aSeedInAnotherOrderIsNotShown() async {
        let rig = await Rig()
        #expect(TraktCommentFeed(subject: rig.subject, seed: [rig.comment(9)], sort: .likes, community: rig.community).comments.map(\.id) == [9])
        #expect(TraktCommentFeed(subject: rig.subject, seed: [rig.comment(9)], sort: .oldest, community: rig.community).comments.isEmpty)
    }

    @Test func pagesFollowEachOtherWithoutRepeatingAComment() async {
        let rig = await Rig()
        rig.queue(1...20, pages: 2)
        rig.queue(20...25, pages: 2)
        let feed = TraktCommentFeed(subject: rig.subject, community: rig.community)
        feed.reload()
        await settle { feed.state == .ready }
        #expect(feed.hasMore && feed.comments.count == 20)
        feed.loadMore()
        feed.loadMore()
        await settle { !feed.hasMore }
        #expect(feed.comments.map(\.id) == Array(1...25))
        #expect(rig.script.paths().filter { $0 == "/movies/1/comments/likes" }.count == 2)
    }

    @Test func aPageThatDoesNotLoadKeepsTheCommentsAndCanBeAskedAgain() async {
        let rig = await Rig()
        rig.queue(1...20, pages: 2)
        let feed = TraktCommentFeed(subject: rig.subject, community: rig.community)
        feed.reload()
        await settle { feed.state == .ready }
        feed.loadMore()
        await settle { feed.isStuck }
        #expect(feed.isStuck && feed.state == .ready && feed.comments.count == 20)
        rig.queue(21...22, pages: 2)
        feed.loadMore()
        await settle { !feed.hasMore }
        #expect(feed.comments.count == 22 && !feed.isStuck)
    }

    @Test func aFirstPageThatDoesNotLoadSaysSo() async {
        let rig = await Rig()
        let feed = TraktCommentFeed(subject: rig.subject, community: rig.community)
        feed.reload()
        await settle { feed.state != .loading }
        guard case .failed = feed.state else {
            Issue.record("expected a failure, got \(feed.state)")
            return
        }
    }

    @Test func theListFollowsPostsAndRemovals() async {
        let rig = await Rig()
        rig.queue(1...3, pages: 1)
        let feed = TraktCommentFeed(subject: rig.subject, community: rig.community)
        feed.reload()
        await settle { feed.state == .ready }
        var changes: [TraktCommentFeed.Change] = []
        feed.onChange = { changes.append($0) }
        func post(_ change: TraktCommunity.Change) { NotificationCenter.default.post(name: .traktCommunityChanged, object: change) }
        post(.posted(rig.comment(50), subjectKey: rig.subject.key))
        post(.posted(rig.comment(51), subjectKey: "movie.999"))
        #expect(feed.comments.map(\.id) == [50, 1, 2, 3])
        post(.removed(2))
        #expect(feed.comments.map(\.id) == [50, 1, 3])
        post(.reactions(3))
        post(.reactions(99))
        #expect(changes == [.posted(50), .list, .comments([3])])
    }

    @Test func aSpoilerStaysCoveredUntilOpenedOrUntilNothingIsLeftToSpoil() async {
        let rig = await Rig()
        let covered = rig.comment(1, spoiler: true)
        let partly = rig.comment(2, text: "Loved it until [spoiler]the boat sinks[/spoiler] honestly.")
        let open = rig.comment(3)
        let feed = TraktCommentFeed(subject: rig.subject, seed: [covered, partly, open], sort: .likes, community: rig.community)
        #expect(feed.isHiding(covered) && feed.isHiding(partly) && !feed.isHiding(open))
        feed.open(1)
        #expect(!feed.isHiding(covered) && feed.isHiding(partly))
        var changes: [TraktCommentFeed.Change] = []
        feed.onChange = { changes.append($0) }
        feed.opensSpoilers = true
        #expect(!feed.isHiding(partly))
        #expect(changes == [.comments([1, 2])])
    }

    // MARK: - The afterword

    @Test func anEpisodeHasItsShowBesideItAndAMovieOnlyItself() async throws {
        let rig = await Rig(connected: false)
        let episode = try #require(Afterword(request: request(), api: TraktFixtures.api, community: rig.community, account: rig.account))
        #expect(episode.pages.map(\.scope) == [.title, .show])
        #expect(episode.pages.map(\.ratingKey) == ["41", "40"])
        #expect(episode.heading == "Dry Season")
        #expect(episode.subheading?.hasSuffix("Low Tide") == true)
        let movie = try #require(Afterword(request: request(show: nil, mediaType: "movie"), api: TraktFixtures.api, community: rig.community, account: rig.account))
        #expect(movie.pages.map(\.scope) == [.title] && movie.heading == "Low Tide" && movie.subheading == nil)
        #expect(Afterword(request: request(mediaType: PlaybackRequest.extraMediaType), api: TraktFixtures.api, community: rig.community, account: rig.account) == nil)
    }

    @Test func itOpensOnTheOneReadLast() async throws {
        let rig = await Rig(connected: false)
        let server = DetailStubServer()
        let first = try #require(Afterword(request: request(), api: server.client, community: rig.community, account: rig.account))
        #expect(first.page.scope == .title)
        first.show(.show)
        #expect(first.page.scope == .show)
        #expect(Afterword(request: request(), api: server.client, community: rig.community, account: rig.account)?.page.scope == .show)
        #expect(Afterword(request: request(show: nil, mediaType: "movie"), api: server.client, community: rig.community, account: rig.account)?.page.scope == .title)
    }

    @Test func withoutTraktTheRatingIsStillThere() async throws {
        let rig = await Rig(connected: false)
        let server = DetailStubServer()
        server.reply(path: "/library/metadata/41", body: ["MediaContainer": ["size": 1, "Metadata": [["ratingKey": "41", "type": "episode", "title": "Low Tide", "userRating": 7.0]]]])
        let afterword = try #require(Afterword(request: request(), api: server.client, community: rig.community, account: rig.account))
        afterword.load()
        #expect(afterword.page.community == .closed)
        await settle { afterword.page.rating != nil }
        #expect(afterword.page.rating?.halfStars == 7)
    }

    @Test func aRatingShowsAtOnceAndGoesBackWhenRefused() async throws {
        let rig = await Rig(connected: false)
        let server = DetailStubServer()
        server.reply(path: "/library/metadata/41", body: ["MediaContainer": ["size": 1, "Metadata": [["ratingKey": "41", "type": "episode", "title": "Low Tide", "userRating": 4.0]]]])
        let afterword = try #require(Afterword(request: request(), api: server.client, community: rig.community, account: rig.account))
        afterword.load()
        await settle { afterword.page.rating != nil }
        server.reply(path: "/:/rate", status: 404, body: [:])
        var refused = false
        afterword.onChange = { if $0 == .ratingRefused { refused = true } }
        afterword.rate(UserRating(halfStars: 9))
        #expect(afterword.page.rating?.halfStars == 9)
        await settle { refused }
        #expect(refused && afterword.page.rating?.halfStars == 4)
    }

    @Test func onlyTheTitlePlayingLosesItsSpoilerCoversAtTheCredits() async throws {
        let rig = await Rig(connected: false)
        let afterword = try #require(Afterword(request: request(), api: TraktFixtures.api, community: rig.community, account: rig.account))
        #expect(!afterword.lifts(afterword.pages[0]))
        afterword.isPastCredits = true
        #expect(afterword.lifts(afterword.pages[0]) && !afterword.lifts(afterword.pages[1]))
        afterword.showsSpoilers = false
        #expect(!afterword.lifts(afterword.pages[0]) && !Preferences.afterwordShowsSpoilers)
    }

    @Test func whatHappensAtTheCreditsIsRemembered() {
        #expect(Preferences.creditsAfterword == .button)
        Preferences.creditsAfterword = .opens
        #expect(Preferences.creditsAfterword == .opens)
        UserDefaults.standard.set("fireworks", forKey: "player.afterword.atCredits")
        #expect(Preferences.creditsAfterword == .button)
    }

    @Test func theCreditsAreEnteredAndLeftOnceEach() {
        var watch = CreditsWatch()
        #expect([false, true, true, false, false, true].map { watch.moved(inCredits: $0) } == [nil, .entered, nil, .left, nil, .entered])
    }

    @Test(arguments: [
        (absolute: 2_099.0, duration: 2_400.0, creditsStart: 2_100.0, reached: false),
        (absolute: 2_100.0, duration: 2_400.0, creditsStart: 2_100.0, reached: true),
        (absolute: 2_380.0, duration: 2_400.0, creditsStart: 2_390.0, reached: false),
        (absolute: 2_300.0, duration: 2_400.0, creditsStart: nil, reached: false),
        (absolute: 2_330.0, duration: 2_400.0, creditsStart: nil, reached: true),
        (absolute: 100.0, duration: 0.0, creditsStart: nil, reached: false),
    ] as [(absolute: Double, duration: Double, creditsStart: Double?, reached: Bool)])
    func theCreditsStartAtTheirMarkerOrInTheLastStretch(_ moment: (absolute: Double, duration: Double, creditsStart: Double?, reached: Bool)) {
        #expect(CreditsWatch.hasReached(absolute: moment.absolute, duration: moment.duration, creditsStart: moment.creditsStart) == moment.reached)
    }
}

struct RatingStandingTests {
    private func distribution(_ votes: [Int: Double]) throws -> TraktRatingDistribution {
        try #require(TraktRatingDistribution(raw: Dictionary(uniqueKeysWithValues: votes.map { ("\($0.key)", $0.value) })))
    }

    @Test func aRatingIsComparedWithTheSideThatHasMoreVotes() throws {
        let votes = try distribution([1: 5, 5: 15, 7: 20, 8: 40, 9: 15, 10: 5])
        #expect(votes.standing(of: 8) == .common)
        #expect(votes.standing(of: 10) == .above(95))
        #expect(votes.standing(of: 9) == .above(80))
        #expect(votes.standing(of: 5) == .below(80))
        #expect(votes.standing(of: 1) == .below(95))
    }

    @Test func nobodyIsAboveOrBelowEveryone() throws {
        let votes = try distribution([1: 1, 9: 1, 10: 100_000])
        #expect(votes.standing(of: 1) == .below(99))
        #expect(votes.standing(of: 9) == .below(99))
    }
}
