import Foundation
import Testing

@testable import CrucibleCore

/// Players with the faults of real ones, a group that decides as Jellyfin's does, and a wire between them, in time that is only counted.
private final class Room {
    enum Message { case order(TogetherOrder), ask(TogetherWish, Int), ready(Double, Int), waiting(Int) }

    final class Seat {
        var follower: TogetherFollower
        var place = 0.0
        var isRunning = false
        var pace = 1.0
        var busyUntil = 0.0
        var startsAt: Double?
        var starvedUntil = 0.0
        var nextLook = 0.0
        let startLag: Double
        let jumpTime: ClosedRange<Double>
        let clockError: Double
        let wire: ClosedRange<Double>
        /// When the last message left and the last one came, which none overtakes.
        var (sentUntil, toldUntil) = (0.0, 0.0)
        /// How much faster this device's picture runs than it should.
        let haste: Double
        /// Says that it runs as soon as it is told to, before its picture does.
        let isHasty: Bool

        init(_ order: TogetherOrder, using random: inout Dice) {
            follower = TogetherFollower(order)
            startLag = .random(in: 0.01...0.4, using: &random)
            jumpTime = [0.05...0.3, 0.3...1.2, 1...4][Int.random(in: 0..<3, using: &random)]
            clockError = .random(in: -0.02...0.02, using: &random)
            wire = [0.002...0.01, 0.02...0.09, 0.05...0.25][Int.random(in: 0..<3, using: &random)]
            haste = .random(in: -0.0004...0.0004, using: &random)
            isHasty = .random(using: &random)
        }

        func motion(at now: Double) -> TogetherReading.Motion {
            if now < busyUntil { return .busy }
            if isHasty, startsAt != nil { return .running }
            guard isRunning else { return now < starvedUntil ? .busy : .still }
            return now < starvedUntil ? .starved : .running
        }
    }

    struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = (state ^ (state >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }

    var random: Dice
    var now = 100.0
    var seats: [Seat] = []
    private var post: [(at: Double, to: Int?, message: Message)] = []
    private(set) var order: TogetherOrder
    private var unready: Set<Int> = []
    private var resumes = true
    private(set) var asked: [TogetherWish] = []

    init(seed: UInt64, people: Int, place: Double = 50) {
        random = Dice(state: seed)
        order = .gather(place: place)
        seats = (0..<people).map { _ in Seat(.gather(place: place), using: &random) }
        unready = Set(0..<people)
    }

    /// Where the group is now, and whether it runs.
    var agreed: (place: Double, runs: Bool) {
        switch order {
        case .run(let from, let at): (from + max(0, now - at), now >= at)
        case .hold(let place), .gather(let place): (place, false)
        }
    }

    func run(for seconds: Double, _ each: () -> Void = {}) {
        let end = now + seconds
        while now < end {
            now += 0.01
            deliver()
            for (index, seat) in seats.enumerated() { advance(seat, index) }
            each()
        }
    }

    // MARK: The viewers

    func press(_ wish: TogetherWish, at index: Int) {
        let seat = seats[index]
        switch wish {
        case .run: start(seat)
        case .hold: (seat.isRunning, seat.startsAt) = (false, nil)
        case .move(let place): jump(seat, to: place)
        }
        look(seat, index)
    }

    func starve(_ index: Int, for seconds: Double) { seats[index].starvedUntil = now + seconds }

    // MARK: The players

    private func advance(_ seat: Seat, _ index: Int) {
        let before = seat.motion(at: now - 0.01)
        if let startsAt = seat.startsAt, now >= startsAt, now >= seat.busyUntil {
            seat.startsAt = nil
            seat.isRunning = true
        }
        let motion = seat.motion(at: now)
        if motion == .running, seat.isRunning { seat.place += 0.01 * seat.pace * (1 + seat.haste) }
        if motion != before || now >= seat.nextLook { look(seat, index) }
    }

    private func look(_ seat: Seat, _ index: Int) {
        let here = now + seat.clockError
        perform(seat.follower.look(TogetherReading(place: seat.place, motion: seat.motion(at: now)), at: here), seat, index)
        seat.nextLook = seat.follower.nextLook(after: here, rhythm: 0.25) - seat.clockError
    }

    private func start(_ seat: Seat) {
        guard !seat.isRunning, seat.startsAt == nil else { return }
        seat.startsAt = now + seat.startLag
    }

    private func jump(_ seat: Seat, to place: Double) {
        seat.busyUntil = now + .random(in: seat.jumpTime, using: &random)
        seat.place = place
    }

    private func perform(_ steps: [TogetherStep], _ seat: Seat, _ index: Int) {
        for step in steps {
            switch step {
            case .play: start(seat)
            case .pause: (seat.isRunning, seat.startsAt) = (false, nil)
            case .move(let place): jump(seat, to: place)
            case .pace(let pace): seat.pace = pace
            case .ask(let wish): send(.ask(wish, index), from: seat)
            case .ready(let place): send(.ready(place, index), from: seat)
            case .waiting: send(.waiting(index), from: seat)
            }
        }
    }

    // MARK: The group

    private func send(_ message: Message, from seat: Seat) {
        seat.sentUntil = max(seat.sentUntil, now + .random(in: seat.wire, using: &random))
        post.append((seat.sentUntil, nil, message))
    }

    private func say(_ order: TogetherOrder, to some: some Sequence<Int>) {
        for index in some {
            let seat = seats[index]
            seat.toldUntil = max(seat.toldUntil, now + .random(in: seat.wire, using: &random))
            post.append((seat.toldUntil, index, .order(order)))
        }
    }

    private func deliver() {
        let due = post.enumerated().filter { $0.element.at <= now }.sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element)
        post.removeAll { $0.at <= now }
        for letter in due {
            if let to = letter.to, case .order(let order) = letter.message {
                seats[to].follower.take(order)
                look(seats[to], to)
            } else {
                hear(letter.message)
            }
        }
    }

