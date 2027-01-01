@testable import CrucibleCore
import Foundation
import Testing

/// A player that only counts, with a real one's slowness.
@MainActor
final class CountingPlayer: TogetherPlayer {
    private let startLag: Double
    private let jumpTime: Double
    private var anchor: (place: Double, at: Double)
    private var pace = 1.0
    private var busyUntil = 0.0
    private(set) var isRunning = false
    var onChange: (() -> Void)?

    init(at place: Double, startLag: Double = 0.1, jumpTime: Double = 0.3) {
        (self.startLag, self.jumpTime) = (startLag, jumpTime)
        anchor = (place, TogetherClock.now)
    }

    var place: Double { isRunning ? anchor.place + max(0, TogetherClock.now - anchor.at) * pace : anchor.place }

    var togetherReading: TogetherReading? {
        TogetherReading(place: place, motion: TogetherClock.now < busyUntil ? .busy : isRunning && TogetherClock.now >= anchor.at ? .running : .still)
    }

    func take(_ step: TogetherStep) {
        switch step {
        case .play: run()
        case .pause: stop()
        case .move(let place): jump(to: place)
        case .pace(let pace):
            anchor = (place, TogetherClock.now)
            self.pace = pace
        case .ask, .ready, .waiting: break
        }
    }

    func groupChanged() {}

    func run() {
        guard !isRunning else { return }
        anchor.at = TogetherClock.now + startLag
        isRunning = true
        changed(after: startLag)
    }

    func stop() {
        anchor = (place, TogetherClock.now)
        isRunning = false
        changed(after: 0)
    }

    func jump(to place: Double) {
        busyUntil = TogetherClock.now + jumpTime
        anchor = (place, busyUntil)
        changed(after: jumpTime)
    }

    private func changed(after wait: Double) {
        Task {
            try? await Task.sleep(for: .seconds(wait + 0.005))
            onChange?()
        }
    }
}

/// Viewers in one group on a real Jellyfin server, each with a device and an account of their own. Told of the server as
/// `MoveHouseLiveTests` is.
@Suite("Together live", .enabled(if: ProcessInfo.processInfo.environment["CRUCIBLE_MOVE_JELLYFIN"] != nil), .serialized)
@MainActor
struct TogetherLiveTests {
    @MainActor
    final class Viewer {
        let together: Together
        private(set) var player: CountingPlayer?
        private(set) var opened: [String] = []
        private(set) var changes: [Together.Change] = []
        let server: JellyfinServer
        private let ear: Task<Void, Never>

        init(_ name: String, startLag: Double = 0.1, jumpTime: Double = 0.3) async throws {
            let account = try await LiveHouses.account(name, on: "JELLYFIN", in: 2)
            let device = "together-\(name.replacingOccurrences(of: " ", with: "-"))"
            let server = JellyfinServer(address: account.member.addresses[0], token: account.token, userID: account.server.userID, deviceID: device) { request in
                let (data, response) = try await APIClient.send(request)
                return (data, response.statusCode)
            }
            let (translator, hub) = (JellyfinTranslator(server: server), ServerEventHub())
            let request = try #require(JellyfinEventLine.request(to: .jellyfin, at: account.member.addresses[0], token: account.token, deviceID: device))
            self.server = server
            ear = Task {
                _ = await JellyfinEventLine.listen(request, playing: { [] }, opened: { _ in await translator.takeOrders() }, deliver: { await hub.receive($0) })
            }
            var open: (String) -> Void = { _ in }
            together = Together(openTitle: { open($0) }) { seat in
                SyncPlayLine(seat: seat, hub: hub) { question, _ in
                    let words = Dictionary(question.query.map { ($0.name, $0.value ?? "") }) { $1 }
                    guard case .json(let data) = try await translator.answer(JellyfinQuestion(method: question.method, path: question.path, query: words)) else { return Data() }
                    return data
                }
            }
            open = { [weak self] in self?.open($0, startLag: startLag, jumpTime: jumpTime) }
            _ = together.observe { [weak self] in self?.changes.append($0) }
        }

        deinit { ear.cancel() }

        func open(_ title: String, at place: Double? = nil, startLag: Double = 0.1, jumpTime: Double = 0.3) {
            opened.append(title)
            if let player { together.ended(player) }
            let start = place ?? together.place(toBegin: title) ?? 0
            let player = CountingPlayer(at: start, startLag: startLag, jumpTime: jumpTime)
            player.onChange = { [weak self] in self?.together.look() }
            self.player = player
            together.began(player, of: title, at: start)
        }

