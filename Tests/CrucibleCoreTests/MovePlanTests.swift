@testable import CrucibleCore
import Foundation
import Testing

@Suite("Move plan")
struct MovePlanTests {
    private static func title(
        _ id: String, _ name: String, kind: String = "movie", year: Int? = 2020, section: String = "1", sites: [String] = [], original: String? = nil,
        show: String? = nil, season: Int? = nil, number: Int? = nil, last: Int? = nil, aired: String? = nil, guid: String? = nil,
        views: Int? = nil, at: Int? = nil, place: Int? = nil, stars: Double? = nil, files: [String] = [], length: Int? = nil
    ) throws -> HouseTitle {
        var row: [String: Any] = [
            "ratingKey": id, "type": kind, "title": name, "Guid": sites.map { ["id": $0] },
            "Media": files.map { ["Part": [["id": 1, "key": "", "file": $0]]] },
        ]
        let rest: [String: Any?] = [
            "year": year, "originalTitle": original, "grandparentRatingKey": show, "parentIndex": season, "index": number, "lastIndex": last, "originallyAvailableAt": aired,
            "guid": guid, "viewCount": views, "lastViewedAt": at, "viewOffset": place, "userRating": stars, "duration": length,
        ]
        for (name, value) in rest { if let value { row[name] = value } }
        let data = try JSONSerialization.data(withJSONObject: row)
        return try #require(HouseTitle(try JSONDecoder().decode(PlexMetadata.self, from: data), in: section))
    }

    private static func home(_ titles: [HouseTitle], _ lists: [HouseList] = []) -> Household { Household(titles: titles, lists: lists) }

    @Test func aFilmIsFoundByWhatTheSitesCallItWhateverItsNameIs() throws {
        let plan = MovePlan(
            from: Self.home([try Self.title("1", "Spirited Away", sites: ["tmdb://129"], views: 3, at: 100)]),
            to: Self.home([try Self.title("a", "Henkien kätkemä", year: 2001, sites: ["tmdb://129", "imdb://tt0245429"])])
        )
        #expect(plan.changes == [HouseChange(id: "a", views: (3, 3), at: 100)])
        #expect(plan.missing.isEmpty && plan.guesses.isEmpty && plan.shared == 1)
    }

    @Test func withoutTheSitesANameAndAYearWillDoAndTheViewerIsTold() throws {
        let old = Self.home([
            try Self.title("1", "Amélie (2001)", year: 2001, views: 1), try Self.title("2", "Solaris", year: 1972, views: 1),
            try Self.title("3", "Seven Samurai", year: 1954, views: 1), try Self.title("4", "Dune", year: 1984, views: 1),
        ])
        let new = Self.home([
            try Self.title("a", "Amelie", year: 2002), try Self.title("b", "Solaris", year: 2002),
            try Self.title("c", "Shichinin no samurai", year: 1954, original: "Seven Samurai"), try Self.title("d", "Dune", year: 1984),
            try Self.title("e", "Dune", year: 2021),
        ])
        let plan = MovePlan(from: old, to: new)
        #expect(Set(plan.changes.map(\.id)) == ["a", "c", "d"])
        #expect(plan.guesses.map(\.name) == ["Amélie (2001)", "Dune", "Seven Samurai"])
        #expect(plan.missing.map(\.name) == ["Solaris"])
        #expect(plan.missing.first?.reason == .absent(episodes: nil))
    }

    @Test func twoFilmsOfOneNameAndYearAreToldApartByTheSites() throws {
        let plan = MovePlan(
            from: Self.home([try Self.title("1", "Pinocchio", year: 2022, sites: ["imdb://tt4593060"], views: 1)]),
            to: Self.home([try Self.title("a", "Pinocchio", year: 2022, sites: ["imdb://tt1488589"])])
        )
        #expect(plan.changes.isEmpty)
        #expect(plan.missing.count == 1)
    }

