@testable import CrucibleCore
import Foundation
import Testing

/// What the system does in a call, as `AVDelegatingPlaybackCoordinator` was seen to: it keeps one playhead for each title, gathers whoever is in
/// a title before it runs, and tells only those in the same title of it. It says one thing at a time and nothing new until that is answered;
/// what a device wished itself meanwhile it is not told at all. Whoever is alone waits for company before anything runs.
@MainActor
final class CallRoom {
    enum Playhead { case stands(Double), gathers(Double), runs(from: Double, at: Double) }

    private static let notice = 0.15
    private static let loneliness: Duration = .seconds(9)

    private(set) var title: CalledTitle
    private(set) var seats: [CallSeat] = []
    private var playheads: [String: Playhead] = [:]
    private var awaited: Set<String> = []

    init(_ title: CalledTitle) { self.title = title }

    func seat(_ name: String) -> CallSeat { CallSeat(name, in: self) }

    func come(_ seat: CallSeat) {
        seats.append(seat)
        countEveryone()
    }

    func go(_ seat: CallSeat) {
        seats.removeAll { $0 === seat }
        countEveryone()
        isReady(seat)
    }

    private func countEveryone() { seats.forEach { $0.hear(.others(seats.count - 1)) } }

    func turn(to title: CalledTitle) {
        self.title = title
        seats.forEach { $0.hear(.title(title)) }
    }

    func follow(_ seat: CallSeat, from playhead: Playhead) {
        guard let followed = seat.followed else { return }
        guard let known = playheads[followed], !followers(of: followed).filter({ $0 !== seat }).isEmpty else { return playheads[followed] = playhead }
        tell(seat, known)
    }

    func unfollow(_ seat: CallSeat) { isReady(seat) }

    func run(_ seat: CallSeat) {
        guard let title = seat.followed else { return }
        switch playheads[title] ?? .stands(0) {
        case .stands(let place): gather(title, at: place, by: seat)
        case .gathers: break
        case .runs(let from, let at): tell(seat, .runs(from: from, at: at))
        }
    }

    func hold(_ seat: CallSeat) {
        guard let title = seat.followed else { return }
        spread(.stands(place(in: title)), in: title, by: seat)
    }

    func move(_ seat: CallSeat, to place: Double) {
        guard let title = seat.followed else { return }
        if case .stands = playheads[title] ?? .stands(0) { spread(.stands(place), in: title, by: seat) } else { gather(title, at: place, by: seat) }
    }

    func recall(_ seat: CallSeat) { seat.followed.flatMap { playheads[$0] }.map { tell(seat, $0) } }

    func place(in title: String) -> Double {
        switch playheads[title] ?? .stands(0) {
        case .stands(let place), .gathers(let place): place
        case .runs(let from, let at): from + max(0, TogetherClock.now - at)
        }
    }

    private func followers(of title: String) -> [CallSeat] { seats.filter { $0.followed == title && !$0.isStalled } }

    private func spread(_ playhead: Playhead, in title: String, by seat: CallSeat?) {
        playheads[title] = playhead
        for listener in followers(of: title) {
            guard listener.isAnswering else { tell(listener, playhead); continue }
            if listener !== seat { listener.hasMissed = true }
        }
    }

    private func gather(_ title: String, at place: Double, by seat: CallSeat?) {
        awaited = Set(followers(of: title).map(\.id))
        spread(.gathers(place), in: title, by: seat)
    }

    private func tell(_ seat: CallSeat, _ playhead: Playhead) {
        switch playhead {
        case .stands(let place): seat.hear(.hold(place: place))
        case .gathers(let place):
            awaited.insert(seat.id)
            let question = UUID()
            seat.question = question
            seat.hear(.gather(place: place) { [weak self, weak seat] in
                guard let self, let seat, seat.question == question else { return }
                seat.question = nil
                if seat.hasMissed {
                    seat.hasMissed = false
                    recall(seat)
                } else {
                    isReady(seat)
                }
            })
        case .runs(let from, let at): seat.hear(.run(from: from, at: at))
        }
    }