        var place: Double { player?.place ?? -1 }
        var isRunning: Bool { player?.togetherReading?.motion == .running }
    }

    private let api = APIClient(baseURL: URL(string: "http://127.0.0.1:9")!, token: "none")

    private func films(_ viewer: Viewer) async throws -> [String] {
        try await viewer.server.ask(JellyfinPage.self, "/Items", ["includeItemTypes": "Movie", "recursive": "true", "userId": viewer.server.userID, "sortBy": "SortName"]).items.map(\.id)
    }

    private func wait(_ seconds: Double = 12, until holds: () -> Bool) async throws {
        let deadline = TogetherClock.now + seconds
        while !holds() {
            try #require(TogetherClock.now < deadline, "nothing came of it in \(seconds) s")
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// The widest the two were apart in `seconds` of watching.
    private func apart(_ one: Viewer, _ other: Viewer, for seconds: Double) async throws -> Double {
        var widest = 0.0
        let end = TogetherClock.now + seconds
        while TogetherClock.now < end {
            widest = max(widest, abs(one.place - other.place))
            try await Task.sleep(for: .milliseconds(25))
        }
        return widest
    }

    @Test("Two viewers start, pause, jump, go on to another title and part as one") func twoViewers() async throws {
        let (marcus, noor) = (try await Viewer("Move Evening"), try await Viewer("Move Night", startLag: 0.35, jumpTime: 1.4))
        defer { [marcus, noor].forEach { $0.together.leave() } }
        let films = try await films(marcus)
        marcus.open(films[0], at: 600)
        marcus.player?.run()
        try await marcus.together.start(films[0], at: 600, named: "Evening", api: api)
        try await wait { marcus.isRunning }
        #expect(marcus.together.group?.people == ["Move Evening"])

        let offers = await SyncPlayLine.groups(at: .first) { question, _ in
            guard case .json(let data) = try await JellyfinTranslator(server: noor.server).answer(JellyfinQuestion(path: question.path)) else { return Data() }
            return data
        }
        let offer = try #require(offers.first { $0.name == "Evening" })
        #expect(offer.people == ["Move Evening"])
        try await noor.together.join(offer, api: api)
        try await wait { noor.isRunning && marcus.isRunning }
        #expect(noor.opened == [films[0]])
        #expect(marcus.together.group?.people.sorted() == ["Move Evening", "Move Night"])
        #expect(marcus.changes.contains(.person("Move Night", isHere: true)))
        try await Task.sleep(for: .seconds(3))
        let together = try await apart(marcus, noor, for: 8)
        #expect(together < 0.3)

        noor.player?.stop()
        try await wait { !marcus.isRunning && !noor.isRunning }
        try await Task.sleep(for: .seconds(2))
        #expect(abs(marcus.place - noor.place) < 0.5)

        marcus.player?.jump(to: 2400)
        try await wait { abs(noor.place - 2400) < 0.5 }
        marcus.player?.run()
        try await wait { marcus.isRunning && noor.isRunning }
        try await Task.sleep(for: .seconds(3))
        let afterTheJump = try await apart(marcus, noor, for: 5)
        #expect(afterTheJump < 0.15)
        #expect(marcus.place > 2403)

        noor.open(films[1], at: 0, startLag: 0.35, jumpTime: 1.4)
        try await wait { marcus.opened.last == films[1] && marcus.isRunning && noor.isRunning }
        try await Task.sleep(for: .seconds(3))
        let inTheNext = try await apart(marcus, noor, for: 5)
        #expect(inTheNext < 0.15)
        #expect(marcus.opened == [films[0], films[1]])

        noor.together.leave()
        try await wait { marcus.together.group?.people == ["Move Evening"] }
        #expect(marcus.isRunning && noor.isRunning)
        print("apart: \(together) s, after a jump \(afterTheJump) s, in the next title \(inTheNext) s")
    }

    @Test("A group that is over cannot be joined") func goneGroup() async throws {
        let viewer = try await Viewer("Move Night")
        await #expect(throws: Together.Trouble.over(.gone)) {
            try await viewer.together.join(TogetherGroup(id: UUID().uuidString, name: "", people: []), api: api)
        }
        #expect(viewer.together.group == nil)
    }
}
