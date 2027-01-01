import Foundation
import Testing

@testable import CrucibleCore

@Suite("The timetable of a library channel")
struct LibraryChannelScheduleTests {
    private typealias Reel = LibraryChannelSchedule.Reel
    private static let week = LibraryChannelSchedule.week
    /// Monday 4 January 2027, 09:00 UTC.
    private static let monday = Date(timeIntervalSince1970: 1_799_053_200)

    private func films(_ count: Int) -> [Reel] {
        (0..<count).map { Reel(id: "f\($0)", length: 5000 + Double(($0 * 977) % 4200)) }
    }

    private func episodes(_ show: String, _ count: Int, length: Double = 1320) -> [Reel] {
        (0..<count).map { Reel(id: "\(show).\($0)", length: length + Double($0 % 7) * 11, show: show) }
    }

    private func wholeWeek(_ reels: [Reel], _ order: LibraryChannelSchedule.Order, channel: String = "c", from start: Date = monday) -> [LibraryChannelSchedule.Airing] {
        LibraryChannelSchedule.airings(channel: channel, reels: reels, order: order, in: DateInterval(start: start, duration: Self.week))
    }

    @Test func theWeekBeginsOnMonday() {
        let calendar = { var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!; return calendar }()
        #expect(calendar.component(.weekday, from: Self.monday) == 2)
        #expect(LibraryChannelSchedule.week(of: Self.monday.timeIntervalSince1970) == LibraryChannelSchedule.week(of: Self.monday.timeIntervalSince1970 - 1) + 1)
    }

    @Test(arguments: [12, 13, 40, 107, 900])
    func aWeekOfFilmsHasNoGapAndClosesExactly(count: Int) throws {
        let airings = wholeWeek(films(count), .shuffled)
        #expect(zip(airings, airings.dropFirst()).allSatisfy { abs($0.end - $1.start) < 0.001 })
        #expect(abs(try #require(airings.first).start - Self.monday.timeIntervalSince1970) < 0.01)
        #expect(abs(try #require(airings.last).end - Self.monday.timeIntervalSince1970 - Self.week) < 0.01)
        #expect(airings.allSatisfy { abs($0.end - $0.start - $0.reel.length) < 30 })
        #expect(zip(airings, airings.dropFirst()).allSatisfy { $0.reel.id != $1.reel.id })
    }

    @Test func everyFilmComesOnceBeforeAnyComesAgain() {
        let airings = wholeWeek(films(40), .shuffled)
        #expect(Set(airings.prefix(40).map(\.reel.id)).count == 40)
        #expect(airings.prefix(40).map(\.reel.id) != airings.dropFirst(40).prefix(40).map(\.reel.id))
    }

    @Test(arguments: [12, 30, 61])
    func noFilmComesBackSoonAfterItWasOn(count: Int) {
        let ids = wholeWeek(films(count), .shuffled).map(\.reel.id)
        for (index, id) in ids.enumerated() {
            #expect(!ids[(index + 1)...].prefix(count / 3).contains(id), "\(id) is on again within \(count / 3) films")
        }
    }

    @Test func aShowRunsInOrderAndBeginsSomewhereElseEachWeek() throws {
        let show = episodes("s", 180)
        let first = wholeWeek(show, .inOrder), second = wholeWeek(show, .inOrder, from: Self.monday.addingTimeInterval(Self.week))
        let places = first.compactMap { Int($0.reel.id.dropFirst(2)) }
        #expect(zip(places, places.dropFirst()).allSatisfy { $1 == ($0 + 1) % 180 })
        #expect(first.first?.reel != second.first?.reel)
        #expect(first.allSatisfy { abs($0.end - $0.start - $0.reel.length) < 8 })
    }