    private func isReady(_ seat: CallSeat) {
        guard awaited.remove(seat.id) != nil, awaited.isEmpty else { return }
        for (title, playhead) in playheads {
            guard case .gathers(let place) = playhead, !followers(of: title).isEmpty else { continue }
            Task {
                if followers(of: title).count < 2 { try? await Task.sleep(for: Self.loneliness) }
                spread(.runs(from: place, at: TogetherClock.now + Self.notice), in: title, by: nil)
            }
        }
    }
}

@MainActor
final class CallSeat: SharedCall {
    var onNews: (@MainActor (SharedCallNews) -> Void)?
    let id: String
    private let room: CallRoom
    private(set) var followed: String?
    private(set) var isStalled = false
    private(set) var isIn = false
    var question: UUID?
    var hasMissed = false
    private var news: [SharedCallNews] = []

    init(_ id: String, in room: CallRoom) {
        self.id = id
        self.room = room
    }

    var isAnswering: Bool { question != nil }

    /// The system speaks from a queue of its own, so its word comes a moment later and in order.
    func hear(_ word: SharedCallNews) {
        news.append(word)
        Task {
            guard !news.isEmpty else { return }
            onNews?(news.removeFirst())
        }
    }

    var title: CalledTitle {
        get { room.title }
        set { room.turn(to: newValue) }
    }

    var others: Int { room.seats.filter { $0 !== self }.count }

    func join() {
        isIn = true
        room.come(self)
    }

    func leave() {
        isIn = false
        room.go(self)
    }

    func follow(_ identifier: String, from order: TogetherOrder) {
        followed = identifier
        question = nil
        switch order {
        case .run(let from, let at): room.follow(self, from: .runs(from: from, at: at))
        case .hold(let place), .gather(let place): room.follow(self, from: .stands(place))
        }
    }

    func unfollow() {
        (followed, question, isStalled) = (nil, nil, false)
        room.unfollow(self)
    }

    func run() { room.run(self) }
    func hold() { room.hold(self) }
    func move(to place: Double) { room.move(self, to: place) }
    func recall() { room.recall(self) }
    func stall() { isStalled = true }

    func recover() {
        isStalled = false
        recall()
    }
}

/// Watching together in a call: everyone with a server of their own, on which the same title has another number.
@Suite("Together in a call")
@MainActor
struct TogetherCallTests {
    @MainActor
    final class Door: CallDoor {
        var isInCall = true
        var answer: Result<CallAnswer, Together.Trouble> = .success(.shared)
        private(set) var offered: [CalledTitle] = []

        func offer(_ title: CalledTitle) async throws -> CallAnswer {
            offered.append(title)
            return try answer.get()
        }
    }

    /// Someone in the call, with a library and a player that opens whatever the group turns to.
    @MainActor
    final class Viewer {
        let name: String
        let together: Together
        let door = Door()
        let server = DetailStubServer()
        private(set) var player: CountingPlayer?
        private(set) var opened: [String] = []
        private(set) var changes: [Together.Change] = []
        private let pace: Double