    @Test func aTitleNoSiteKnowsIsFoundByItsFile() throws {
        let old = Self.home([
            try Self.title("1", "The Harbour at Night", year: nil, views: 1, files: ["D:\\Ours\\Summer\\The.Harbour_at.night-2009.avi"]),
            try Self.title("2", "Twice", year: nil, views: 1, files: ["/a/Birthday party.mkv"]), try Self.title("3", "Again", year: nil, views: 1, files: ["/b/Birthday party.mkv"]),
            try Self.title("4", "Disc", year: nil, views: 1, files: ["/a/title_t00.mkv"], length: 3_600_000),
            try Self.title("8", "Wedding", year: nil, views: 1, files: ["E:\\Wedding 2011\\part 1.mkv"]), try Self.title("9", "Crossing", year: nil, views: 1, files: ["E:\\Crossing 2012\\part 1.mkv"]),
            try Self.title("5", "Other Disc", year: nil, views: 1, files: ["/a/title_t01.mkv"], length: 3_600_000),
            try Self.title("6", "Solaris", year: 1972, sites: ["tmdb://593"], views: 1, files: ["/a/Solaris directors cut.mkv"]),
            try Self.title("7", "Stalker", year: 1979, sites: ["tmdb://1398"], views: 1, files: ["/a/Stalker.mkv"], length: 9_720_000),
        ])
        let new = Self.home([
            try Self.title("a", "the.harbour_at.night-2009", year: nil, files: ["/media/video/the.harbour_at.night-2009.avi"]),
            try Self.title("b", "Birthday party", year: nil, files: ["/media/video/Birthday party.mkv"]),
            try Self.title("d", "title_t00", year: nil, files: ["/media/title_t00.mkv"], length: 3_600_900),
            try Self.title("h", "part 1", year: nil, files: ["/media/Crossing 2012/part 1.mkv"]), try Self.title("i", "part 1", year: nil, files: ["/media/Wedding 2011/part 1.mkv"]),
            try Self.title("e", "title_t01", year: nil, files: ["/media/title_t01.mkv"], length: 5_400_000),
            try Self.title("f", "Solaris", year: 2002, sites: ["tmdb://2103"], files: ["/media/Solaris directors cut.mkv"]),
            try Self.title("g", "Stalkers", year: 2013, sites: ["tmdb://219990"], files: ["/media/Stalker.mkv"], length: 9_720_400),
        ])
        let plan = MovePlan(from: old, to: new)
        #expect(plan.changes.map(\.id) == ["a", "d", "i", "h", "g"])
        #expect(plan.guesses.isEmpty)
        #expect(plan.missing.map(\.name) == ["Again", "Other Disc", "Solaris", "Twice"])
    }

    @Test func anEpisodeNumberedOtherwiseIsFoundByItsFile() throws {
        let plan = MovePlan(
            from: Self.home([
                try Self.title("s", "Mushishi", kind: "show"),
                try Self.title("1", "Green Gathering", kind: "episode", show: "s", season: 2, number: 1, views: 1, files: ["/a/Mushishi - 27 - Green Gathering.mkv"]),
            ]),
            to: Self.home([
                try Self.title("t", "Mushishi", kind: "show"),
                try Self.title("a", "Green Gathering", kind: "episode", show: "t", season: 1, number: 27, files: ["/b/Mushishi - 27 - Green Gathering.mkv"]),
            ])
        )
        #expect(plan.changes.map(\.id) == ["a"])
        #expect(plan.missing.isEmpty)
    }

    @Test func anEpisodeIsFoundByItsPlaceInItsShow() throws {
        let old = Self.home([
            try Self.title("s", "Harbour", kind: "show", sites: ["tvdb://7"]),
            try Self.title("1", "Pilot", kind: "episode", show: "s", season: 1, number: 1, views: 1),
            try Self.title("2", "Second", kind: "episode", sites: ["tvdb://702"], show: "s", season: 1, number: 2, place: 60_000),
            try Self.title("3", "News of the day", kind: "episode", show: "s", aired: "2020-05-04", views: 1),
            try Self.title("4", "Gone", kind: "episode", show: "s", season: 4, number: 9, views: 1),
        ])
        let new = Self.home([
            try Self.title("S", "Harbor", kind: "show", sites: ["tvdb://7", "imdb://tt7"]),
            try Self.title("a", "Pilot", kind: "episode", sites: ["tvdb://799"], show: "S", season: 1, number: 1),
            try Self.title("b", "Second", kind: "episode", sites: ["tvdb://702"], show: "S", season: 1, number: 3),
            try Self.title("c", "Monday", kind: "episode", show: "S", aired: "2020-05-04"),
        ])
        let plan = MovePlan(from: old, to: new)
        #expect(Set(plan.changes.map(\.id)) == ["a", "b", "c"])
        #expect(plan.guesses.isEmpty)
        #expect(plan.missing == [MovePlan.Note(id: "s", name: "Harbour", year: 2020, reason: .absent(episodes: 1))])
    }