    @Test func showsTakeTurnsTwoEpisodesAtATime() {
        let airings = wholeWeek(episodes("a", 60) + episodes("b", 30) + episodes("c", 24), .pairs)
        let shows = airings.dropLast().compactMap(\.reel.show)
        for start in stride(from: 0, to: shows.count - 3, by: 2) {
            #expect(shows[start] == shows[start + 1])
            #expect(shows[start + 1] != shows[start + 2])
        }
        for show in ["a", "b", "c"] {
            let own = airings.filter { $0.reel.show == show }.compactMap { Int($0.reel.id.dropFirst(2)) }
            let count = ["a": 60, "b": 30, "c": 24][show]!
            #expect(zip(own, own.dropFirst()).allSatisfy { $1 == ($0 + 1) % count })
        }
    }

    @Test func anyWindowSeesTheSameProgramme() {
        let reels = films(60), whole = wholeWeek(reels, .shuffled)
        let evening = DateInterval(start: Self.monday.addingTimeInterval(2 * 86_400 + 37_123), duration: 4 * 3600)
        let part = LibraryChannelSchedule.airings(channel: "c", reels: reels.shuffled(), order: .shuffled, in: evening)
        #expect(part == whole.filter { $0.end > evening.start.timeIntervalSince1970 && $0.start < evening.end.timeIntervalSince1970 })
        #expect(!part.isEmpty)
    }

    @Test func nothingIsMissingWhereOneWeekMeetsTheNext() {
        let boundary = Self.monday.addingTimeInterval(Self.week)
        let airings = LibraryChannelSchedule.airings(channel: "c", reels: films(30), order: .shuffled, in: DateInterval(start: boundary.addingTimeInterval(-7200), duration: 14_400))
        #expect(zip(airings, airings.dropFirst()).allSatisfy { abs($0.end - $1.start) < 0.001 })
        #expect(airings.contains { abs($0.start - boundary.timeIntervalSince1970) < 0.01 })
    }

    @Test func aNewFilmLeavesMostOfTheWeekInPlace() {
        let before = wholeWeek(films(107), .shuffled).map(\.reel.id)
        let after = wholeWeek(films(107) + [Reel(id: "new", length: 6100)], .shuffled).map(\.reel.id)
        #expect(after.filter { $0 != "new" }.prefix(before.count / 2).elementsEqual(before.prefix(before.count / 2)))
    }

    @Test func theProgrammeIsTheSameOnEveryDeviceAndInEveryVersion() {
        let airings = wholeWeek(films(20), .shuffled, channel: "decade.1980")
        #expect(airings.prefix(6).map(\.reel.id) == Self.keptProgramme, "\(airings.prefix(6).map(\.reel.id))")
    }

    private static let keptProgramme = ["f15", "f8", "f1", "f16", "f7", "f14"]

    @Test func titlesThatAreNoProgrammeAreLeftOut() {
        let reels = films(12) + [Reel(id: "trailer", length: 90), Reel(id: "season", length: 9 * 3600)]
        #expect(!wholeWeek(reels, .shuffled).contains { ["trailer", "season"].contains($0.reel.id) })
        #expect(wholeWeek([Reel(id: "trailer", length: 90)], .shuffled).isEmpty)
    }
}

@Suite("The channels a library gives")
struct LibraryChannelPickerTests {
    private let filmSection = LibrarySection(id: "1", title: "Films", kind: .movie)
    private let showSection = LibrarySection(id: "2", title: "Series", kind: .show)

    private func film(_ number: Int, year: Int = 1985, genres: [String] = ["Comedy"], title: String? = nil) -> LibraryChannelTitle {
        LibraryChannelTitle(ratingKey: "f\(number)", section: "1", kind: .movie, title: title ?? "Film \(number)", length: 6000, year: year, genres: genres)
    }

    private func show(_ number: Int, episodes: Int, seen: Int = 0, rating: Double = 5, genres: [String] = []) -> LibraryChannelTitle {
        LibraryChannelTitle(ratingKey: "s\(number)", section: "2", kind: .show, title: "Show \(number)", length: 1500, genres: genres, rating: rating,
                            episodes: episodes, seenEpisodes: seen)
    }

    @Test func aSmallLibraryGivesNoChannelItCannotFill() {
        #expect(LibraryChannelPicker.channels(libraries: [(filmSection, (0..<11).map { film($0) }), (showSection, [show(1, episodes: 19)])]).isEmpty)
    }