    private func hear(_ message: Message) {
        let place = agreed.place
        switch message {
        case .order: break
        case .ask(let wish, _):
            asked.append(wish)
            switch wish {
            case .run where order.isWaiting && !resumes: resumes = true
            case .run:
                unready = []
                begin(at: place)
            case .hold where order.isWaiting: resumes = false
            case .hold:
                order = .hold(place: place)
                say(order, to: seats.indices)
            case .move(let target):
                if !order.isWaiting { resumes = isRunning }
                order = .gather(place: target)
                unready = Set(seats.indices)
                say(order, to: seats.indices)
            }
        case .waiting(let who):
            guard isRunning || order.isWaiting else { return say(.hold(place: place), to: [who]) }
            if isRunning { resumes = true }
            let others = Set(seats.indices).subtracting(unready).subtracting([who])
            order = .gather(place: place)
            unready.insert(who)
            say(.hold(place: place), to: others.sorted())
        case .ready(let at, let who):
            guard order.isWaiting else { return say(order, to: [who]) }
            guard abs(at - place) <= 0.5 else { return say(order, to: [who]) }
            unready.remove(who)
            guard unready.isEmpty else { return }
            if resumes { begin(at: place) } else {
                order = .hold(place: place)
                say(order, to: seats.indices)
            }
        }
    }

    private var isRunning: Bool { if case .run = order { true } else { false } }

    private func begin(at place: Double) {
        order = .run(from: place, at: now + 0.5)
        say(order, to: seats.indices)
    }
}

private extension TogetherOrder {
    var isWaiting: Bool { if case .gather = self { true } else { false } }
}

@Suite("Keeping a player in step with its group")
struct TogetherFollowerTests {
    @Test("A group starts together, and runs within a twentieth of a second from then on", arguments: 0..<40)
    func startsTogether(seed: Int) {
        let room = Room(seed: UInt64(seed), people: 2 + seed % 4)
        room.run(for: 20)
        #expect(room.agreed.runs)
        var worst = 0.0
        room.run(for: 20) {
            for seat in room.seats { worst = max(worst, abs(seat.place - room.agreed.place)) }
        }
        #expect(worst < 0.1, "\(worst)")
        #expect(room.asked.isEmpty)
    }

