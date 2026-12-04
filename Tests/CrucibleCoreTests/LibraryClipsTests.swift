import Foundation
import Testing
@testable import CrucibleCore

@MainActor
struct LibraryClipsTests {
    private typealias F = HomeFixtures

    private func ms(_ minutes: Double) -> Int { Int(minutes * 60_000) }

    private func movie(_ key: String, minutes: Double, watchedMinutes: Double = 0, viewCount: Int = 0, fields: F.JSON = [:]) -> PlexMetadata {
        var json: F.JSON = ["duration": ms(minutes)]
        if watchedMinutes > 0 { json["viewOffset"] = ms(watchedMinutes) }
        if viewCount > 0 { json["viewCount"] = viewCount }
        json.merge(fields) { _, new in new }
        return F.item(key, fields: json)
    }

    private func episode(_ key: String, season: Int, number: Int, minutes: Double = 45, watchedMinutes: Double = 0, show: String = "s1") -> PlexMetadata {
        var json: F.JSON = ["duration": ms(minutes), "parentIndex": season, "index": number, "grandparentRatingKey": show, "grandparentTitle": "Show \(show)"]
        if watchedMinutes > 0 { json["viewOffset"] = ms(watchedMinutes) }
        return F.item(key, type: "episode", fields: json)
    }

    @Test func whereYouLeftOffEndsExactlyWhereYouStopped() throws {
        let film = movie("1", minutes: 110, watchedMinutes: 52)
        let clip = try #require(LibraryClips.clip(for: film, origin: .leftOff, day: 1))
        #expect(clip.end == Double(52 * 60))
        #expect(clip.start == Double(52 * 60) - LibraryClips.length)
        #expect(clip.origin == .leftOff)
    }

    @Test func aBarelyStartedTitleShowsWhatWasSeenAndNoMore() throws {
        let film = movie("1", minutes: 110, watchedMinutes: 0.5)
        let clip = try #require(LibraryClips.clip(for: film, origin: .leftOff, day: 1))
        #expect(clip.start == 0)
        #expect(clip.end == 30)
        #expect(LibraryClips.clip(for: movie("2", minutes: 110, watchedMinutes: 0.1), origin: .leftOff, day: 1) == nil)
    }

    @Test func anUnstartedTitleGivesAFirstActSceneThatHoldsForTheDay() throws {
        let film = movie("7", minutes: 120)
        let today = try #require(LibraryClips.clip(for: film, origin: .unwatched, day: 40))
        #expect(today.start >= 120 * 60 * 0.08)
        #expect(today.end <= 120 * 60 * 0.18)
        #expect(today.length == LibraryClips.length)
        #expect(LibraryClips.clip(for: film, origin: .unwatched, day: 40)?.start == today.start)
        let starts = Set((0 ..< 12).compactMap { LibraryClips.clip(for: film, origin: .unwatched, day: $0)?.start })
        #expect(starts.count > 6, "the scene moves from day to day")
    }

    @Test func aSceneStartsAfterTheIntroAndTheOpening() throws {
        let marked = movie("8", minutes: 40, fields: ["Marker": [["type": "intro", "startTimeOffset": 0, "endTimeOffset": ms(6)]]])
        for day in 0 ..< 20 {
            let clip = try #require(LibraryClips.clip(for: marked, origin: .nextEpisode, day: day))
            #expect(clip.start >= Double(6 * 60))
        }
        let short = try #require(LibraryClips.clip(for: movie("9", minutes: 12), origin: .unwatched, day: 3))
        #expect(short.start >= LibraryClips.pastTheOpening)
        #expect(short.end <= Double(12 * 60))
    }

    @Test func shortsAndTitlesWithoutARuntimeGiveNoClip() {
        #expect(LibraryClips.clip(for: movie("1", minutes: 8), origin: .unwatched, day: 1) == nil)
        #expect(LibraryClips.clip(for: F.item("2"), origin: .unwatched, day: 1) == nil)
        #expect(LibraryClips.clip(for: F.item("3", type: "show", fields: ["duration": ms(45)]), origin: .unwatched, day: 1) == nil)
        #expect(LibraryClips.clip(for: movie("4", minutes: 90, watchedMinutes: 20), origin: .unwatched, day: 1) == nil, "a started title is only ever cut where it was left")
    }

    @Test func onlyFilmsAndPilotsNobodyStartedCountAsNotSeenYet() {
        #expect(LibraryClips.isFirstWatch(movie("1", minutes: 90)))
        #expect(!LibraryClips.isFirstWatch(movie("2", minutes: 90, viewCount: 1)))
        #expect(!LibraryClips.isFirstWatch(movie("3", minutes: 90, watchedMinutes: 4)))
        #expect(LibraryClips.isFirstWatch(episode("4", season: 1, number: 1)))
        #expect(!LibraryClips.isFirstWatch(episode("5", season: 2, number: 3)), "a later episode would give the show away")
    }