    @Test func aLibraryGivesItselfItsDecadesItsGenresAndItsShows() {
        let films = (0..<14).map { film($0) } + (14..<20).map { film($0, year: 1999, genres: ["Drama"]) }
        let channels = LibraryChannelPicker.channels(libraries: [(filmSection, films), (showSection, [show(1, episodes: 80), show(2, episodes: 8)])])
        #expect(channels.map(\.id) == ["films.1", "decade.1980", "filmgenre.comedy", "show.s1"])
    }

    @Test func aLibraryOfFightsIsAChannelButNoPartOfADecade() {
        let fights = (section: LibrarySection(id: "4", title: "Sports", kind: .movie, matchesTitles: false),
                      titles: (0..<40).map { LibraryChannelTitle(ratingKey: "u\($0)", section: "4", kind: .movie, title: "Fight \($0)", length: 9000, year: 2020, genres: ["Sport"]) })
        #expect(LibraryChannelPicker.channels(libraries: [fights]).map(\.id) == ["films.4"])
        #expect(LibraryChannelPicker.matchedFilms([fights]).isEmpty)
    }

    @Test func theSameFilmInTwoLibrariesCountsOnce() {
        let other = LibrarySection(id: "9", title: "Films 4K", kind: .movie)
        let films = (0..<8).map { film($0) }
        let copies = (0..<8).map { LibraryChannelTitle(ratingKey: "k\($0)", section: "9", kind: .movie, title: "Film \($0)", length: 6000, year: 1985, genres: ["Comedy"]) }
        #expect(LibraryChannelPicker.channels(libraries: [(filmSection, films), (other, copies)]).isEmpty)
    }

    @Test func aBigLibraryKeepsTheShowsTheViewerWatchesAndTheBestOnes() {
        let shows = (0..<60).map { show($0, episodes: 50, seen: $0 == 3 ? 4 : 0, rating: $0 == 3 ? 1 : Double($0) / 10) }
        let ids = LibraryChannelPicker.channels(libraries: [(showSection, shows)]).map(\.id)
        #expect(ids.count == 20)
        #expect(ids.contains("show.s3"))
        #expect(ids.contains("show.s59"))
        #expect(!ids.contains("show.s10"))
    }

    @Test func choicesAddRemoveAndRestore() throws {
        let defaults = try #require(UserDefaults(suiteName: "library-channels-\(UUID().uuidString)"))
        let given = [LibraryChannel(reel: .decade(1980), title: "1980s Movies"), LibraryChannel(reel: .show(ratingKey: "7"), title: "Seven")]
        var choices = LibraryChannelChoices()
        choices.remove(given[0])
        choices.add(LibraryChannel(reel: .collection(ratingKey: "44"), title: "Saturday Morning"))
        choices.save(server: "abc", defaults: defaults)
        #expect(LibraryChannelChoices.on(server: "abc", defaults: defaults).applied(to: given).map(\.id) == ["collection.44", "show.7"])
        #expect(LibraryChannelChoices.on(server: "other", defaults: defaults).applied(to: given) == given)
        choices.restore()
        #expect(choices.applied(to: given).map(\.id) == ["collection.44", "decade.1980", "show.7"])
        choices.add(given[1])
        #expect(choices.applied(to: given).map(\.id) == ["show.7", "collection.44", "decade.1980"])
    }

    @Test func aLibraryChannelIsNobodysCopy() {
        let own = LiveChannel(id: "library.a.filmgenre.comedy", source: LiveSourceID(kind: .library, key: "a"), title: "Comedy", stream: .library(LibraryChannel(reel: .filmGenre("Comedy"), title: "Comedy")))
        let free = LiveChannel(id: "plex.comedy", source: .plexFree, title: "Comedy", stream: .plexFree(partKey: "/x"))
        #expect(LiveChannelMerge.merge([own, free]).channels.count == 2)
    }
}

@Suite("Joining a library channel")
struct LibraryChannelJoinTests {
    private let start = Date(timeIntervalSince1970: 1_799_100_000)

