import Foundation
import MidgarCore

/// The screen that takes what a viewer did on one server to another, as every platform shows it.
///
/// ```swift
/// let move = MoveHouseModel.underWay ?? MoveHouseModel(api: api)
/// move.onChange = { [weak self] in self?.render() }
/// move.start()
/// ```
@MainActor
package final class MoveHouseModel {
    package enum Stage: Equatable {
        /// The server to move to is not known yet.
        case choosing
        /// Both servers are being read, this far.
        case reading(Double)
        case ready
        case moving(Double)
        /// The new server has everything but `refused` things it did not take.
        case done(refused: Int)
        /// The viewer, or the system in the background, stopped the move on its way.
        case halted
        case failed(MoveHouseError)
    }

    /// What the viewer can do now, the likeliest first.
    package enum Action: String, Identifiable, Sendable {
        /// Signs in to the server to move to (`ServerPurpose.moving`), after which the screen calls `welcome`.
        case signIn
        case move, stop, again
        /// The app opens with the new server from now on. The screen connects anew afterwards.
        case open

        package var id: String { rawValue }
    }

    package struct Environment: Sendable {
        package var homes: @Sendable () -> [Home] = { Home.all }
        /// Makes a server the one the app opens with.
        package var lead: @Sendable (Home) -> SeatChange? = { ServerRoster().lead($0.seat) }
        package var inStep: @MainActor @Sendable () -> InStep = { .shared }
        var survey: @Sendable (_ move: HouseMove, _ told: @escaping @Sendable (Double) -> Void) async throws -> MovePlan = { try await $0.survey(told: $1) }
        var carry: @Sendable (_ move: HouseMove, _ plan: MovePlan, _ told: @escaping @Sendable (Double) -> Void) async throws -> Int = { try await $0.carry(out: $1, told: $2) }

        package init() {}
    }

    /// The demo's own library has nothing to take anywhere.
    package nonisolated static var isOffered: Bool { !UserDefaults.standard.bool(forKey: DemoMode.activeKey) }

    /// The move that is under way. It goes on whatever screen the viewer is on, and Move House shows it again when opened.
    package private(set) static var underWay: MoveHouseModel?

    package var onChange: (() -> Void)?
    /// Only how far it is has changed.
    package var onStep: (() -> Void)?
    /// The app stays awake, or asks to go on in the background, while this is true.
    package var onMoving: ((Bool) -> Void)?

    package private(set) var homes: [Home]
    package private(set) var old: Home?
    package private(set) var new: Home?
    package private(set) var stage = Stage.choosing
    /// Everything there is to take along, whatever is chosen of it.
    package private(set) var plan: MovePlan?
    private var left: Set<Belonging> = []
    /// The move begins as soon as both servers are read.
    private var goesOn = false

    private let api: APIClient
    private let environment: Environment
    private var work: Task<Void, Never>?
    /// Counts what was begun and what was stopped, so that nothing says how far it is after its time.
    private var turn = 0

    package init(api: APIClient, environment: Environment = Environment()) {
        self.api = api
        self.environment = environment
        homes = environment.homes()
        old = homes.first
        new = homes.dropFirst().first
    }

    deinit {
        work?.cancel()
    }

    /// What the plan has something of, in the order it is shown.
    package var belongings: [(what: Belonging, count: Int, isTaken: Bool)] {
        guard let plan else { return [] }
        return Belonging.allCases.compactMap { what in
            let count = plan.count(of: what)
            return count > 0 ? (what, count, !left.contains(what)) : nil
        }
    }

    /// Whether pressing Move does anything. While both servers are being read it begins as soon as they are.
    package var isReady: Bool { isReading || stage == .ready && chosen?.isEmpty == false }

    package var actions: [Action] {
        switch stage {
        case .choosing: [.signIn]
        case .reading: [.move]
        case .ready: plan?.isEmpty == false ? [.move] : opening
        case .moving: [.stop]
        case .done(let refused): opening + (refused > 0 ? [.again] : [])
        case .halted, .failed: [.again]
        }
    }

    /// Crucible opens with the first of the homes already.
    private var opening: [Action] { new == homes.first ? [] : [.open] }

    private var chosen: MovePlan? { plan?.taking(Set(Belonging.allCases).subtracting(left)) }

    package func setTaken(_ isTaken: Bool, _ what: Belonging) {
        if isTaken { left.remove(what) } else { left.insert(what) }
        onChange?()
    }

    /// The viewer signed in to a server, which is where the move goes.
    package func welcome() {
        let known = Set(homes.map(\.id))
        homes = environment.homes()
        new = homes.first { !known.contains($0.id) } ?? new ?? homes.first { $0 != old }
        start()
    }

    /// The move goes the other way.
    package func turnAround() {
        guard new != nil, !isMoving else { return }
        swap(&old, &new)
        start()
    }

    /// Crucible opens with the new server from now on, and the one it opened with takes its place among the others. What the device
    /// keeps by the names of titles is renamed by the answer.
    package func open() -> SeatChange? { new.flatMap(environment.lead) }

    /// Chooses an end of the move. The server at the other end changes places with it when it is the same one.
    package func choose(old home: Home) {
        guard home != old else { return }
        if home == new { new = old }
        old = home
        start()
    }

    package func choose(new home: Home) {
        guard home != new else { return }
        if home == old { old = new }
        new = home
        start()
    }

    /// Whether both servers can be kept in step from now on; nil while one does not know everything the other does.
    package var isInStep: Bool? {
        switch stage {
        case .done: environment.inStep().isOn
        case .ready where plan?.isEmpty == true: environment.inStep().isOn
        default: nil
        }
    }

    /// Whether servers stand in Home that did not when the screen opened. The session connects anew when the viewer leaves it.
    package private(set) var isHomeNew = false

    /// What is watched on either server counts on both from now on, and both stand in Home.
    package func setInStep(_ isOn: Bool) {
        if isOn {
            let roster = ServerRoster()
            for member in roster.members where member.isGuest && [old?.id, new?.id].contains(member.id) {
                roster.keep(member.seat)
                isHomeNew = true
            }
            if isHomeNew { ServerFleet.disband() }
        }
        environment.inStep().setOn(isOn)
        onChange?()
    }

    /// Reads both servers again and goes on from where a move ended.
    package func again() {
        let hadBegun = stage != .failed(.silent)
        start()
        goesOn = hadBegun
    }

    /// Reads both servers. Nothing is written before `move`.
    package func start() {
        goesOn = false
        guard let old, let new else {
            stage = .choosing
            onChange?()
            return
        }
        plan = nil
        let move = HouseMove(old: old, new: new, api: api)
        run(.reading(0), told: Stage.reading) { [environment] told in
            let plan = try await environment.survey(move, told)
            return { $0.plan = plan; $0.stage = .ready }
        }
    }

    /// Takes what is chosen along.
    package func move() {
        guard isReady else { return }
        guard let old, let new, let chosen else { return goesOn = true }
        let move = HouseMove(old: old, new: new, api: api)
        Self.underWay = self
        onMoving?(true)
        ServerEventHub.shared.suspend()
        run(.moving(0), told: Stage.moving) { [environment] told in
            let refused = try await environment.carry(move, chosen, told)
            MidgarLog.notice("Moved \(chosen.size) things to \(move.new.kind.name), \(refused) refused", category: .networking)
            return { $0.stage = .done(refused: refused) }
        }
    }

    package func stop() {
        guard let work else { return }
        work.cancel()
        turn += 1
        let moved = isMoving
        if moved { stage = .halted }
        finish(moved: moved)
        onChange?()
    }

    /// How far the move is, from 0 to 1, while it is under way.
    package var step: Double? {
        if case .moving(let step) = stage { return step }
        return nil
    }

    private var isReading: Bool {
        if case .reading = stage { return true }
        return false
    }

    package var isMoving: Bool {
        if case .moving = stage { return true }
        return false
    }

    /// Does `work` with its progress on screen, in steps of a hundredth.
    private func run(
        _ beginning: Stage, told: @escaping @Sendable (Double) -> Stage,
        _ work: @escaping @Sendable (_ told: @escaping @Sendable (Double) -> Void) async throws -> @MainActor (MoveHouseModel) -> Void
    ) {
        self.work?.cancel()
        turn += 1
        stage = beginning
        onChange?()
        let (steps, feed) = AsyncStream.makeStream(of: Int.self, bufferingPolicy: .bufferingNewest(1))
        self.work = Task { [weak self, turn] in
            let showing = Task { [weak self] in
                var shown = 0
                for await step in steps where step > shown {
                    guard let self, self.turn == turn, !Task.isCancelled else { return }
                    shown = step
                    stage = told(Double(step) / 100)
                    onStep?()
                }
            }
            let outcome: @MainActor (MoveHouseModel) -> Void
            do {
                outcome = try await work { feed.yield(Int($0 * 100)) }
            } catch {
                let reason = error as? MoveHouseError ?? .silent
                if !Task.isCancelled { MidgarLog.error("Move failed: \(error.localizedDescription)", category: .networking) }
                outcome = { $0.stage = .failed(reason) }
            }
            showing.cancel()
            guard !Task.isCancelled, let self else { return }
            let moved = isMoving
            outcome(self)
            finish(moved: moved)
            onChange?()
            guard goesOn else { return }
            goesOn = false
            move()
        }
    }

    /// What the screens show was read before the move.
    private func finish(moved: Bool) {
        work = nil
        guard moved else { return }
        Self.underWay = nil
        ServerEventHub.shared.resume()
        ServerStateSync.shared.post(.everything)
        onMoving?(false)
    }
}
