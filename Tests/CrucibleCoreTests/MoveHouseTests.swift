@testable import CrucibleCore
import Foundation
#if canImport(os)
import os
#endif
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A server that answers as `answer` says, nil for a refusal, and notes what it was asked.
private actor HomeServer: FleetServer {
    private let answer: @Sendable (ServerQuestion) -> String?
    private(set) var asked: [String] = []

    init(_ answer: @escaping @Sendable (ServerQuestion) -> String? = { _ in "{}" }) {
        self.answer = answer
    }

    func ask(_ question: ServerQuestion) async throws -> (Data, HTTPURLResponse) {
        let query = question.query.filter { !["identifier", "state", "uri"].contains($0.name) }.map { " \($0.name)=\($0.value ?? "")" }.joined()
        asked.append("\(question.method) \(question.path)\(query)" + (question.query.first { $0.name == "uri" }?.value.map { " titles=\(JellyfinWords.titles(inAddress: $0).joined(separator: ","))" } ?? ""))
        let body = answer(question)
        return (Data((body ?? "").utf8), try #require(HTTPURLResponse(url: URL(string: "http://home")!, statusCode: body == nil ? 500 : 200, httpVersion: nil, headerFields: nil)))
    }
}

@Suite("Move house", .serialized, .hasItsOwnServers)
struct MoveHouseTests {
    private static let second = ServerSeat(rawValue: 2)
    private let api = APIClient(baseURL: URL(string: "http://127.0.0.1:9")!, token: "none")

    private func install(_ server: HomeServer, kind: ServerKind) {
        let member = ServerMember(seat: Self.second, kind: kind, id: "m", name: "New", addresses: [URL(string: "http://home:1")!])
        ServerFleet.install(ServerFleet([.init(member: member, server: server)], books: [:]))
    }

    private func mover(_ kind: ServerKind) -> HouseMover { HouseMover(api: api, kind: kind, patience: [.zero], apart: .zero) }

    private static func plan(_ rows: [[String: Any]], lists: [HouseList] = [], kind: ServerKind) throws -> MovePlan {
        func titles(_ seat: ServerSeat, _ rows: [[String: Any]]) throws -> [HouseTitle] {
            try rows.map { row in
                var row = row
                for name in ["ratingKey", "grandparentRatingKey"] { row[name] = (row[name] as? String).map(seat.marked(id:)) }
                return try #require(HouseTitle(try JSONDecoder().decode(PlexMetadata.self, from: try JSONSerialization.data(withJSONObject: row)), in: seat.marked(id: "1")))
            }
        }
        let bare = rows.map { $0.filter { !["viewCount", "viewOffset", "userRating", "lastViewedAt"].contains($0.key) } }
        return MovePlan(from: Household(titles: try titles(.first, rows), lists: lists), to: Household(titles: try titles(second, bare)), isPlex: kind == .plex)
    }

    private static var watched: [[String: Any]] { [
        ["ratingKey": "1", "type": "movie", "title": "Halfway", "viewOffset": 90_000, "lastViewedAt": 300],
        ["ratingKey": "2", "type": "movie", "title": "Twice", "viewCount": 2, "lastViewedAt": 100, "userRating": 9.0],
        ["ratingKey": "3", "type": "movie", "title": "Just begun", "viewOffset": 20_000, "lastViewedAt": 200],
    ] }

    @Test func aServerWithDatesHearsOfATitleAtOnce() async throws {
        let server = HomeServer()
        install(server, kind: .jellyfin)
        defer { ServerFleet.install(nil) }
        #expect(try await mover(.jellyfin).carry(out: try Self.plan(Self.watched, kind: .jellyfin)) { _ in } == 0)
        #expect(Set(await server.asked) == [
            "PUT /:/settle key=1 viewedAt=300 time=90000", "PUT /:/settle key=2 views=2 viewedAt=100 rating=9", "PUT /:/settle key=3 viewedAt=200 time=20000",
        ])
    }

    @Test func aPlexServerHearsOfEveryPlayAndOfPlacesLast() async throws {
        let server = HomeServer()
        install(server, kind: .plex)
        defer { ServerFleet.install(nil) }
        let show: [[String: Any]] = [["ratingKey": "9", "type": "show", "title": "Salt"]] + (1...3).map {
            ["ratingKey": "9\($0)", "type": "episode", "title": "E", "grandparentRatingKey": "9", "parentIndex": 1, "index": $0, "viewCount": 1, "lastViewedAt": 1000 + $0]
        }
        #expect(try await mover(.plex).carry(out: try Self.plan(Self.watched + show, kind: .plex)) { _ in } == 0)
        let asked = await server.asked
        #expect(Set(asked.prefix(5)) == ["GET /:/scrobble key=2", "PUT /:/rate key=2 rating=9", "GET /:/scrobble key=91", "GET /:/scrobble key=92"])
        #expect(asked.dropFirst(5) == ["GET /:/progress key=1 time=90000", "GET /:/scrobble key=93"], "a place in the first minute is not kept there, and the last of a show comes when it was watched")
    }

    @Test func aTitleFinishedElsewhereLeavesItsPlaceOnAPlexServer() async throws {
        let server = HomeServer()
        install(server, kind: .plex)
        defer { ServerFleet.install(nil) }
        func film(_ seat: ServerSeat, _ more: [String: Any]) throws -> Household {
            let row = ["ratingKey": seat.marked(id: "1"), "type": "movie", "title": "Twice", "viewCount": 1].merging(more) { $1 }
            return Household(titles: [try #require(HouseTitle(try JSONDecoder().decode(PlexMetadata.self, from: try JSONSerialization.data(withJSONObject: row)), in: "1"))])
        }
        let plan = MovePlan(from: try film(.first, ["lastViewedAt": 900]), to: try film(Self.second, ["lastViewedAt": 500, "viewOffset": 70_000]), isPlex: true)
        _ = try await mover(.plex).carry(out: plan) { _ in }
        #expect(await server.asked == ["GET /:/scrobble key=1"])
    }

    @Test func aLongListIsMadeAndThenFilledInItsOrder() async throws {
        let server = HomeServer { $0.method == "POST" ? #"{"MediaContainer":{"Metadata":[{"ratingKey":"77","title":"Long"}]}}"# : "{}" }
        install(server, kind: .emby)
        defer { ServerFleet.install(nil) }
        let rows = (1...230).map { ["ratingKey": "\($0)", "type": "movie", "title": "Film \($0)"] }
        let lists = [HouseList(id: "p", kind: .playlist, name: "Long", titles: (1...230).reversed().map(String.init)), HouseList(id: "c", kind: .collection, name: "Box", section: "1", titles: ["4"])]
        let steps = Steps()
        #expect(try await mover(.emby).carry(out: try Self.plan(rows, lists: lists, kind: .emby)) { steps.note($0) } == 0)
        let asked = await server.asked
        func titles(_ range: some Sequence<Int>) -> String { "titles=" + range.map(String.init).joined(separator: ",") }
        #expect(asked == [
            "POST /playlists type=video title=Long smart=0 \(titles((131...230).reversed()))", "PUT /playlists/77/items \(titles((31...130).reversed()))",
            "PUT /playlists/77/items \(titles((1...30).reversed()))", "POST /library/collections type=1 title=Box smart=0 sectionId= titles=4",
        ])
        #expect(steps.all == [1, 2])
    }

    private final class Steps: @unchecked Sendable {
        private let lock = NSLock()
        private var steps: [Int] = []
        var all: [Int] { lock.withLock { steps } }
        func note(_ step: Int) { lock.withLock { steps.append(step) } }
    }

    @Test func aRefusedTitleIsCountedAndAServerThatRefusesEverythingIsLeftInPeace() async throws {
        defer { ServerFleet.install(nil) }
        let rows = (1...200).map { ["ratingKey": "\($0)", "type": "movie", "title": "Film \($0)", "viewCount": 1] as [String: Any] }
        let plan = try Self.plan(rows, kind: .jellyfin)
        let picky = HomeServer { question in question.query.contains { $0.name == "key" && ["7", "90"].contains($0.value) } ? nil : "{}" }
        install(picky, kind: .jellyfin)
        #expect(try await mover(.jellyfin).carry(out: plan) { _ in } == 2)

        let gone = HomeServer { _ in nil }
        install(gone, kind: .jellyfin)
        await #expect(throws: MoveHouseError.stopped) { _ = try await mover(.jellyfin).carry(out: plan) { _ in } }
        #expect(await gone.asked.count < 40)
    }

    @Test func aHomeIsReadPageByPageAndNothingIsWritten() async throws {
        let server = HomeServer { question in
            let start = question.query.first { $0.name == "X-Plex-Container-Start" }?.value.flatMap { Int($0) } ?? 0
            switch question.path {
            case "/library/sections": return #"{"MediaContainer":{"Directory":[{"key":"5","type":"show","title":"Shows"},{"key":"8","type":"artist","title":"Music"},{"key":"4","type":"movie","title":"Films"}]}}"#
            case "/library/sections/4/all":
                let rows = (start..<min(start + 1000, 2300)).map { #"{"ratingKey":"\#($0)","type":"movie","title":"Film \#($0)"}"# }
                return #"{"MediaContainer":{"totalSize":2300,"Metadata":[\#(rows.joined(separator: ","))]}}"#
            case "/library/sections/5/all": return #"{"MediaContainer":{"totalSize":0}}"#
            case "/playlists": return #"{"MediaContainer":{"Metadata":[{"ratingKey":"60","type":"playlist","title":"Mine"},{"ratingKey":"61","type":"playlist","title":"By rule","smart":true}]}}"#
            case "/playlists/60/items": return #"{"MediaContainer":{"totalSize":2,"Metadata":[{"ratingKey":"12","type":"movie","title":"Film 12"},{"ratingKey":"3","type":"movie","title":"Film 3"}]}}"#
            default: return nil
            }
        }
        install(server, kind: .plex)
        defer { ServerFleet.install(nil) }
        let house = try await HouseReader(api: api, seat: Self.second).household(lists: [.playlist]) { #expect($0 <= $1) }
        #expect(house.titles.map(\.id) == (0..<2300).map { "2~\($0)" })
        #expect(house.titles.allSatisfy { ServerSeat.bare($0.section) == "4" && ServerSeat.of($0.section) == Self.second })
        #expect(house.lists == [
            HouseList(id: "2~60", kind: .playlist, name: "Mine", titles: ["2~12", "2~3"]), HouseList(id: "2~61", kind: .playlist, name: "By rule", titles: [], isSmart: true),
        ])
        #expect(await server.asked.allSatisfy { $0.hasPrefix("GET ") && !$0.contains("/:/") })
    }
}