    private func program(length: Double = 3000) -> LiveProgram {
        LiveProgram(id: "p", channelID: "c", title: "T", start: start, end: start.addingTimeInterval(length + 4), libraryTitle: LiveLibraryTitle(ratingKey: "1", showRatingKey: nil, length: length))
    }

    @Test func joinsInTheMiddleButShowsATitleThatJustBeganFromItsStart() {
        #expect(LivePlayback.joinPlace(in: program(), at: start.addingTimeInterval(1200)) == 1200)
        #expect(LivePlayback.joinPlace(in: program(), at: start.addingTimeInterval(60)) == 0)
        #expect(LivePlayback.joinPlace(in: program(), at: start.addingTimeInterval(-3)) == 0)
    }

    @Test func aTitleOnAChannelLeavesNoTraceAndSkipsNothing() {
        let request = LiveJoin(program: program(), title: LiveLibraryTitle(ratingKey: "1", showRatingKey: nil, length: 3000), at: 700).request
        #expect(request.isExtra && request.isOnChannel && !request.isEpisode)
        #expect(request.resumePosition == 700)
        #expect(request.metadata?.title == "T" && request.metadata?.duration == 3000)
    }

    @Test func oneTitleFollowsAnotherWhetherItEndedEarlyOrLate() {
        let ended = program()
        #expect(LivePlayback.joinDate(at: ended.end.addingTimeInterval(-20), following: ended) > ended.end)
        #expect(LivePlayback.joinDate(at: ended.end.addingTimeInterval(40), following: ended) == ended.end.addingTimeInterval(0.5))
        #expect(LivePlayback.joinDate(at: ended.start.addingTimeInterval(5), following: ended) > ended.end, "a title whose file is gone gives way too")
        let late = ended.end.addingTimeInterval(1500)
        #expect(LivePlayback.joinDate(at: late, following: ended) == late)
        #expect(LivePlayback.joinDate(at: late, following: nil) == late)
    }
}

@Suite("What the channels cost the server")
struct LibraryChannelShelfTests {
    /// Monday 4 January 2027, 20:00 UTC.
    private static let evening = Date(timeIntervalSince1970: 1_799_092_800)
    /// Libraries no other test hides, since which ones are shown is one setting for the whole process.
    private static let films = "/library/sections/902/all"
    private static let shows = "/library/sections/901/all"

    private func server() -> DetailStubServer {
        let server = DetailStubServer()
        server.reply(path: "/library/sections", body: ["MediaContainer": ["Directory": [
            ["key": "901", "title": "Shows", "type": "show", "agent": "tv.plex.agents.series"],
            ["key": "902", "title": "Films", "type": "movie", "agent": "tv.plex.agents.movie"],
        ]]])
        let films: [[String: Any]] = (0..<30).map {
            ["ratingKey": "f\($0)", "type": "movie", "title": "Film \($0)", "duration": 5_400_000 + $0 * 61_000, "year": 1984, "Genre": [["tag": "Comedy"]]]
        }
        server.reply(path: Self.films, query: "type=1", items: films.map { $0.merging(["summary": "About it", "thumb": "/thumb"]) { $1 } })
        server.reply(path: Self.films, query: "Container", items: films)
        for show in ["s1", "s2"] {
            let episodes: [[String: Any]] = (1...40).map {
                ["ratingKey": "\(show)e\($0)", "type": "episode", "title": "Part \($0)", "duration": 1_500_000, "index": $0, "parentIndex": 1, "summary": "Told"]
            }
            server.reply(path: Self.shows, query: "show.id=\(show)", items: episodes)
            server.reply(path: Self.shows, query: "id=\(show)e", items: episodes)
        }
        server.reply(path: Self.shows, query: "Container", items: ["s1", "s2"].map {
            ["ratingKey": $0, "type": "show", "title": "Show \($0)", "duration": 1_500_000, "leafCount": 40, "viewedLeafCount": 3, "year": 1999]
        })
        return server
    }

