import Foundation
import Testing
@testable import CrucibleCore

private func book(_ name: String = UUID().uuidString) -> CoverBook {
    CoverBook(store: ChoiceStore(defaults: UserDefaults(suiteName: "covers-\(name)")!, profile: { "sam" }))
}

private let show = CoverSubject(id: "server/40", isWatched: false)
private let unseen = CoverSubject(id: "server/41", title: "server/40", isWatched: false)
private let seen = CoverSubject(id: "server/42", title: "server/40", isWatched: true)
private let movie = CoverSubject(id: "server/7", isWatched: false)

struct CoverRulesTests {
    @Test func nothingIsCoveredUntilTheViewerAsks() {
        let book = book()
        #expect(book.preset == .everythingShown)
        for topic in CoverTopic.allCases {
            #expect(!book.covers(topic, of: unseen) && !book.covers(topic, of: movie))
        }
    }

    @Test func aRuleWaitsForTheTitleToBeWatchedOrDoesNot() {
        let book = book()
        book.set(.untilWatched, for: .episodeTitles)
        #expect(book.covers(.episodeTitles, of: unseen) && !book.covers(.episodeTitles, of: seen))
        book.set(.always, for: .episodeTitles)
        #expect(book.covers(.episodeTitles, of: unseen) && book.covers(.episodeTitles, of: seen))
        #expect(!book.covers(.episodeSynopses, of: unseen))
    }

