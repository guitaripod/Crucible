@testable import CrucibleCore
import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A server with one library of films and one of shows, that keeps what it is told and can be away.
private actor SmallServer: FleetServer {
    struct Row {
        var fields: [String: Any]
        var isFilm: Bool { fields["type"] as? String == "movie" }
        var id: String { fields["ratingKey"] as? String ?? "" }
        var viewedAt: Int { fields["lastViewedAt"] as? Int ?? 0 }
    }

    private var rows: [Row]
    private var clock: Int
    private var isAway = false
    private(set) var writes: [String] = []
    private(set) var reads = 0

    init(_ rows: [[String: Any]], clock: Int) {
        self.rows = rows.map { Row(fields: $0) }
        self.clock = clock
    }

    func go(away: Bool) { isAway = away }
    func add(_ row: [String: Any]) { rows.append(Row(fields: row)) }
    func forgetWrites() { writes = [] }

    /// The viewer did something in another app.
    func happened(to id: String, _ fields: [String: Any], at: Int? = nil) {
        clock += 100
        change(id) { $0.merge(fields.merging(["lastViewedAt": at ?? clock]) { $1 }) { $1 } }
    }

    func state(_ id: String) -> String {
        let fields = rows.first { $0.id == id }?.fields ?? [:]
        return "views \(fields["viewCount"] as? Int ?? 0) place \((fields["viewOffset"] as? Int ?? 0) / 1000) stars \(fields["userRating"] as? Int ?? 0)"
    }

    private func change(_ id: String, _ edit: (inout [String: Any]) -> Void) {
        for index in rows.indices where rows[index].id == id { edit(&rows[index].fields) }
    }

    func ask(_ question: ServerQuestion) async throws -> (Data, HTTPURLResponse) {
        if isAway { throw URLError(.cannotConnectToHost) }
        let query = Dictionary(question.query.map { ($0.name, $0.value ?? "") }) { $1 }
        let parts = question.path.split(separator: "/").map(String.init)
        var found: [[String: Any]] = []
        switch parts {
        case ["library", "sections"]:
            return answer(["Directory": [["key": "1", "type": "movie", "title": "Films"], ["key": "2", "type": "show", "title": "Shows"]]])
        case ["library", "sections", "1", "all"], ["library", "sections", "2", "all"]:
            reads += 1
            let type = ["1": "movie", "2": "show", "4": "episode"][query["type"] ?? "1"]
            found = rows.filter { row in
                row.fields["type"] as? String == type && query["show.id"].map { row.fields["grandparentRatingKey"] as? String == $0 } ?? true
                    && query["title"].map { (row.fields["title"] as? String ?? "").localizedCaseInsensitiveContains($0) } ?? true
                    && query["lastViewedAt>"].flatMap { Int($0) }.map { row.viewedAt >= max(1, $0) } ?? true
            }.sorted { $0.viewedAt > $1.viewedAt }.map(\.fields)
        case _ where parts.prefix(2) == ["library", "metadata"]:
            let ids = Set(parts[2].split(separator: ",").map(String.init))
            found = rows.filter { ids.contains($0.id) }.map(\.fields)
        default: tell(question.path, query)
        }
        return answer(["Metadata": found, "totalSize": found.count])
    }

    private func tell(_ path: String, _ query: [String: String]) {
        clock += 100
        let (id, now) = (query["key"] ?? "", clock)
        writes.append("\(path.split(separator: "/").last ?? "") \(id)")
        change(id) { fields in
            switch path {
            case "/:/scrobble":
                fields.merge(["viewCount": (fields["viewCount"] as? Int ?? 0) + 1, "lastViewedAt": now]) { $1 }
                fields["viewOffset"] = nil
            case "/:/unscrobble": ["viewCount", "viewOffset", "lastViewedAt"].forEach { fields[$0] = nil }
            case "/:/progress": fields.merge(["viewOffset": Int(query["time"] ?? "") ?? 0, "lastViewedAt": now]) { $1 }
            case "/:/rate": fields["userRating"] = Int(query["rating"] ?? "").flatMap { $0 > 0 ? $0 : nil }
            default: break
            }
        }
    }

    private func answer(_ container: [String: Any]) -> (Data, HTTPURLResponse) {
        ((try? JSONSerialization.data(withJSONObject: ["MediaContainer": container])) ?? Data(), HTTPURLResponse(url: URL(string: "http://home")!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

@Suite("In step", .serialized, .hasItsOwnServers)
@MainActor
struct InStepTests {
    private static let day = 86_400
    private let api = APIClient(baseURL: URL(string: "http://127.0.0.1:9")!, token: "none")
    private let shelf = StepShelf(directory: FileManager.default.temporaryDirectory.appendingPathComponent("step-\(UUID().uuidString)"))
    private let one: SmallServer, other: SmallServer
    private let pair: StepPair

    private nonisolated static func film(_ id: String, _ name: String, _ more: [String: Any] = [:]) -> [String: Any] {
        ["ratingKey": id, "type": "movie", "title": name, "year": 2020].merging(more) { $1 }
    }

    private nonisolated static func show(_ id: String, _ episodes: [[String: Any]]) -> [[String: Any]] {
        [["ratingKey": id, "type": "show", "title": "Salt", "year": 2020]] + episodes.enumerated().map { place, more in
            ["ratingKey": "\(id)\(place + 1)", "type": "episode", "title": "E", "grandparentRatingKey": id, "parentIndex": 1, "index": place + 1].merging(more) { $1 }
        }
    }

    init() {
        let now = 1_800_000_000
        one = SmallServer([
            Self.film("1", "Alder", ["viewCount": 1, "lastViewedAt": now - 400 * Self.day]), Self.film("2", "Birch"), Self.film("3", "Cedar"), Self.film("5", "Elm: The Tree"),
        ] + Self.show("7", [[:], [:], [:]]), clock: now)
        other = SmallServer([
            Self.film("21", "Alder"), Self.film("22", "Birch", ["viewOffset": 600_000, "lastViewedAt": now - 300 * Self.day]), Self.film("23", "Cedar"), Self.film("25", "Elm - The Tree"),
        ] + Self.show("27", [[:], [:], [:]]), clock: now)
        func member(_ seat: Int, _ name: String) -> ServerMember {
            ServerMember(seat: .init(rawValue: seat), kind: .plex, id: name, name: name, addresses: [URL(string: "http://\(name):1")!])
        }
        let members = [member(2, "one"), member(3, "other")]
        pair = StepPair(one: Home(members[0]), other: Home(members[1]), viewer: "v")
        ServerFleet.install(ServerFleet([.init(member: members[0], server: one), .init(member: members[1], server: other)], books: [:]))
    }

    private func keeper() -> StepKeeper { StepKeeper(pair, api: api, shelf: shelf, patience: []) }

    private func tearDown() {
        ServerFleet.install(nil)
        try? FileManager.default.removeItem(at: shelf.directory)
    }

    @Test func bothLearnWhatTheOtherKnowsAndThenOnlyWhatIsNew() async throws {
        defer { tearDown() }
        #expect(try await keeper().round() == ["3~21", "2~2"])
        #expect(await one.state("2") == "views 0 place 600 stars 0")
        #expect(await other.state("21") == "views 1 place 0 stars 0")
        await one.forgetWrites()

        await other.happened(to: "273", ["viewCount": 1])
        let keeper = keeper()
        #expect(try await keeper.round() == ["2~73"], "the book was kept")
        #expect(await one.writes == ["scrobble 73"])
        #expect(try await keeper.round().isEmpty, "what it was just told is no news")
        #expect(await one.writes.count == 1)
        #expect(await other.writes == ["scrobble 21"])
    }

    @Test func theServerThatMovedIsRightWhateverTheDatesSay() async throws {
        defer { tearDown() }
        let keeper = keeper()
        _ = try await keeper.round()
        await one.happened(to: "3", ["viewOffset": 300_000])
        #expect(try await keeper.follow(["2~3"]) == ["3~23"])
        let begun = 1_800_000_150
        await one.happened(to: "3", ["viewOffset": 900_000], at: begun)
        #expect(try await keeper.round() == ["3~23"], "a server may date a film by when it was begun")
        #expect(await other.state("23") == "views 0 place 900 stars 0")
        #expect(await one.state("3") == "views 0 place 900 stars 0", "and nothing is set back")
        #expect(try await keeper.follow(["3~23", "2~3"]).isEmpty)
    }

    @Test func aFilmWatchedBeforeTheOtherServerHasItIsToldWhenItArrives() async throws {
        defer { tearDown() }
        let keeper = keeper()
        _ = try await keeper.round()
        await one.add(Self.film("9", "Fir"))
        await one.happened(to: "9", ["viewCount": 1])
        #expect(try await keeper.round().isEmpty)
        #expect(try await keeper.round().isEmpty)
        await other.add(Self.film("29", "Fir"))
        #expect(try await keeper.round() == ["3~29"])
        #expect(try await keeper.round().isEmpty)
        #expect(await other.state("29") == "views 1 place 0 stars 0")
    }

    @Test func aTitleIsFoundByItsLongestWordWhereTheDotsDiffer() async throws {
        defer { tearDown() }
        await one.happened(to: "5", ["viewCount": 1])
        #expect(try await keeper().round().contains("3~25"))
        await one.add(Self.film("8", "Oak: Return of the Acorn"))
        await other.add(Self.film("28", "Oak – Return of the Acorn"))
        await one.happened(to: "8", ["viewCount": 1])
        #expect(try await keeper().round() == ["3~28"])
    }

    @Test func whatIsTakenBackHereIsTakenBackThereAndWaitsForAServerThatIsAway() async throws {
        defer { tearDown() }
        let keeper = keeper()
        await one.happened(to: "71", ["viewCount": 1])
        await one.happened(to: "72", ["viewCount": 1])
        _ = try await keeper.round()
        #expect(await other.state("271") == "views 1 place 0 stars 0")

        await other.go(away: true)
        for id in ["71", "72"] { try await api.requestOnce(.unscrobble(ratingKey: "2~\(id)")) }
        await #expect(throws: (any Error).self) { try await keeper.pass(on: .unwatched, of: ["2~7"]) }
        await #expect(throws: (any Error).self) { try await keeper.pass(on: .rated(8), of: ["2~7"]) }
        await other.go(away: false)
        #expect(try await self.keeper().round().isEmpty)
        #expect(await other.state("271") == "views 0 place 0 stars 0")
        #expect(await other.state("272") == "views 0 place 0 stars 0")
        #expect(await other.state("27") == "views 0 place 0 stars 8")
        await other.forgetWrites()
        #expect(try await self.keeper().round().isEmpty)
        #expect(await other.writes.isEmpty, "it was said once")
    }

    @Test func aServerThatGoesAwayHalfWayHearsOfEverythingTheNextTime() async throws {
        defer { tearDown() }
        let keeper = keeper()
        _ = try await keeper.round()
        await one.happened(to: "3", ["viewCount": 1])
        await other.go(away: true)
        await #expect(throws: (any Error).self) { try await keeper.follow(["2~3"]) }
        await other.go(away: false)
        #expect(try await keeper.round() == ["3~23"])
    }

    @Test func aTitleFinishedAgainCountsOnceMoreAndOneBegunAgainOnlyMoves() async throws {
        defer { tearDown() }
        let keeper = keeper()
        _ = try await keeper.round()
        await one.happened(to: "1", ["viewCount": 4, "viewOffset": 700_000])
        _ = try await keeper.follow(["2~1"])
        #expect(await other.state("21") == "views 1 place 700 stars 0")
        await one.happened(to: "1", ["viewCount": 4, "viewOffset": 0])
        _ = try await keeper.follow(["2~1"])
        #expect(await other.state("21") == "views 2 place 0 stars 0")
    }

    // MARK: The app

    private func settings() throws -> UserDefaults { try #require(UserDefaults(suiteName: "step-\(UUID().uuidString)")) }

    private func inStep(_ defaults: UserDefaults, isUnlocked: Bool = true) -> InStep {
        var environment = InStep.Environment()
        environment.pairs = { [pair] in [pair] }
        environment.isUnlocked = { isUnlocked }
        nonisolated(unsafe) let kept = defaults
        environment.defaults = { kept }
        environment.shelf = shelf
        environment.gathering = .milliseconds(30)
        environment.courtesy = { .milliseconds(30) }
        return InStep(environment: environment)
    }

    private func wait(_ isDone: () async -> Bool) async throws {
        for _ in 0..<200 where !(await isDone()) { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func nothingHappensUntilTheViewerTurnsItOn() async throws {
        defer { tearDown() }
        let inStep = inStep(try settings())
        inStep.attach(api: api)
        inStep.did(["2~3"])
        try await Task.sleep(for: .milliseconds(150))
        #expect(inStep.state == .off)
        #expect(await one.reads == 0)
        #expect(inStep.isOffered && !inStep.isOn)

        inStep.setOn(true)
        try await wait { if case .same(.some) = inStep.state { true } else { false } }
        #expect(await other.state("21") == "views 1 place 0 stars 0")
        await one.happened(to: "3", ["viewCount": 1])
        inStep.did(["2~3", "2~7"])
        try await wait { await other.state("23") == "views 1 place 0 stars 0" }
        #expect(await other.state("23") == "views 1 place 0 stars 0")

        inStep.setOn(false)
        #expect(inStep.state == .off)
        #expect(shelf.book(pair.name) == nil, "what was known of the servers is gone")
        inStep.detach()
    }

    @Test func withoutProNothingIsRead() async throws {
        defer { tearDown() }
        let inStep = inStep(try settings(), isUnlocked: false)
        inStep.attach(api: api)
        inStep.setOn(true)
        try await Task.sleep(for: .milliseconds(150))
        #expect(await one.reads == 0)
        inStep.detach()
    }

    @Test func aServerThatIsAwayIsSaidToBe() async throws {
        defer { tearDown() }
        await other.go(away: true)
        let inStep = inStep(try settings())
        inStep.attach(api: api)
        inStep.setOn(true)
        try await wait { inStep.state == .waiting }
        #expect(inStep.state == .waiting)
        await other.go(away: false)
        inStep.look()
        try await wait { if case .same(.some) = inStep.state { true } else { false } }
        #expect(await other.state("21") == "views 1 place 0 stars 0")
        inStep.detach()
    }
}