    private func guide(of server: DetailStubServer) async throws -> (LibraryChannelShelf, LibraryChannelSource, [LiveChannel]) {
        let shelf = LibraryChannelShelf(now: { Self.evening })
        let source = LibraryChannelSource(api: server.client, machineIdentifier: "0123456789abcdef", shelf: shelf)
        return (shelf, source, try await source.channels())
    }

    @Test func theChannelListReadsEachLibraryOnceAndNoEpisodes() async throws {
        let server = server()
        let (_, source, channels) = try await guide(of: server)
        #expect(channels.map(\.id) == ["library.01234567.films.902", "library.01234567.decade.1980", "library.01234567.filmgenre.comedy",
                                       "library.01234567.show.s1", "library.01234567.show.s2"])
        _ = try await source.channels()
        #expect(server.requests.count == 3)
    }

    @Test func aScreenOfTheGuideIsAHandfulOfRequestsAndTheSecondLookIsNone() async throws {
        let server = server()
        let (_, source, channels) = try await guide(of: server)
        let window = DateInterval(start: Self.evening, duration: 3 * 3600)
        let before = server.requests.count
        let programs = try await source.programs(for: channels.filter { !$0.id.hasSuffix("s2") }, in: window)
        #expect(server.requests.count - before == 3, "one show's episodes, its details and the films'")
        #expect(!server.requestedURLs.contains { $0.contains("show.id=s2") })
        let film = try #require(programs["library.01234567.films.902"]?.first)
        #expect(film.summary == "About it" && film.title.hasPrefix("Film") && film.libraryTitle?.showRatingKey == nil)
        let episode = try #require(programs["library.01234567.show.s1"]?.first)
        #expect(episode.title.hasPrefix("Part") && episode.episodeTitle == nil && episode.season == 1, "a show's own channel names its episodes")
        #expect(programs.values.allSatisfy { list in zip(list, list.dropFirst()).allSatisfy { abs($0.end.timeIntervalSince($1.start)) < 0.01 } })
        let settled = server.requests.count
        _ = try await source.programs(for: channels.filter { !$0.id.hasSuffix("s2") }, in: window)
        #expect(server.requests.count == settled)
    }

    @Test func theGuideAndThePlayerNameTheSameTitle() async throws {
        let server = server()
        let (shelf, source, channels) = try await guide(of: server)
        for channel in channels {
            let own = try #require(channel.libraryChannel)
            let listed = try await source.programs(for: [channel], in: DateInterval(start: Self.evening, duration: 60))[channel.id]?.first
            let on = try await shelf.program(on: own, channelID: channel.id, at: Self.evening, api: server.client)
            #expect(listed?.id == on?.id && listed != nil)
        }
    }

    @Test func theGuideNamesNoEpisodeTheViewerCovers() async throws {
        let server = server()
        let covers = CoverBook(store: ChoiceStore(defaults: UserDefaults(suiteName: "library-channels-covers")!, profile: { "sam" }))
        covers.apply(.noSpoilers)
        let shelf = LibraryChannelShelf(covers: covers)
        let channel = LibraryChannel(reel: .show(ratingKey: "s1"), title: "Show s1")
        let program = try #require(try await shelf.program(on: channel, channelID: "own", at: Self.evening, api: server.client))
        #expect(program.title == CoverCopy.episode(program.episode), "an episode goes by its number")
        covers.apply(.everythingShown)
        let shown = try #require(try await shelf.program(on: channel, channelID: "own", at: Self.evening, api: server.client))
        #expect(shown.title.hasPrefix("Part") && shown.id == program.id, "what is on stays the same")
    }
}

@Suite("How long a change of channel takes")
struct LiveChannelClockTests {
    @Test func aChangeIsReadOnceFromThePressToThePicture() {
        var clock = LiveChannelClock()
        let press = ContinuousClock.now
        #expect(clock.picture(of: "a", at: press) == nil)
        clock.press(at: press)
        #expect(clock.picture(of: "a", at: press + .milliseconds(420)) == 420)
        #expect(clock.picture(of: "a", at: press + .milliseconds(900)) == nil)
    }
}
