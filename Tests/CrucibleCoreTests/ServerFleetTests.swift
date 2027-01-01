@testable import CrucibleCore
import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A server that answers from a table, notes what it was asked and may take its time.
private actor StubServer: FleetServer {
    private let answers: [String: String]
    private let status: Int
    private let delay: Duration
    private(set) var asked: [String] = []

    init(_ answers: [String: String] = [:], status: Int = 200, delay: Duration = .zero) {
        self.answers = answers
        self.status = status
        self.delay = delay
    }

    func ask(_ question: ServerQuestion) async throws -> (Data, HTTPURLResponse) {
        asked.append(question.method + " " + question.path + question.query.map { " \($0.name)=\($0.value ?? "")" }.joined())
        try await Task.sleep(for: delay)
        guard let body = answers[question.path] else { throw URLError(.cannotConnectToHost) }
        return (Data(body.utf8), HTTPURLResponse(url: URL(string: "http://stub")!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

@Suite("Server fleet", .serialized)
struct ServerFleetTests {
    private static let second = ServerSeat(rawValue: 2)

    private static func member(_ seat: Int, kind: ServerKind = .plex) -> ServerMember {
        ServerMember(seat: ServerSeat(rawValue: seat), kind: kind, id: "m\(seat)", name: "Server \(seat)", addresses: [URL(string: "http://s\(seat):32400")!])
    }

    private static func fleet(_ servers: [any FleetServer], patience: Duration = .seconds(2)) -> ServerFleet {
        ServerFleet(servers.enumerated().map { .init(member: member($0.offset + 2), server: $0.element) }, books: [:], patience: patience)
    }

    private static func first(_ body: String, status: Int = 200) -> @Sendable (PlexEndpoint) async throws -> (Data, HTTPURLResponse) {
        { _ in (Data(body.utf8), HTTPURLResponse(url: URL(string: "http://first")!, statusCode: status, httpVersion: nil, headerFields: nil)!) }
    }

    private static let unasked: @Sendable (PlexEndpoint) async throws -> (Data, HTTPURLResponse) = { _ in
        Issue.record("the first server was asked")
        throw URLError(.badURL)
    }

    private static func container(_ data: Data) throws -> PlexMediaContainer {
        try JSONDecoder().decode(PlexResponse.self, from: data).MediaContainer
    }

    private static func titles(_ list: [(String, Int)], date: String) -> String {
        let rows = list.map { #"{"ratingKey":"\#($0.0)","type":"movie","title":"T\#($0.0)","\#(date)":\#($0.1)}"# }.joined(separator: ",")
        return #"{"MediaContainer":{"size":\#(list.count),"Metadata":[\#(rows)]}}"#
    }

    @Test func aGuestAnswersWhatItIsAskedAndIsNotAskedAboutEverything() async throws {
        let server = StubServer(["/library/metadata/42": Self.titles([("42", 1)], date: "addedAt"), "/library/recentlyAdded": Self.titles([("42", 1)], date: "addedAt")])
        let guest = ServerMember(seat: Self.second, kind: .plex, id: "m2", name: "Server 2", addresses: [URL(string: "http://s2:32400")!], isGuest: true)
        let fleet = ServerFleet([.init(member: guest, server: server)], books: [:])
        #expect(fleet.members.isEmpty && fleet.everyone.count == 1)
        let (all, _) = try await fleet.answer(.recentlyAdded(), first: Self.first(Self.titles([("1", 2)], date: "addedAt")))
        #expect(try Self.container(all).Metadata?.map(\.ratingKey) == ["1"])
        #expect(await server.asked.isEmpty)
        let (one, _) = try await fleet.answer(.metadata(ratingKey: "2~42"), first: Self.unasked)
        #expect(try Self.container(one).Metadata?.map(\.ratingKey) == ["2~42"])
    }

    @Test func aTitleOfAnotherServerIsAskedThereInItsOwnNamesAndComesBackWithItsSeat() async throws {
        let server = StubServer(["/library/metadata/42/children": """
        {"MediaContainer":{"size":1,"librarySectionID":3,"Metadata":[{"ratingKey":"43","key":"/library/metadata/43","parentRatingKey":"42","type":"episode","title":"Ebb",
         "thumb":"/library/metadata/43/thumb/17","grandparentKey":"/library/metadata/41","librarySectionID":3,
         "Media":[{"id":7,"Part":[{"id":8,"key":"/library/parts/8/17/file.mkv","file":"/films/a.mkv","Stream":[{"id":9,"streamType":2}]}]}],
         "Guid":[{"id":"tmdb://603"}]}]}}
        """])
        let (data, _) = try await Self.fleet([server]).answer(.children(ratingKey: "2~42"), first: Self.unasked)
        #expect(await server.asked == ["GET /library/metadata/42/children"])
        let item = try #require(try Self.container(data).Metadata?.first)
        #expect(item.ratingKey == "2~43" && item.parentRatingKey == "2~42")
        #expect(item.thumb == "/2~/library/metadata/43/thumb/17")
        #expect(item.librarySectionID == Self.second.marked(number: 3))
        let part = try #require(item.Media?.first?.Part?.first)
        #expect(part.id == Self.second.marked(number: 8) && part.key == "/2~/library/parts/8/17/file.mkv" && part.file == "/films/a.mkv")
        #expect(part.Stream?.first?.id == Self.second.marked(number: 9))
        #expect(String(decoding: data, as: UTF8.self).contains(#""tmdb://603""#))
    }

    @Test(arguments: [
        (PlexEndpoint.scrobble(ratingKey: "2~42"), "GET /:/scrobble identifier=com.plexapp.plugins.library key=42"),
        (.timeline(ratingKey: "2~42", state: "playing", timeMs: 5, durationMs: 9), "GET /:/timeline ratingKey=42 key=/library/metadata/42 state=playing time=5 duration=9"),
        (.stopTranscode(session: "2~S"), "DELETE /video/:/transcode/universal/stop session=S"),
        (.selectStreams(partID: 20_000_000_000_000_008, audio: 20_000_000_000_000_009, subtitle: 0), "PUT /library/parts/8 allParts=1 subtitleStreamID=0 audioStreamID=9"),
        (.sectionFacet(sectionId: "20000000000000003", facet: "genre"), "GET /library/sections/3/genre"),
        (.folderPath("/2~/library/sections/3/folder?parent=5"), "GET /library/sections/3/folder?parent=5"),
    ])
    func whatIsSaidToAnotherServerIsInItsNames(endpoint: PlexEndpoint, said: String) async throws {
        let server = StubServer([ServerQuestion(endpoint).bare.path: "{}"])
        _ = try await Self.fleet([server]).answer(endpoint, first: Self.unasked)
        #expect(await server.asked == [said])
    }

    @Test func whatIsTheFirstServersGoesOnlyThere() async throws {
        let server = StubServer()
        let (data, _) = try await Self.fleet([server]).answer(.metadata(ratingKey: "42"), first: Self.first("own"))
        #expect(String(decoding: data, as: UTF8.self) == "own")
        #expect(await server.asked.isEmpty)
    }

    @Test func librariesOfEveryServerAreOneList() async throws {
        let server = StubServer(["/library/sections": #"{"MediaContainer":{"size":1,"Directory":[{"key":"1","type":"movie","title":"Films"}]}}"#])
        let own = #"{"MediaContainer":{"size":1,"Directory":[{"key":"1","type":"movie","title":"Movies"}]}}"#
        let (data, _) = try await Self.fleet([server]).answer(.sections, first: Self.first(own))
        let sections = try #require(try Self.container(data).Directory)
        #expect(sections.map(\.title) == ["Movies", "Films"])
        #expect(sections.map(\.key) == ["1", "20000000000000001"])
    }

    @Test func whatIsNewIsInTheOrderItCameToAnyServerPageByPage() async throws {
        let server = StubServer(["/library/recentlyAdded": Self.titles([("1", 90), ("2", 50)], date: "addedAt")])
        let fleet = Self.fleet([server])
        let own = Self.first(Self.titles([("1", 100), ("2", 60), ("3", 10)], date: "addedAt"))
        let (firstPage, _) = try await fleet.answer(.recentlyAdded(start: 0, size: 3), first: own)
        #expect(try Self.container(firstPage).Metadata?.map(\.ratingKey) == ["1", "2~1", "2"])
        let (secondPage, _) = try await fleet.answer(.recentlyAdded(start: 3, size: 3), first: own)
        #expect(try Self.container(secondPage).Metadata?.map(\.ratingKey) == ["2~2", "3"])
        #expect(await server.asked.last == "GET /library/recentlyAdded X-Plex-Container-Start=0 X-Plex-Container-Size=6")
    }

    @Test func rowsWithTheSameNameBecomeOneAndOthersFollow() async throws {
        func hubs(_ rows: [(String, String)]) -> String {
            #"{"MediaContainer":{"Hub":["# + rows.map { #"{"hubIdentifier":"\#($0.0)","type":"movie","title":"\#($0.0)","Metadata":[\#($0.1)]}"# }.joined(separator: ",") + "]}}"
        }
        func row(_ id: String, _ seen: Int) -> String { #"{"ratingKey":"\#(id)","type":"movie","title":"T","lastViewedAt":\#(seen)}"# }
        let server = StubServer(["/hubs": hubs([("home.continue", row("7", 80)), ("home.movies.recent.9", row("8", 1))])])
        let own = Self.first(hubs([("home.continue", row("1", 90) + "," + row("2", 70)), ("home.other", row("3", 1))]))
        let (data, _) = try await Self.fleet([server]).answer(.hubs(), first: own)
        let merged = try #require(try Self.container(data).Hub)
        #expect(merged.map(\.hubIdentifier) == ["home.continue", "home.other", "home.movies.recent.9"])
        #expect(merged[0].Metadata?.map(\.ratingKey) == ["1", "2~7", "2"])
    }

    private static func film(_ id: String, _ title: String, year: Int? = 2020, seen: Int) -> String {
        #"{"ratingKey":"\#(id)","type":"movie","title":"\#(title)","lastViewedAt":\#(seen)\#(year.map { #","year":\#($0)"# } ?? "")}"#
    }

    private static func episode(_ id: String, of show: String, _ season: Int, _ number: Int, seen: Int) -> String {
        #"{"ratingKey":"\#(id)","type":"episode","title":"E","grandparentTitle":"\#(show)","parentIndex":\#(season),"index":\#(number),"originallyAvailableAt":"2020-01-0\#(number)","lastViewedAt":\#(seen)}"#
    }

    private static func row(_ name: String, _ titles: [String]) -> String {
        #"{"MediaContainer":{"Hub":[{"hubIdentifier":"\#(name)","type":"mixed","title":"R","Metadata":[\#(titles.joined(separator: ","))]}]}}"#
    }

    /// Watching a film on both is two plays, and the list turned round begins with the oldest of either.
    @Test func theHistoryOfEveryServerIsOneListInEitherOrder() async throws {
        let here = Self.titles([("1", 50), ("2", 20)], date: "viewedAt"), there = #"{"MediaContainer":{"size":2,"Metadata":[{"ratingKey":"1","type":"movie","title":"T1","year":2020,"viewedAt":40},{"ratingKey":"9","type":"movie","title":"T9","viewedAt":10}]}}"#
        let server = StubServer(["/status/sessions/history/all": there])
        let (data, _) = try await Self.fleet([server]).answer(.history(start: 1, size: 2), first: Self.first(here))
        #expect(try Self.container(data).Metadata?.map(\.ratingKey) == ["2~1", "2"])
        #expect(await server.asked.first?.contains("X-Plex-Container-Start=0 X-Plex-Container-Size=3") == true)
        let (turned, _) = try await Self.fleet([server]).answer(.history(start: 0, size: 2, sort: "viewedAt:asc"), first: Self.first(here))
        #expect(try Self.container(turned).Metadata?.map(\.ratingKey) == ["2~9", "2"])
    }

    @Test func whatPlaysAnywhereIsListedAndStoppedWhereItPlays() async throws {
        let server = StubServer(["/status/sessions": #"{"MediaContainer":{"size":1,"Metadata":[{"ratingKey":"5","type":"movie","title":"T5","Session":{"id":"abc"}}]}}"#, "/status/sessions/terminate": "{}"])
        let fleet = Self.fleet([server])
        let (data, _) = try await fleet.answer(.serverSessions, first: Self.first(#"{"MediaContainer":{"size":0}}"#))
        let id = try #require(try Self.container(data).Metadata?.first?.playbackSession?.id)
        #expect(id == "2~abc")
        _ = try await fleet.answer(.terminateSession(sessionId: id, reason: "Maintenance, back soon."), first: Self.unasked)
        #expect(await server.asked.last == "GET /status/sessions/terminate sessionId=abc reason=Maintenance, back soon.")
    }

    @Test func aTitleTwoServersHaveIsShownOnceWhereItWasWatchedLast() async throws {
        let server = StubServer(["/hubs": Self.row("home.continue", [
            Self.film("7", "Amélie & Co. (2020)", seen: 95), Self.film("8", "Deep Field", year: 1999, seen: 50), Self.episode("9", of: "The Salt Road", 1, 2, seen: 40),
        ])])
        let own = Self.first(Self.row("home.continue", [
            Self.film("1", "Amelie and Co", seen: 90), Self.film("2", "Deep Field", seen: 80), Self.episode("3", of: "The Salt Road", 1, 6, seen: 70),
            Self.episode("4", of: "The Salt Road", 1, 1, seen: 60), Self.film("5", "No Year", year: nil, seen: 10),
        ]))
        let (data, _) = try await Self.fleet([server]).answer(.hubs(), first: own)
        #expect(try Self.container(data).Hub?.first?.Metadata?.map(\.ratingKey) == ["2~7", "2", "3", "4", "2~8", "5"])
    }

    @Test func outsideOfWhatIsBeingWatchedOnlyTheVeryEpisodeIsTheSame() async throws {
        let server = StubServer(["/hubs/search": Self.row("episode", [Self.episode("8", of: "Ebb", 1, 1, seen: 0), Self.episode("9", of: "Ebb", 1, 2, seen: 0)])])
        let own = Self.first(Self.row("episode", [Self.episode("1", of: "Ebb", 1, 1, seen: 0)]))
        let (data, _) = try await Self.fleet([server]).answer(.search(query: "ebb"), first: own)
        #expect(try Self.container(data).Hub?.first?.Metadata?.map(\.ratingKey) == ["1", "2~9"])
    }

    @Test func aLibraryCalledLikeOneBeforeItSaysWhoseItIs() async throws {
        let server = StubServer(["/library/sections": #"{"MediaContainer":{"Directory":[{"key":"1","type":"movie","title":"Movies"},{"key":"2","type":"show","title":"Shows"}]}}"#])
        let own = #"{"MediaContainer":{"Directory":[{"key":"1","type":"movie","title":"Movies"}]}}"#
        let (data, _) = try await Self.fleet([server]).answer(.sections, first: Self.first(own))
        #expect(try Self.container(data).Directory?.map(\.title) == ["Movies", "Movies · Server 2", "Shows"])
    }

    @Test func aServerWithAccountsOfItsOwnKeepsItsTitlesOnItsWatchlist() async throws {
        let server = StubServer([
            "/library/sections/watchlist/all": #"{"MediaContainer":{"Metadata":[{"ratingKey":"ab","type":"movie","title":"Ebb","year":2020,"guid":"jellyfin://movie/ab"}]}}"#,
            "/actions/addToWatchlist": "", "/actions/removeFromWatchlist": "",
        ])
        let plex = StubServer()
        let fleet = ServerFleet([.init(member: Self.member(2, kind: .jellyfin), server: server), .init(member: Self.member(3), server: plex)], books: [:])
        let listed = await fleet.watchlists()
        #expect(listed.map(\.id) == ["2~ab"])
        let key = try #require(listed.first?.guid.flatMap(WatchlistService.ownKey(fromGuid:)))
        try await fleet.setListed(false, key)
        #expect(await server.asked.last == "PUT /actions/removeFromWatchlist ratingKey=ab")
        #expect(await plex.asked.isEmpty)
        let account = try JSONDecoder().decode(PlexMetadata.self, from: Data(#"{"ratingKey":"5d77","type":"movie","title":"EBB!","year":2020,"guid":"plex://movie/5d77"}"#.utf8))
        #expect(WatchlistService.together([account], listed).map(\.id) == ["5d77"])
    }

    @Test func titlesOfSeveralServersAreFetchedFromEach() async throws {
        let server = StubServer(["/library/metadata/5,6": Self.titles([("5", 1), ("6", 1)], date: "addedAt")])
        let (data, _) = try await Self.fleet([server]).answer(.items(ratingKeys: ["1", "2~5", "2~6"]), first: Self.first(Self.titles([("1", 1)], date: "addedAt")))
        #expect(try Self.container(data).Metadata?.map(\.ratingKey) == ["1", "2~5", "2~6"])
    }

    @Test func aServerThatIsSlowIsNotWaitedForAndThenLeftOutForAWhile() async throws {
        let server = StubServer(["/library/sections": #"{"MediaContainer":{"Directory":[{"key":"1","type":"movie","title":"Films"}]}}"#], delay: .seconds(20))
        let fleet = Self.fleet([server], patience: .milliseconds(50))
        let own = Self.first(#"{"MediaContainer":{"Directory":[{"key":"1","type":"movie","title":"Movies"}]}}"#)
        let began = ContinuousClock.now
        let (data, _) = try await fleet.answer(.sections, first: own)
        #expect(ContinuousClock.now - began < .seconds(5))
        #expect(try Self.container(data).Directory?.count == 1)
        #expect(fleet.isAway(Self.second))
        _ = try await fleet.answer(.sections, first: own)
        #expect(await server.asked.count == 1)
    }

    @Test func withoutTheFirstServerTheOthersStillAnswer() async throws {
        let server = StubServer(["/library/sections": #"{"MediaContainer":{"Directory":[{"key":"1","type":"movie","title":"Films"}]}}"#])
        let (data, response) = try await Self.fleet([server]).answer(.sections) { _ in throw URLError(.cannotConnectToHost) }
        #expect(response.statusCode == 200)
        #expect(try Self.container(data).Directory?.map(\.title) == ["Films"])
        await #expect(throws: URLError.self) { try await Self.fleet([StubServer()]).answer(.sections) { _ in throw URLError(.cannotConnectToHost) } }
    }

    @Test func onlyTheFirstServerSignsTheViewerOut() async throws {
        let server = StubServer(["/library/metadata/42": "{}"], status: 401)
        let (_, response) = try await Self.fleet([server]).answer(.metadata(ratingKey: "2~42"), first: Self.unasked)
        #expect(response.statusCode == 403)
    }

    @Test func aServerThatLeftIsNotAskedForIn() async throws {
        await #expect(throws: APIError.self) { try await Self.fleet([]).answer(.metadata(ratingKey: "2~42"), first: Self.unasked) }
    }

    @Test func aServerIsKnownByEveryAddressItEverAnsweredAtAndNoOtherServerIsTakenForIt() throws {
        let home = URL(string: "http://10.0.0.2:8096/jellyfin")!, away = URL(string: "https://films.example")!, now = URL(string: "http://10.0.0.9:8096")!
        let member = ServerMember(seat: Self.second, kind: .jellyfin, id: "j", name: "J", addresses: [home, away])
        let fleet = ServerFleet([.init(member: member, server: StubServer())],
                                books: [Self.second: ServerAddressBook(kind: .jellyfin, baseURL: now, token: "its-own")])
        for address in ["http://10.0.0.2:8096/jellyfin/Videos/1/stream.mkv", "https://FILMS.example/Videos/1/stream.mkv", "http://10.0.0.9:8096/Items/1/Images/Primary"] {
            #expect(fleet.book(at: try #require(URL(string: address)))?.token == "its-own", "\(address)")
        }
        for address in ["http://10.0.0.2:8096/jellyfinity/1", "http://10.0.0.2:32400/library/parts/1", "http://films.example/Videos/1", "https://plex.example/photo/:/transcode"] {
            #expect(fleet.book(at: try #require(URL(string: address))) == nil, "\(address)")
        }
    }

    @Test func aRatingKeyReadFromAPathKeepsItsServer() {
        #expect(PlexHistoryEntry.ratingKey(fromKey: "/library/metadata/3052") == "3052")
        #expect(PlexHistoryEntry.ratingKey(fromKey: "/2~/library/metadata/3052/children") == "2~3052")
        #expect(PlexHistoryEntry.ratingKey(fromKey: "/library/sections/2") == nil)
    }
}

@Suite("Seat change")
struct SeatChangeTests {
    @Test func theNamesOfTwoServersChangePlaces() {
        let change = SeatChange(risen: ServerSeat(rawValue: 2), fallen: ServerSeat(rawValue: 4))
        #expect(["42", "2~7", "3~9"].map(change.id) == ["4~42", "7", "3~9"])
        #expect(["/library/metadata/42/thumb/1", "/2~/library/metadata/7/thumb/1", "/3~/a"].map(change.path)
            == ["/4~/library/metadata/42/thumb/1", "/library/metadata/7/thumb/1", "/3~/a"])
    }
}

@Suite("Server roster", .serialized)
struct ServerRosterTests {
    private let defaults: UserDefaults
    private let roster: ServerRoster

    init() {
        let suite = "roster-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        roster = ServerRoster { UserDefaults(suiteName: suite)! }
    }

    private func join(_ id: String, token: String = "t", addresses: [String] = ["http://a:8096", "http://b:8096"]) -> ServerMember? {
        roster.join(kind: .jellyfin, id: id, name: id, addresses: addresses.compactMap(URL.init(string:)), userID: "u", token: token)
    }

    @Test func seatsAreNeverGivenTwice() throws {
        let one = try #require(join("one")), two = try #require(join("two"))
        #expect([one, two].map(\.seat.rawValue) == [2, 3])
        #expect(join("one", token: "new")?.seat == one.seat)
        #expect(roster.token(of: one) == "new")
        roster.leave(two.seat)
        #expect(roster.token(of: two) == nil)
        #expect(join("three")?.seat.rawValue == 4)
        #expect(roster.members.map(\.id) == ["one", "three"])
        roster.clear()
        #expect(roster.members.isEmpty)
        #expect(join("one")?.seat.rawValue == 5)
        roster.clear()
    }

    @Test func theAddressThatAnsweredComesFirst() throws {
        let one = try #require(join("one"))
        roster.prefer(URL(string: "http://b:8096")!, for: one.seat)
        #expect(roster.members.first?.addresses.map(\.absoluteString) == ["http://b:8096", "http://a:8096"])
        roster.clear()
    }
}