        init(_ name: String, opensIn pace: Double = 0.1) {
            self.name = name
            self.pace = pace
            var open: (String) -> Void = { _ in }
            let facts = SharedSite { request in
                let number = request.url?.path.contains("501") == true ? 501 : 77
                return (Data(#"{"kind":"movie","tmdb":\#(number),"title":"\#(number == 501 ? "Glass Harbour" : "Ironwood")","year":2021}"#.utf8), 200)
            }
            let pages = SharedTitles(site: facts, isTraktConnected: { false }, elsewhere: { _, _ in nil })
            together = Together(openTitle: { open($0) }, titles: { CalledTitles(api: $0, pages: pages) })
            together.door = door
            open = { [weak self] in self?.play($0) }
            _ = together.observe { [weak self] in self?.changes.append($0) }
        }

        /// Puts a film of this number in the viewer's library.
        func have(_ key: String, _ title: String, tmdb: Int) {
            let item: [String: Any] = ["ratingKey": key, "type": "movie", "title": title, "year": 2021, "Guid": [["id": "tmdb://\(tmdb)"]]]
            server.reply(path: "/library/metadata/\(key)", body: ["MediaContainer": ["size": 1, "Metadata": [item]]])
            films.append(item)
            server.reply(path: "/hubs/search", body: ["MediaContainer": ["Hub": [["type": "movie", "Metadata": films]]]])
        }

        private var films: [[String: Any]] = []

        func play(_ key: String) {
            opened.append(key)
            Task {
                try? await Task.sleep(for: .seconds(pace))
                let place = together.place(toBegin: key) ?? 0
                let player = CountingPlayer(at: place)
                player.onChange = { [weak self] in self?.together.look() }
                let before = self.player
                self.player = player
                before.map(together.ended)
                together.began(player, of: key, at: place)
            }
        }
    }

    private static func glass(from server: String? = nil) -> CalledTitle {
        CalledTitle(identifier: "/movie/501", name: "Glass Harbour", page: URL(string: "https://crucible.midgarcorp.cc/movie/501-glass-harbour"),
                    server: server, ratingKey: "4", place: 30)
    }

    private func pair() -> (Viewer, Viewer) {
        let (marcus, noor) = (Viewer("Marcus"), Viewer("Noor", opensIn: 0.3))
        marcus.have("4", "Glass Harbour", tmdb: 501)
        marcus.have("5", "Ironwood", tmdb: 77)
        noor.have("904", "Glass Harbour", tmdb: 501)
        noor.have("905", "Ironwood", tmdb: 77)
        return (marcus, noor)
    }

    /// Marcus offers a film, and both come into the group that makes.
    private func together(_ marcus: Viewer, _ noor: Viewer, at place: Double = 30) async throws -> CallRoom {
        try await marcus.together.start("4", at: place, named: "Glass Harbour", api: marcus.server.client)
        let room = CallRoom(try #require(marcus.door.offered.last))
        try await marcus.together.receive(room.seat("Marcus"), api: marcus.server.client)
        try await noor.together.receive(room.seat("Noor"), api: noor.server.client)
        return room
    }

    private func distance(_ one: Viewer, _ other: Viewer) -> Double? {
        guard let a = one.player, let b = other.player, a.isRunning, b.isRunning else { return nil }
        return abs(a.place - b.place)
    }

    @Test("Everyone plays their own copy, whatever its number on their server, and stays together")
    func together() async throws {
        let (marcus, noor) = pair()
        let room = try await together(marcus, noor)
        try await Task.sleep(for: .seconds(2.5))
        #expect(marcus.opened == ["4"])
        #expect(noor.opened == ["904"])
        #expect(try #require(distance(marcus, noor)) < 0.15)
        #expect(abs(try #require(marcus.player).place - room.place(in: "/movie/501")) < 0.15)
        #expect(marcus.together.status == TogetherCopy.with(1))
    }

    @Test("A pause is a pause for everyone, and so is a jump")
    func wishes() async throws {
        let (marcus, noor) = pair()
        let room = try await together(marcus, noor)
        try await Task.sleep(for: .seconds(1.5))
        noor.player?.stop()
        try await Task.sleep(for: .seconds(0.6))
        #expect(marcus.player?.isRunning == false)
        #expect(abs(try #require(marcus.player).place - (try #require(noor.player)).place) < 0.5)
        marcus.player?.run()
        try await Task.sleep(for: .seconds(1.5))
        #expect(try #require(distance(marcus, noor)) < 0.2)
        marcus.player?.jump(to: 600)
        try await Task.sleep(for: .seconds(2))
        #expect(try #require(noor.player).place > 600)
        #expect(try #require(distance(marcus, noor)) < 0.2)
        #expect(room.place(in: "/movie/501") > 600)
    }

    @Test("Whoever comes late begins where the group is")
    func late() async throws {
        let (marcus, noor) = pair()
        try await marcus.together.start("4", at: 0, named: "Glass Harbour", api: marcus.server.client)
        let room = CallRoom(try #require(marcus.door.offered.last))
        try await marcus.together.receive(room.seat("Marcus"), api: marcus.server.client)
        #expect(marcus.together.status == TogetherCopy.alone)
        try await Task.sleep(for: .seconds(3.5))
        try await noor.together.receive(room.seat("Noor"), api: noor.server.client)
        try await Task.sleep(for: .seconds(1.6))
        #expect(try #require(noor.player).place > 3)
        #expect(try #require(distance(marcus, noor)) < 0.2)
        #expect(marcus.together.status == TogetherCopy.with(1))
    }

    @Test("Another title turns everyone to their own copy of it, once")
    func turns() async throws {
        let (marcus, noor) = pair()
        let room = try await together(marcus, noor)
        try await Task.sleep(for: .seconds(1))
        marcus.together.turns(to: "5", at: 0)
        noor.together.turns(to: "905", at: 0)
        marcus.play("5")
        noor.play("905")
        try await Task.sleep(for: .seconds(2.5))
        #expect(room.title.identifier == "/movie/77")
        #expect(marcus.opened == ["4", "5"])
        #expect(noor.opened == ["904", "905"])
        #expect(try #require(distance(marcus, noor)) < 0.2)
    }

    @Test("One viewer choosing another title takes the others along")
    func chooses() async throws {
        let (marcus, noor) = pair()
        _ = try await together(marcus, noor)
        try await Task.sleep(for: .seconds(1))
        noor.play("905")
        try await Task.sleep(for: .seconds(2.5))
        #expect(marcus.opened == ["4", "5"])
        #expect(try #require(distance(marcus, noor)) < 0.2)
    }

    @Test("Someone without the title is told which one it is, and is not in the group")
    func missing() async throws {
        let (marcus, noor) = (Viewer("Marcus"), Viewer("Noor"))
        marcus.have("4", "Glass Harbour", tmdb: 501)
        noor.have("905", "Ironwood", tmdb: 77)
        let room = CallRoom(Self.glass())
        let seat = room.seat("Noor")
        await #expect(throws: Together.Trouble.over(.missing("Glass Harbour"))) { try await noor.together.receive(seat, api: noor.server.client) }
        #expect(noor.together.group == nil)
        #expect(!seat.isIn)
        #expect(TogetherCopy.failure(Together.Trouble.over(.missing("Glass Harbour"))).contains("Glass Harbour"))
    }

    @Test("A title the group turns to that a viewer does not have ends the group for them alone")
    func turnsToMissing() async throws {
        let (marcus, noor) = pair()
        let room = CallRoom(Self.glass())
        try await marcus.together.receive(room.seat("Marcus"), api: marcus.server.client)
        let other = Viewer("Ada")
        other.have("14", "Glass Harbour", tmdb: 501)
        try await other.together.receive(room.seat("Ada"), api: other.server.client)
        try await Task.sleep(for: .seconds(0.5))
        marcus.play("5")
        try await Task.sleep(for: .seconds(1))
        #expect(other.changes.last == .over(.missing("Ironwood")))
        #expect(other.together.group == nil)
        #expect(marcus.together.group != nil)
        #expect(room.seats.count == 1)
        _ = noor
    }

    @Test("Whoever leaves goes on alone, and the last one waits for company")
    func leaves() async throws {
        let (marcus, noor) = pair()
        let room = try await together(marcus, noor)
        try await Task.sleep(for: .seconds(1.5))
        noor.together.leave()
        #expect(room.seats.count == 1)
        try await Task.sleep(for: .milliseconds(50))
        #expect(marcus.together.status == TogetherCopy.alone)
        #expect(noor.player?.isRunning == true)
        noor.player?.stop()
        try await Task.sleep(for: .seconds(0.4))
        #expect(marcus.player?.isRunning == true)
    }

    @Test("In a call a title is for the people in it, and out of one for those of its server where that keeps groups")
    func whoKeeps() async throws {
        let marcus = Viewer("Marcus")
        #expect(marcus.together.canGather(for: "4"))
        marcus.together.door = nil
        #expect(!marcus.together.canGather(for: "4"))
    }

    @Test("A viewer who would rather watch alone does, and one who thinks better of it stays where they are")
    func answers() async throws {
        let (marcus, _) = pair()
        marcus.door.answer = .success(.alone)
        try await marcus.together.start("4", at: 0, named: "Glass Harbour", api: marcus.server.client)
        #expect(marcus.opened == ["4"])
        marcus.door.answer = .success(.declined)
        try await marcus.together.start("5", at: 0, named: "Ironwood", api: marcus.server.client)
        #expect(marcus.opened == ["4"])
        marcus.door.answer = .failure(.needsCall)
        await #expect(throws: Together.Trouble.needsCall) { try await marcus.together.start("5", at: 0, named: "Ironwood", api: marcus.server.client) }
        #expect(TogetherCopy.failure(Together.Trouble.needsCall) == TogetherCopy.needsCall)
    }

    @Test("Whoever is alone waits for nobody, before others come and after they are gone")
    func alone() async throws {
        let (marcus, noor) = pair()
        try await marcus.together.start("4", at: 30, named: "Glass Harbour", api: marcus.server.client)
        let room = CallRoom(try #require(marcus.door.offered.last))
        try await marcus.together.receive(room.seat("Marcus"), api: marcus.server.client)
        try await Task.sleep(for: .seconds(0.7))
        #expect(marcus.player?.isRunning == true)
        marcus.player?.jump(to: 300)
        try await Task.sleep(for: .seconds(1))
        #expect(marcus.player?.isRunning == true)
        #expect(try #require(marcus.player).place > 300)
        marcus.player?.stop()
        try await Task.sleep(for: .seconds(0.5))
        #expect(marcus.player?.isRunning == false)
        marcus.player?.run()
        try await noor.together.receive(room.seat("Noor"), api: noor.server.client)
        try await Task.sleep(for: .seconds(2))
        #expect(try #require(distance(marcus, noor)) < 0.2)
        noor.together.leave()
        try await Task.sleep(for: .seconds(0.3))
        marcus.player?.jump(to: 900)
        try await Task.sleep(for: .seconds(1))
        #expect(marcus.player?.isRunning == true)
        #expect(try #require(marcus.player).place > 900)
    }

    @Test("Whoever comes to a group that everyone has left plays the title alone")
    func empty() async throws {
        let (marcus, noor) = pair()
        let room = CallRoom(Self.glass())
        try await noor.together.receive(room.seat("Noor"), api: noor.server.client)
        #expect(noor.player == nil)
        try await Task.sleep(for: .seconds(3.6))
        #expect(noor.player?.isRunning == true)
        _ = marcus
    }

    @Test("Jumps one after another end where the last one went, for everyone")
    func jumps() async throws {
        let (marcus, noor) = pair()
        let room = try await together(marcus, noor)
        try await Task.sleep(for: .seconds(1.5))
        for place in [600.0, 1200, 1800] {
            marcus.player?.jump(to: place)
            try await Task.sleep(for: .seconds(0.35))
        }
        try await Task.sleep(for: .seconds(2.5))
        #expect(room.place(in: "/movie/501") > 1800)
        #expect(try #require(marcus.player).place > 1800)
        #expect(try #require(distance(marcus, noor)) < 0.2)
    }

    @Test("A title survives the way through a call")
    func travels() throws {
        let title = Self.glass(from: "abc")
        #expect(try JSONDecoder().decode(CalledTitle.self, from: JSONEncoder().encode(title)) == title)
    }
}