    @Test func everyPresetIsRecognisedAndOneTopicOfItsOwnBreaksIt() {
        let book = book()
        for preset in CoverPreset.allCases {
            book.apply(preset)
            #expect(book.preset == preset)
            for topic in CoverTopic.allCases { #expect(book.rule(for: topic) == preset.rule(for: topic) && topic.rules.contains(preset.rule(for: topic))) }
        }
        book.set(.always, for: .scores)
        #expect(book.preset == nil)
        #expect(CoverCopy.summary(in: book) == CoverCopy.custom)
    }

    @Test func theViewersOwnStarsAreEitherShownOrNot() {
        #expect(CoverTopic.stars.rules == [.shown, .always])
        let book = book()
        book.set(.untilWatched, for: .stars)
        #expect(book.rule(for: .stars) == .shown)
    }

    @Test func aShowsAnswerCountsForItsEpisodesAndNoOther() {
        let book = book()
        book.set(.shield, for: show)
        #expect(book.exception(for: unseen) == .shield)
        for topic in CoverTopic.allCases { #expect(book.covers(topic, of: unseen) == CoverTopic.episodeDetails.contains(topic)) }
        #expect(!book.covers(.episodeTitles, of: seen) && !book.covers(.episodeTitles, of: movie))
        book.apply(.everythingCovered)
        book.set(.open, for: show)
        #expect(!book.coversAnything(of: unseen) && book.coversAnything(of: movie))
        #expect(book.exceptionCount == 1)
        book.forgetExceptions()
        #expect(book.exceptionCount == 0 && book.coversAnything(of: unseen))
    }

    @Test func blurringEverythingAboutATitleLeavesItsStars() {
        let book = book()
        book.set(.covered, for: movie)
        for topic in CoverTopic.allCases { #expect(book.covers(topic, of: movie) == (topic != .stars)) }
        #expect(!book.covers(.scores, of: CoverSubject(id: movie.id, isWatched: true)))
    }

    @Test func everythingCoveredNeverCoversAnAlwaysOpenTitle() {
        for exception in [CoverException?.none] + CoverException.allCases.map(Optional.some) {
            for preset in CoverPreset.allCases {
                let book = book()
                book.apply(preset)
                book.set(exception, for: movie)
                if exception == .open || (exception == nil && preset == .everythingShown) { #expect(!book.coversAnything(of: movie)) }
                if exception == .covered || preset == .everythingCovered && exception != .open { #expect(book.covers(.scores, of: movie)) }
            }
        }
    }
}

struct CoverRevealTests {
    @Test func showingOneThingLeavesTheRestCovered() {
        let book = book()
        book.apply(.everythingCovered)
        #expect(!book.isOpenForNow(movie))
        book.open(.scores, of: movie)
        #expect(!book.covers(.scores, of: movie) && book.covers(.votes, of: movie) && book.covers(.scores, of: show))
        #expect(book.isOpenForNow(movie))
        book.close(movie)
        #expect(book.covers(.scores, of: movie) && !book.isOpenForNow(movie))
    }

    @Test func showingEverythingAboutAShowShowsItsEpisodes() {
        let book = book()
        book.apply(.noSpoilers)
        book.openAll(of: unseen)
        #expect(!book.coversAnything(of: unseen) && book.covers(.episodeTitles, of: CoverSubject(id: "server/43", title: "server/40", isWatched: false)))
        book.openAll(of: show)
        #expect(!book.covers(.episodeTitles, of: CoverSubject(id: "server/43", title: "server/40", isWatched: false)))
    }

    @Test func aNewRuleOrANewAnswerCoversWhatWasShown() {
        let book = book()
        book.set(.untilWatched, for: .scores)
        book.open(.scores, of: movie)
        book.set(.always, for: .scores)
        #expect(book.covers(.scores, of: movie))
        book.openAll(of: movie)
        book.set(.covered, for: movie)
        #expect(book.covers(.scores, of: movie))
    }

    @Test func aTitleMetOnTraktFollowsTheViewersOwnCopy() {
        let book = book()
        let trakt = CoverSubject(TraktCommunitySubject.show(id: 9, slug: nil))
        book.apply(.ownOpinion)
        #expect(book.covers(.scores, of: trakt))
        book.know(trakt, as: CoverSubject(id: "server/40", isWatched: true))
        #expect(!book.covers(.scores, of: trakt))
        book.know(trakt, as: show)
        book.open(.scores, of: trakt)
        #expect(!book.covers(.scores, of: show))
        book.set(.open, for: trakt)
        #expect(book.exception(for: show) == .open)
    }

    @Test func aRevealedPulseShowsTheScoreAndTheVotes() {
        let book = book()
        let subject = TraktCommunitySubject.movie(id: 3, slug: nil)
        book.apply(.ownOpinion)
        book.openPulse(of: subject)
        #expect(!book.covers(.scores, of: CoverSubject(subject)) && !book.covers(.votes, of: CoverSubject(subject)) && book.coversComments(on: subject))
        book.openComments(on: subject)
        book.openSentiments(of: subject)
        #expect(!book.coversAnything(of: CoverSubject(subject)))
    }
}

struct ChoiceStoreTests {
    private static func store(_ profile: String = "sam", suite: String = UUID().uuidString) -> ChoiceStore {
        ChoiceStore(defaults: UserDefaults(suiteName: "choices-\(suite)")!, profile: { profile })
    }

    @Test func aProfileKeepsItsOwnChoicesOverALaunch() {
        let suite = UUID().uuidString
        Self.store(suite: suite).set("always", for: "cover.scores")
        #expect(Self.store(suite: suite).value("cover.scores") == "always")
        #expect(Self.store("kid", suite: suite).value("cover.scores") == nil)
    }

    @Test func aClockSetBackDoesNotLoseANewerChoice() {
        let store = Self.store()
        store.set("always", for: "cover.scores", now: Date(timeIntervalSince1970: 2_000))
        store.set("shown", for: "cover.scores", now: Date(timeIntervalSince1970: 1_000))
        #expect(store.all["cover.scores"] == Choice(value: "shown", changed: 2_000_001))
    }

    @Test func theLaterOfTwoDevicesWinsAndATakenBackChoiceIsAChoiceToo() {
        let store = Self.store()
        store.set("always", for: "cover.scores", now: Date(timeIntervalSince1970: 10))
        store.adopt(["cover.scores": Choice(value: "shown", changed: 9_000)])
        #expect(store.value("cover.scores") == "always" && store.later(than: ["cover.scores": Choice(value: "shown", changed: 9_000)]).count == 1)
        store.adopt(["cover.scores": Choice(value: nil, changed: 11_000)])
        #expect(store.value("cover.scores") == nil && store.later(than: ["cover.scores": Choice(value: nil, changed: 11_000)]).isEmpty)
    }

    /// Whatever two devices choose, in whatever order they reach the server, both end up with the same choices and owe nothing.
    @Test func devicesThatTradeChoicesAlwaysAgree() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let devices = [Self.store(), Self.store()]
            var server: [String: Choice] = [:]
            func exchange(_ device: ChoiceStore) {
                for (name, choice) in device.later(than: server) where choice.changed > (server[name]?.changed ?? 0) { server[name] = choice }
                device.adopt(server)
            }
            for _ in 0..<12 {
                let device = devices.randomElement(using: &random)!
                if Bool.random(using: &random) {
                    let value = ["shown", "always", "untilWatched", nil].randomElement(using: &random)!
                    device.set(value, for: "cover.\(Int.random(in: 0..<3, using: &random))", now: Date(timeIntervalSince1970: Double.random(in: 1...40, using: &random)))
                } else {
                    exchange(device)
                }
            }
            for _ in 0..<3 { devices.forEach(exchange) }
            #expect(devices[0].all.mapValues(\.value) == devices[1].all.mapValues(\.value))
            #expect(devices.allSatisfy { $0.later(than: server).isEmpty })
        }
    }

    @Test func aTitlesNameIsOneTheServerTakes() {
        let defaults = UserDefaults(suiteName: "choices-\(UUID().uuidString)")!
        let store = ChoiceStore(defaults: defaults, profile: { "sam" })
        let long = CoverSubject(id: "server é|/" + String(repeating: "9", count: 400), isWatched: false)
        CoverBook(store: store).set(.open, for: long)
        let name = store.all.keys.first ?? ""
        #expect(name.count <= 160 && name.range(of: "^[A-Za-z0-9._/:-]+$", options: .regularExpression) != nil)
        #expect(CoverBook(store: store).exception(for: long) == .open)
    }

    @Test func aDevicesOldSpoilerShieldBecomesTheShowsAnswer() throws {
        let defaults = try #require(UserDefaults(suiteName: "choices-\(UUID().uuidString)"))
        defaults.set([String](), forKey: "spoiler_shield.sam")
        #expect(ChoiceStore(defaults: defaults, profile: { "sam" }).all.isEmpty)
        #expect(defaults.object(forKey: "spoiler_shield.sam") == nil)
    }

    @Test func signingOutForgetsEveryProfile() {
        let suite = UUID().uuidString
        Self.store(suite: suite).set("always", for: "cover.scores")
        let kid = Self.store("kid", suite: suite)
        kid.set("shown", for: "cover.votes")
        kid.forgetAll()
        #expect(kid.all.isEmpty && Self.store(suite: suite).all.isEmpty)
    }
}

struct CoverDisguiseTests {
    @Test(arguments: ["Winter is coming, and Ned Stark dies.", "Der Zug fährt 1912 ab", "冬がやってくる", "모든 것이 끝난다", "Она умирает", "👩‍👩‍👧 love it ❤️"])
    func wordsKeepTheirShapeAndNothingElse(_ text: String) {
        let disguised = CoverDisguise.words(like: text)
        #expect(disguised.count == text.count)
        #expect(disguised.map(\.isWhitespace) == text.map(\.isWhitespace))
        #expect(CoverDisguise.words(like: text) == disguised)
        let words = Set(text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).filter { $0.count > 2 })
        #expect(words.isDisjoint(with: Set(disguised.split(whereSeparator: { !$0.isLetter && !$0.isNumber }))))
        #expect(!disguised.contains("❤️") && !disguised.contains("👩‍👩‍👧"))
    }

    @Test func aScoreIsTheSameForEveryTitleOfASource() {
        for source in TraktScore.Source.allCases {
            let low = TraktScore(source: source, value: 1, votes: 5, link: URL(string: "https://example.com"))
            let high = TraktScore(source: source, value: 9, votes: 900_000, link: nil)
            #expect(low.disguised == high.disguised && low.disguised.link == nil)
        }
    }

    @Test func aCoveredPictureKeepsItsPath() {
        let marked = CoveredPicture.mark("/library/metadata/4/thumb/17")
        #expect(CoveredPicture.mark(marked) == marked)
        #expect(CoveredPicture.resolve(marked) == ("/library/metadata/4/thumb/17", true))
        #expect(CoveredPicture.resolve("/library/metadata/4/thumb/17") == ("/library/metadata/4/thumb/17", false))
    }
}

struct CoveredCommunityTests {
    private func comment(spoiler: Bool = false, text: String = "Gorgeous to look at, a little slow in the middle.") throws -> TraktComment {
        try JSONDecoder().decode(TraktComment.self, from: Data(CommunityFixtures.comment(text: text, spoiler: spoiler).utf8))
    }

    private func snapshot(score: Double, counts: [Int]) throws -> TraktCommunity.Snapshot {
        TraktCommunity.Snapshot(
            subject: .movie(id: 77, slug: nil), stats: nil, score: TraktScore(source: .trakt, value: score, votes: 1200, link: nil),
            distribution: TraktRatingDistribution(counts: counts),
            sentiments: TraktSentiments(good: [.init(text: "The twist")], bad: [.init(text: "Slow pacing")], commentCount: 40, analyzedAt: nil),
            watching: [], comments: [try comment()], commentCount: 1
        )
    }

    @Test func whatIsCoveredIsNobodys() throws {
        let book = book()
        let liked = try snapshot(score: 9.1, counts: [1, 1, 1, 1, 1, 1, 1, 1, 40, 60])
        let hated = try snapshot(score: 2.4, counts: [60, 40, 1, 1, 1, 1, 1, 1, 1, 1])
        #expect(CoveredCommunity(liked, book: book).snapshot == liked && CoveredCommunity(liked, book: book).pulseCover == nil)
        book.apply(.ownOpinion)
        let covered = CoveredCommunity(liked, book: book)
        #expect(covered == CoveredCommunity(hated, book: book))
        #expect(covered.coversScore && covered.coversVotes && covered.coversSentiments && covered.pulseCover == CoverCopy.spokenScores)
        book.open(.scores, of: CoverSubject(liked.subject))
        #expect(CoveredCommunity(liked, book: book).snapshot.score == liked.score)
        #expect(CoveredCommunity(liked, book: book).pulseCover == CoverCopy.cover(.votes))
    }

    @Test func aCommentIsCoveredByItsWriterOrByTheViewer() throws {
        let plain = try comment(), spoiler = try comment(spoiler: true), inline = try comment(text: "It ends [spoiler]badly[/spoiler] for him")
        #expect(plain.cover(isRevealed: false, areCommentsCovered: false) == nil)
        #expect(spoiler.cover(isRevealed: false, areCommentsCovered: false) == .spoiler)
        #expect(spoiler.cover(isRevealed: true, areCommentsCovered: false) == nil)
        #expect(spoiler.cover(isRevealed: true, areCommentsCovered: true) == .comments)
        #expect(!plain.hidesSomething(isRevealed: false, areCommentsCovered: false) && plain.hidesSomething(isRevealed: true, areCommentsCovered: true))
        #expect(inline.cover(isRevealed: false, areCommentsCovered: false) == nil && inline.hidesSomething(isRevealed: false, areCommentsCovered: false))
        #expect(plain.disguised(by: .comments).authorRating == nil && plain.disguised(by: .spoiler).authorRating == 8)
        #expect(!plain.disguised(by: .comments).text.contains("Gorgeous"))
        let spoken = TraktCommunityCopy.accessibilityLabel(plain, hidingSpoilers: false, areCommentsCovered: true)
        #expect(!spoken.contains("Gorgeous") && !spoken.contains(TraktCommunityCopy.authorRating(8)) && spoken.contains(CommentCover.comments.title))
    }
}

/// What screens draw reads the one shared book, so these run one after another and leave it as it was.
@MainActor
@Suite(.serialized)
struct CoveredTitleTests {
    private static let showKey = "cover-show"

    private func episode(watched: Bool) throws -> PlexMetadata {
        try JSONDecoder().decode(PlexMetadata.self, from: Data("""
        {"ratingKey":"cover-episode","type":"episode","title":"The Red Wedding","summary":"Robb dies.","grandparentTitle":"Halcyon","grandparentRatingKey":"\(Self.showKey)",
         "parentIndex":3,"index":9,"thumb":"/library/metadata/9/thumb/1","viewCount":\(watched ? 1 : 0),"userRating":9}
        """.utf8))
    }

    private var show: CoverSubject { CoverSubject(plexKey: Self.showKey, isWatched: false) }

    @Test func anEpisodeGoesByItsNumberUntilItIsWatched() throws {
        CoverBook.shared.set(.shield, for: show)
        defer { CoverBook.shared.set(nil, for: show) }
        let unseen = try episode(watched: false), seen = try episode(watched: true)
        #expect(unseen.visibleTitle == CoverCopy.episode(9) && seen.visibleTitle == "The Red Wedding")
        #expect(unseen.visibleSynopsis?.isCovered == true && unseen.visibleSynopsis?.text != "Robb dies." && unseen.plainSynopsis == nil)
        #expect(seen.visibleSynopsis == CoverableText("Robb dies."))
        #expect(unseen.visibleThumb.map(CoveredPicture.resolve)?.isCovered == true && unseen.plainThumb == nil && seen.plainThumb == "/library/metadata/9/thumb/1")
        let metadata = PlaybackRequest(item: unseen).metadata
        #expect(metadata?.title == CoverCopy.episode(9) && metadata?.posterPath == nil)
        CoverBook.shared.openAll(of: show)
        #expect(unseen.visibleTitle == "The Red Wedding")
    }

    @Test func aPlayInTheHistoryIsNamedByItsNumbersOnlyWhenTitlesAreAlwaysBlurred() {
        let rule = CoverBook.shared.rule(for: .episodeTitles)
        defer { CoverBook.shared.set(rule, for: .episodeTitles) }
        let play = HistoryFixtures.item(key: "cover-play", type: "episode", title: "The Red Wedding", grandparentTitle: "Halcyon", parentIndex: 3, index: 9)
        let shown = play.row.subtitle
        CoverBook.shared.set(.untilWatched, for: .episodeTitles)
        #expect(play.row.subtitle == shown)
        CoverBook.shared.set(.always, for: .episodeTitles)
        #expect(shown.hasPrefix(play.row.subtitle) && !play.row.subtitle.contains(play.title))
    }

    @Test func theRateButtonSaysThereIsARatingWithoutSayingWhich() throws {
        let rating = try #require(UserRating(halfStars: 9))
        #expect(UserRatingCopy.actionTitle(for: rating, isCovered: true) == UserRatingCopy.rated)
        #expect(UserRatingCopy.actionTitle(for: nil, isCovered: true) == UserRatingCopy.rate)
        #expect(!UserRatingCopy.accessibilityLabel(for: rating, isCovered: true).contains(rating.spokenText))
    }

    @Test func everyPlatformsSettingsHaveThePage() {
        for platform in [SettingsPlatform.phone, .tv, .linux] {
            #expect(SettingsCatalog.entries(on: platform).contains { $0.item == .destination(.covers) })
            #expect(SettingsCatalog.search("spoiler", on: platform).contains { $0.item == .destination(.covers) })
        }
    }
}