    @Test func aFileOfTwoEpisodesIsBothOfThem() throws {
        let show = try Self.title("s", "Harbour", kind: "show", sites: ["tvdb://7"])
        let single = [
            try Self.title("1", "One", kind: "episode", sites: ["tvdb://701"], show: "s", season: 1, number: 1, views: 1, at: 5),
            try Self.title("2", "Two", kind: "episode", sites: ["tvdb://702"], show: "s", season: 1, number: 2, views: 2, at: 9),
        ]
        let double = try Self.title("d", "One and Two", kind: "episode", sites: ["tvdb://701"], show: "s", season: 1, number: 1, last: 2)
        #expect(MovePlan(from: Self.home([show] + single), to: Self.home([show, double])).changes == [HouseChange(id: "d", views: (2, 2), at: 9)])

        let seen = try Self.title("d", "One and Two", kind: "episode", sites: ["tvdb://701"], show: "s", season: 1, number: 1, last: 2, views: 1, at: 3)
        let unseen = single.map { title in
            var title = title
            title.views = 0
            title.viewedAt = nil
            return title
        }
        #expect(Set(MovePlan(from: Self.home([show, seen]), to: Self.home([show] + unseen)).changes.map(\.id)) == ["1", "2"])
    }

    @Test func theOldAgentsNamesAreReadToo() throws {
        let plan = MovePlan(
            from: Self.home([try Self.title("1", "Heat", year: nil, guid: "com.plexapp.agents.imdb://tt0113277?lang=en", views: 1)]),
            to: Self.home([try Self.title("a", "Heat - Kuumat paikat", year: 1995, sites: ["imdb://tt0113277"])])
        )
        #expect(plan.changes.map(\.id) == ["a"])
    }

    @Test func everyCopyOfATitleHearsOfIt() throws {
        let plan = MovePlan(
            from: Self.home([try Self.title("1", "Dune", sites: ["imdb://tt1"], place: 500, stars: 8), try Self.title("2", "Dune", sites: ["imdb://tt1"], views: 1, at: 50)]),
            to: Self.home([try Self.title("a", "Dune", sites: ["imdb://tt1"]), try Self.title("b", "Dune 4K", sites: ["imdb://tt1"])])
        )
        #expect(plan.changes.map(\.id) == ["a", "b"])
        #expect(plan.changes.allSatisfy { $0.views?.all == 1 && $0.stars == 8 && $0.place == 500 && $0.at == 50 })
    }

    /// What a server knows of a film: how often it was watched, when last, where the viewer stopped and the stars.
    struct Known: Sendable {
        var views = 0
        var at: Int?
        var place = 0
        var stars: Double?
    }

    private static let meetings: [(old: Known, new: Known, change: HouseChange?)] = [
        (Known(views: 1, at: 100), Known(views: 1, at: 50), nil),
        (Known(views: 2, at: 100), Known(views: 1, at: 50), HouseChange(id: "a", views: (2, 1), at: 100)),
        (Known(views: 2, at: 50), Known(views: 1, at: 100), nil),
        (Known(at: 100, place: 9000), Known(at: 50, place: 3000), HouseChange(id: "a", place: 9000, at: 100)),
        (Known(at: 50, place: 9000), Known(at: 100, place: 3000), nil),
        (Known(views: 1, at: 100), Known(at: 50, place: 3000), HouseChange(id: "a", views: (1, 1), place: 0, at: 100)),
        (Known(views: 1, at: 50), Known(at: 100, place: 3000), HouseChange(id: "a", views: (1, 1), place: 3000)),
        (Known(views: 1, at: 50, place: 4000), Known(), HouseChange(id: "a", views: (1, 1), place: 4000, at: 50)),
        (Known(stars: 7), Known(stars: 9), nil),
        (Known(stars: 7), Known(views: 3, at: 100), HouseChange(id: "a", stars: 7)),
    ]

    @Test(arguments: meetings.indices)
    func whatTheNewServerKnowsBetterIsLeftAlone(meeting: Int) throws {
        let (old, new, change) = Self.meetings[meeting]
        let plan = MovePlan(
            from: Self.home([try Self.title("1", "Dune", views: old.views, at: old.at, place: old.place, stars: old.stars)]),
            to: Self.home([try Self.title("a", "Dune", views: new.views, at: new.at, place: new.place, stars: new.stars)])
        )
        #expect(plan.changes == [change].compactMap(\.self))
    }