    @Test func theFeedTakesEachKindInTurnAndNeverRepeatsATitle() {
        let continueWatching = [movie("c1", minutes: 100, watchedMinutes: 30), movie("c2", minutes: 100, watchedMinutes: 60)]
        let upNext = [episode("n1", season: 2, number: 4), episode("n2", season: 1, number: 2, show: "s2")]
        let unwatched = [movie("u1", minutes: 95), movie("u2", minutes: 105), movie("c1", minutes: 100, watchedMinutes: 30), episode("u3", season: 3, number: 1)]
        let clips = LibraryClips.feed(continueWatching: continueWatching, upNext: upNext, unwatched: unwatched, day: 9)
        #expect(clips.map(\.origin) == [.leftOff, .unwatched, .nextEpisode, .unwatched, .leftOff, .nextEpisode])
        #expect(Set(clips.map(\.id)).count == clips.count)
        #expect(Set(clips.filter { $0.origin == .unwatched }.map(\.id)) == ["u1", "u2"])
    }

    @Test func theDailyOrderOfUnwatchedTitlesChangesButHoldsWithinADay() {
        let unwatched = (1 ... 12).map { movie("u\($0)", minutes: 100) }
        let order = { (day: Int) in LibraryClips.feed(continueWatching: [], upNext: [], unwatched: unwatched, day: day).map(\.id) }
        #expect(order(3) == order(3))
        #expect(order(3) != order(4))
        #expect(LibraryClips.feed(continueWatching: [], upNext: [], unwatched: unwatched, day: 3, limit: 5).count == 5)
    }

    @Test func tonightsBudgetKeepsOnlyClipsThatCanPlayToTheEnd() {
        let nearlyDone = movie("1", minutes: 130, watchedMinutes: 110)
        let longFilm = movie("2", minutes: 150)
        let episode = episode("3", season: 1, number: 1, minutes: 28)
        let clips = LibraryClips.feed(continueWatching: [nearlyDone], upNext: [], unwatched: [longFilm, episode], budget: .halfHour, day: 2)
        #expect(clips.map(\.id) == ["1", "3"])
    }

    @Test func theDayTurnsAtFiveInTheMorning() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Helsinki")!
        let late = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 2))!
        let evening = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 21))!
        let morning = calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: 9))!
        #expect(LibraryClips.day(of: late, calendar: calendar) == LibraryClips.day(of: evening, calendar: calendar))
        #expect(LibraryClips.day(of: morning, calendar: calendar) == LibraryClips.day(of: evening, calendar: calendar) + 1)
    }

    @Test func theStreamStartsAtTheSceneAndNamesItsSession() throws {
        let clip = try #require(LibraryClips.clip(for: movie("42", minutes: 100, watchedMinutes: 30.51), origin: .leftOff, day: 1))
        let source = TopShelfBuilder.Source(serverURL: URL(string: "http://10.0.0.2:32400")!, token: "t", machineIdentifier: "m")
        let url = try #require(LibraryClips.stream(for: clip, source: source, session: "clip-a"))
        let query = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(url.path == "/video/:/transcode/universal/start.m3u8")
        #expect(query["path"] == "/library/metadata/42")
        #expect(query["offset"] == "\(Int(LibraryClips.streamStart(of: clip)))")
        #expect(query["session"] == "clip-a")
        #expect(query["X-Plex-Client-Profile-Extra"]?.isEmpty == false, "the server learns what this device plays, as it does for the player")
        #expect(query["subtitles"] == "none")
        #expect(LibraryClips.streamStart(of: clip) == clip.start.rounded(.down))
    }

    @Test func homeFeedsClipsFromItsRowsAndWhatWasJustAdded() async {
        let feed = HomeFeed(environment: HomeFeed.Environment(
            fetchHubs: { F.hubsContainer([]) },
            fetchRecentlyAdded: {
                F.metadataContainer([
                    F.raw("30", fields: ["duration": 6_000_000]),
                    F.raw("31", fields: ["duration": 6_000_000, "librarySectionID": 9]),
                    F.raw("32", fields: ["duration": 6_000_000, "viewCount": 2]),
                ])
            },
            loadSnapshot: { nil },
            saveSnapshot: { _ in },
            machineIdentifier: { "machine-1" },
            excludedLibraries: { [9] },
            now: { Date(timeIntervalSince1970: 1_000_000) }
        ))
        feed.apply(container: F.hubsContainer([
            F.hub("home.continue", [F.raw("1", fields: ["duration": 6_000_000, "viewOffset": 1_800_000])]),
        ]))
        let clips = await feed.clips()
        #expect(clips.map(\.id) == ["1", "30"])
        #expect(clips.first?.origin == .leftOff)
        #expect(clips.first?.end == 1_800)
    }

    @Test func aNumberFromTextIsStableAndSpread() {
        #expect(LibraryClips.unit("abc") == LibraryClips.unit("abc"))
        let values = (0 ..< 200).map { LibraryClips.unit("item\($0)") }
        #expect(values.allSatisfy { $0 >= 0 && $0 < 1 })
        #expect(values.filter { $0 < 0.5 }.count > 70)
        #expect(values.filter { $0 >= 0.5 }.count > 70)
    }
}