@Suite("Move house screen")
@MainActor
struct MoveHouseModelTests {
    private nonisolated static let homes = [ServerKind.plex, .jellyfin, .emby].enumerated().map { place, kind in
        Home(ServerMember(seat: .init(rawValue: place + 1), kind: kind, id: "\(place)", name: kind.name, addresses: [URL(string: "http://h")!]))
    }

    private nonisolated static func plan() throws -> MovePlan {
        func films(_ more: String) throws -> Household {
            let rows = #"[{"ratingKey":"1","type":"movie","title":"A"\#(more)},{"ratingKey":"2","type":"movie","title":"B"\#(more)}]"#
            return Household(titles: try JSONDecoder().decode([PlexMetadata].self, from: Data(rows.utf8)).compactMap { HouseTitle($0, in: "1") })
        }
        return MovePlan(from: try films(#","viewCount":1,"userRating":8"#), to: try films(""))
    }

    private func model(carry: @escaping @Sendable (MovePlan) async throws -> Int = { _ in 0 }, homes: @escaping @Sendable () -> [Home] = { Self.homes }) -> MoveHouseModel {
        var environment = MoveHouseModel.Environment()
        environment.homes = homes
        environment.lead = { $0 == Self.homes[1] ? SeatChange(risen: $0.seat, fallen: .init(rawValue: 5)) : nil }
        environment.survey = { _, told in
            told(0.5)
            return try Self.plan()
        }
        environment.carry = { _, plan, told in
            told(0.5)
            return try await carry(plan)
        }
        return MoveHouseModel(api: APIClient(baseURL: URL(string: "http://127.0.0.1:9")!, token: "none"), environment: environment)
    }

    private func settle(_ model: MoveHouseModel, _ isThere: (MoveHouseModel.Stage) -> Bool) async throws {
        for _ in 0..<2000 where !isThere(model.stage) { try await Task.sleep(for: .milliseconds(1)) }
        #expect(isThere(model.stage), "\(model.stage)")
    }

    @Test func whatIsThereIsShownAndOnlyWhatIsChosenIsTaken() async throws {
        let taken = Taken()
        let model = model { plan in
            await taken.note(plan)
            return 1
        }
        #expect(model.old == Self.homes[0] && model.new == Self.homes[1] && model.stage == .choosing)
        model.start()
        #expect(model.rows.map(\.id) == ["moveHouse.action", "moveHouse.from", "moveHouse.to", "moveHouse.turnAround"])
        #expect(model.row("moveHouse.action") == model.rows.first && model.rows[0].kind == .action(.move) && model.rows[0].isEnabled)
        try await settle(model) { $0 == .ready }
        #expect(model.rows.map(\.id).suffix(3) == ["moveHouse.watched", "moveHouse.stars", "moveHouse.guesses"] && model.rows[0].isEnabled && model.rows[4].isOn == true)
        #expect(model.belongings.map(\.what) == [.watched, .stars] && model.belongings.map(\.count) == [2, 2])
        model.setTaken(false, .watched)
        #expect(model.belongings.map(\.isTaken) == [false, true] && model.isReady)
        model.setTaken(false, .stars)
        #expect(!model.isReady)
        model.setTaken(true, .stars)
        var moving: [Bool] = []
        model.onMoving = { moving.append($0) }
        model.move()
        #expect(model.isMoving && model.rows.map(\.kind).prefix(3) == [.action(.stop), .from, .to] && model.rows[0].id == "moveHouse.action" && !model.rows[1].opens)
        try await settle(model) { $0 == .done(refused: 1) }
        #expect(model.rows.map(\.id).prefix(2) == ["moveHouse.action", "moveHouse.action.again"])
        #expect(moving == [true, false])
        #expect(await taken.plans.map { $0.count(of: .stars) } == [2])
        #expect(await taken.plans.map { $0.count(of: .watched) } == [0])
    }

    private actor Taken {
        private(set) var plans: [MovePlan] = []
        func note(_ plan: MovePlan) { plans.append(plan) }
    }

    @Test func aViewerWithOneServerSignsInToTheOtherOneFirst() async throws {
        let known = OSAllocatedUnfairLock(initialState: Array(Self.homes.prefix(1)))
        let model = model(homes: { known.withLock { $0 } })
        model.start()
        #expect(model.stage == .choosing && model.actions == [.signIn])
        known.withLock { $0 = Array(Self.homes.prefix(2)) }
        model.welcome()
        #expect(model.old == Self.homes[0] && model.new == Self.homes[1] && model.actions == [.move])
        try await settle(model) { $0 == .ready }
        #expect(model.actions == [.move] && MoveHouseCopy.status(of: model).path == 0)
        model.move()
        #expect(model.actions == [.stop])
        try await settle(model) { $0 == .done(refused: 0) }
        #expect(model.actions == [.open] && model.open() != nil)
        #expect(MoveHouseCopy.status(of: model).title == "Moved to Jellyfin" && MoveHouseCopy.status(of: model).path == 1)
        #expect(MoveHouseCopy.title(of: .open, in: model) == "Open Crucible with Jellyfin")
        model.start()
        model.move()
        try await settle(model) { $0 == .done(refused: 0) }
        known.withLock { $0 = Self.homes }
        model.welcome()
        #expect(model.new == Self.homes[2], "the server just signed in to is where the move goes")
        model.turnAround()
        #expect(model.old == Self.homes[2] && model.new == Self.homes[0])
        try await settle(model) { $0 == .ready }
        model.move()
        try await settle(model) { $0 == .done(refused: 0) }
        #expect(model.actions.isEmpty, "the app opens with that server already")
    }

    /// The servers change before the first answer, and what was asked about the first two says how far it is only afterwards.
    @Test func whatIsNoLongerAskedSaysNothing() async throws {
        let (gate, open) = AsyncStream.makeStream(of: Void.self)
        let isFirst = OSAllocatedUnfairLock(initialState: true)
        var environment = MoveHouseModel.Environment()
        environment.homes = { Self.homes }
        environment.survey = { _, told in
            if isFirst.withLock({ first in defer { first = false }; return first }) {
                await Task { for await _ in gate {} }.value
                told(0.5)
            }
            return try Self.plan()
        }
        let model = MoveHouseModel(api: APIClient(baseURL: URL(string: "http://127.0.0.1:9")!, token: "none"), environment: environment)
        model.start()
        while isFirst.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(1)) }
        model.choose(new: Self.homes[2])
        try await settle(model) { $0 == .ready }
        open.finish()
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.stage == .ready)
    }

    @Test func whatStaysBehindIsNamed() throws {
        func house(_ rows: String, _ lists: [HouseList] = []) throws -> Household {
            Household(titles: try JSONDecoder().decode([PlexMetadata].self, from: Data(rows.utf8)).compactMap { HouseTitle($0, in: "1") }, lists: lists)
        }
        var plan = MovePlan(
            from: try house(#"[{"ratingKey":"1","type":"movie","title":"Ebb","year":2020,"viewCount":1},{"ratingKey":"2","type":"movie","title":"Dune (1984)","year":1984,"viewCount":1}]"#, [
                HouseList(id: "9", kind: .playlist, name: "Rainy", titles: ["1", "2", "7"]), HouseList(id: "8", kind: .playlist, name: "New", titles: [], isSmart: true),
            ]),
            to: try house(#"[{"ratingKey":"a","type":"movie","title":"Dune","year":1985}]"#)
        )
        #expect(MoveHouseCopy.behind(plan, to: Self.homes[1]).map { "\($0.title): \($0.detail)" } == [
            "Ebb (2020): Not on Jellyfin", "Rainy: 2 titles in it are not on Jellyfin", "New: It fills itself by a rule",
        ])
        #expect(MoveHouseCopy.guesses(plan).map { "\($0.title): \($0.detail)" } == ["Dune (1984): Dune (1985)"])
        plan.leavesCollections = true
        #expect(MoveHouseCopy.behind(plan, to: Self.homes[1]).first.map { "\($0.title): \($0.detail)" } == "Collections: Only the owner of Jellyfin can make collections there.")
    }

    @Test func theTwoEndsAreNeverTheSameServer() async throws {
        let model = model()
        model.choose(new: Self.homes[0])
        #expect(model.old == Self.homes[1] && model.new == Self.homes[0])
        model.choose(old: Self.homes[2])
        #expect(model.old == Self.homes[2] && model.new == Self.homes[0])
        model.choose(old: Self.homes[0])
        #expect(model.old == Self.homes[0] && model.new == Self.homes[2])
        try await settle(model) { $0 == .ready }
    }

    @Test func aMoveThatStoppedSaysSoAndCanBeTriedAgain() async throws {
        let model = model { _ in throw MoveHouseError.stopped }
        model.start()
        try await settle(model) { $0 == .ready }
        model.move()
        try await settle(model) { $0 == .failed(.stopped) }
        #expect(model.actions == [.again] && MoveHouseModel.underWay !== model)
        model.start()
        try await settle(model) { $0 == .ready }
    }

    @Test func aMoveGoesOnWithoutItsScreenAndFromWhereItWasStopped() async throws {
        let taken = Taken()
        let gate = AsyncStream.makeStream(of: Void.self)
        weak var left: MoveHouseModel?
        do {
            let model = model { plan in
                await taken.note(plan)
                if await taken.plans.count == 1 { try await Task.sleep(for: .seconds(60)) }
                for await _ in gate.stream { break }
                return 0
            }
            model.start()
            try await settle(model) { $0 == .ready }
            model.setTaken(false, .stars)
            model.move()
            #expect(MoveHouseModel.underWay === model)
            left = model
        }
        let model = try #require(left, "nobody but the move holds it")
        for _ in 0..<2000 where await taken.plans.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
        model.stop()
        #expect(model.stage == .halted && model.actions == [.again] && MoveHouseModel.underWay == nil)
        #expect(MoveHouseCopy.title(of: .again, in: model) == "Go On")
        model.again()
        try await settle(model) { if case .moving = $0 { true } else { false } }
        gate.continuation.yield()
        try await settle(model) { $0 == .done(refused: 0) }
        #expect(await taken.plans.map { $0.count(of: .stars) } == [0, 0], "what was chosen stays chosen")
    }
}