    @Test func theLastWatchedIsToldLast() throws {
        let old = try [40, 10, 30, 20].enumerated().map { try Self.title("\($0.offset + 1)", "Film \($0.offset + 1)", at: $0.element, place: 1000) }
        let new = try (1...4).map { try Self.title("n\($0)", "Film \($0)") }
        #expect(MovePlan(from: Self.home(old), to: Self.home(new)).changes.map(\.id) == ["n2", "n4", "n3", "n1"])
    }

    @Test func listsAreTakenAlongAndFilledUpWhereTheyAre() throws {
        let old = try (1...4).map { try Self.title("\($0)", "Film \($0)") }
        let new = try (1...3).map { try Self.title("n\($0)", "Film \($0)") }
        let plan = MovePlan(
            from: Self.home(old, [
                HouseList(id: "p1", kind: .playlist, name: "Rainy days", titles: ["3", "1", "4", "1"]), HouseList(id: "p2", kind: .playlist, name: "Winter", titles: ["1", "2"]),
                HouseList(id: "p3", kind: .playlist, name: "Recently aired", titles: [], isSmart: true), HouseList(id: "p4", kind: .playlist, name: "Done", titles: ["1"]),
            ]),
            to: Self.home(new, [HouseList(id: "w", kind: .playlist, name: "winter", titles: ["n1"]), HouseList(id: "d", kind: .playlist, name: "Done", titles: ["n1", "n3"])])
        )
        #expect(plan.lists == [
            HouseListChange(kind: .playlist, name: "Rainy days", into: nil, home: nil, titles: ["n3", "n1", "n1"]),
            HouseListChange(kind: .playlist, name: "Winter", into: "w", home: nil, titles: ["n2"]),
        ])
        #expect(plan.missing.map(\.reason) == [.short(1), .smart])
        #expect(plan.changes.isEmpty)
    }

    @Test func collectionsAreOneForAllLibrariesOrOneForEach() throws {
        let films = [try Self.title("1", "Alien", section: "1"), try Self.title("2", "Aliens", section: "2")]
        let shows = [try Self.title("3", "Alien: Earth", kind: "show", section: "3")]
        let lists = [HouseList(id: "c", kind: .collection, name: "Alien", section: "1", titles: ["1"]), HouseList(id: "d", kind: .collection, name: "Alien", section: "2", titles: ["2", "3", "1"])]
        let one = MovePlan(from: Self.home(films + shows, lists), to: Self.home(films + shows))
        #expect(one.lists == [HouseListChange(kind: .collection, name: "Alien", into: nil, home: nil, titles: ["1", "2", "3"])])

        let there = [HouseList(id: "t", kind: .collection, name: "alien", section: "2", titles: ["2"])]
        let each = MovePlan(from: Self.home(films + shows, lists), to: Self.home(films + shows, there), isPlex: true)
        #expect(each.lists == [
            HouseListChange(kind: .collection, name: "Alien", into: nil, home: .init(section: "1", kind: .film), titles: ["1"]),
            HouseListChange(kind: .collection, name: "Alien", into: nil, home: .init(section: "3", kind: .show), titles: ["3"]),
        ])
    }

    @Test func onlyWhatIsChosenIsTakenAlong() throws {
        let plan = MovePlan(
            from: Self.home([try Self.title("1", "Dune", views: 1, at: 9, stars: 6), try Self.title("2", "Alien", at: 5, place: 800)], [HouseList(id: "p", kind: .playlist, name: "Mine", titles: ["1"])]),
            to: Self.home([try Self.title("a", "Dune"), try Self.title("b", "Alien")])
        )
        #expect(Belonging.allCases.map(plan.count) == [1, 1, 1, 1, 0])
        #expect(plan.size == 3)
        #expect(plan.taking([.stars]).changes == [HouseChange(id: "a", stars: 6, at: 9)])
        #expect(plan.taking([.places, .playlists]).size == 2)
        #expect(plan.taking([]).isEmpty)
    }

    @Test func aSecondMoveHasNothingLeftToDo() throws {
        let old = Self.home([try Self.title("1", "Dune", views: 2, at: 9, place: 700, stars: 6)], [HouseList(id: "p", kind: .playlist, name: "Mine", titles: ["1"])])
        let after = Self.home([try Self.title("a", "Dune", views: 2, at: 9, place: 700, stars: 6)], [HouseList(id: "q", kind: .playlist, name: "Mine", titles: ["a"])])
        #expect(MovePlan(from: old, to: after).isEmpty)
        #expect(MovePlan(from: after, to: old).isEmpty)
    }
}