    @Test("Whatever its viewers press and whatever a player suffers, the group ends up at one place, doing one thing", arguments: 0..<300)
    func settles(seed: Int) {
        let room = Room(seed: UInt64(7_000 + seed), people: 2 + seed % 3)
        for _ in 0..<12 {
            room.run(for: .random(in: 0.05...9, using: &room.random))
            let who = Int.random(in: 0..<room.seats.count, using: &room.random)
            switch Int.random(in: 0..<6, using: &room.random) {
            case 0: room.press(.hold, at: who)
            case 1, 2: room.press(.run, at: who)
            case 3: room.press(.move(to: .random(in: 0...3000, using: &room.random)), at: who)
            case 4: room.press(.move(to: max(0, room.seats[who].place + [-10, 30, -5][Int.random(in: 0..<3, using: &room.random)])), at: who)
            default: room.starve(who, for: .random(in: 0.2...6, using: &room.random))
            }
        }
        room.run(for: 40)
        let asked = room.asked.count
        let (place, runs) = room.agreed
        for seat in room.seats {
            #expect(seat.motion(at: room.now) == (runs ? .running : .still))
            #expect(abs(seat.place - place) < (runs ? 0.1 : 0.45), "\(seat.place) is not \(place)")
        }
        room.run(for: 30)
        #expect(room.asked.count == asked)
    }

    @Test("A pause, a jump and a play of one viewer are everyone's")
    func wishes() {
        let room = Room(seed: 3, people: 3)
        room.run(for: 15)
        room.press(.hold, at: 1)
        room.run(for: 4)
        #expect(room.seats.allSatisfy { $0.motion(at: room.now) == .still })
        room.press(.move(to: 900), at: 2)
        room.run(for: 12)
        #expect(room.seats.allSatisfy { abs($0.place - 900) < 0.45 && $0.motion(at: room.now) == .still })
        room.press(.run, at: 0)
        room.run(for: 6)
        #expect(room.seats.allSatisfy { $0.motion(at: room.now) == .running && $0.place > 903 })
        #expect(room.asked == [.hold, .move(to: 900), .run])
    }

    @Test("A player that has to wait for more of the title makes the others wait for it, but not for a hiccup")
    func starves() {
        let room = Room(seed: 11, people: 2)
        room.run(for: 15)
        room.starve(0, for: 0.5)
        room.run(for: 0.9)
        #expect(room.agreed.runs)
        room.run(for: 20)
        #expect(room.seats.allSatisfy { abs($0.place - room.agreed.place) < 0.1 })
        room.starve(0, for: 5)
        room.run(for: 3)
        #expect(room.seats[1].motion(at: room.now) == .still)
        room.run(for: 12)
        #expect(room.seats.allSatisfy { $0.motion(at: room.now) == .running && abs($0.place - room.agreed.place) < 0.2 })
        #expect(room.asked.isEmpty)
    }

    @Test("A player that says it runs before its picture moves is left alone until it does, and told that much sooner the next time")
    func startsLate() {
        var follower = TogetherFollower(.run(from: 100, at: 10))
        #expect(follower.look(TogetherReading(place: 100, motion: .still), at: 9.9) == [.play])
        for step in 1...6 { #expect(follower.look(TogetherReading(place: 100, motion: .running), at: 9.9 + Double(step) * 0.1).isEmpty) }
        #expect(follower.look(TogetherReading(place: 100.1, motion: .running), at: 10.6) == [.pace(1.06)])
        #expect(abs(follower.habits.startLag - 0.35) < 0.001)
    }

    @Test("A wish no group answers is given up, and the player does what the group does")
    func unanswered() {
        var follower = TogetherFollower(.run(from: 100, at: 10))
        #expect(follower.look(TogetherReading(place: 100, motion: .still), at: 10) == [.play])
        _ = follower.look(TogetherReading(place: 101, motion: .running), at: 11)
        #expect(follower.look(TogetherReading(place: 101, motion: .still), at: 11.1) == [.ask(.hold)])
        #expect(follower.look(TogetherReading(place: 101, motion: .still), at: 16).isEmpty)
        #expect(follower.look(TogetherReading(place: 101, motion: .still), at: 17.2) == [.move(to: 107.5)])
    }

    @Test("The clock of the group is learned from the quickest answer")
    func clock() {
        var clock = TogetherClock()
        clock.learn(asked: 10, heard: 1010.4, said: 1010.4, answered: 10.5)
        clock.learn(asked: 20, heard: 1020.01, said: 1020.02, answered: 20.03)
        clock.learn(asked: 30, heard: 1030.3, said: 1030.3, answered: 30.9)
        #expect(abs(clock.here(1040) - 40) < 0.01)
        #expect(abs(clock.there(50) - 1050) < 0.01)
        #expect(abs(clock.ping - 0.02) < 0.001)
    }
}
