import Foundation
import MidgarCore

/// The group this device watches with, if any, and what keeps its player in step with the others.
///
/// A screen starts a group or joins one, and every player says when it begins and ends (`began`, `ended`). From then on the group follows what
/// the viewer does to the player, and the player follows the group. A group lives on a server that keeps them (`SyncPlayLine`) or in a call
/// between Apple devices (`CallLine`).
@MainActor
package final class Together {
    package enum Change: Sendable, Equatable {
        /// This device came into a group, left it, or learned who is in it.
        case group
        case person(String, isHere: Bool)
        /// The others have to be waited for, or no longer.
        case waiting
        /// This device started the group with what it is playing.
        case started
        case over(TogetherEnd)
    }

    package enum Trouble: Error, Equatable {
        case unanswered, over(TogetherEnd)
        /// There is no call whose people a group could be for, and no way to start one from here.
        case needsCall
    }

    /// What keeps a group: the title's own server, or the call the viewer is in.
    private enum Keeper { case server, call }

    package static let shared = Together()

    private static let rhythm = 0.25
    /// How long the server may take to let this device into a group.
    private static let doorPatience: Duration = .seconds(4)
    /// How soon after its player has closed a viewer counts as gone, unless another title began by then.
    private static let parting: Duration = .seconds(1)
    /// How long the title the group turned to may take to open here.
    private static let opening: Duration = .seconds(60)
    /// Nobody tells of a group but the server when asked, and someone who was called to one looks at Home for it.
    private static let betweenOffers: Duration = .seconds(8)
    /// How many looks later a Home nobody touches is asked for less often, and how often then.
    private static let eagerLooks = 40
    private static let betweenLazyOffers: Duration = .seconds(30)
    private static let betweenNotes = 10.0
    /// How long a title that ended here may take to be followed by the one the group turned to, before that is opened anew.
    private static let ownTurn: Duration = .seconds(2)
    /// How long the others may take before the viewer is told of it. Players are never ready at the very same moment.
    private static let unnoticed: Duration = .milliseconds(800)

    package private(set) var group: TogetherGroup?
    /// What the group calls the viewer of this device.
    private var own: String?
    /// Whether this device is ready and others are not, for longer than goes unnoticed.
    package private(set) var isWaiting = false
    private var noticing: Task<Void, Never>?
    private var distanceNotedAt = 0.0

    private var line: (any TogetherLine)?
    private var title: (ratingKey: String, place: Double)?
    private var order: TogetherOrder?
    private var follower: TogetherFollower?
    /// The player on screen, in a group or not, and what it has open.
    private weak var player: (any TogetherPlayer)?
    private(set) var playing: String?
    /// The title chosen here that is still on its way to the player.
    private var coming: String?
    private var habits = TogetherFollower.Habits()
    private var beat: Task<Void, Never>?
    private var pending: Task<Void, Never>?
    private var ending: TogetherEnd?
    private var observers: [UUID: @MainActor (Change) -> Void] = [:]
    private let openTitle: @MainActor (String) -> Void
    private let lineTo: @MainActor (ServerSeat) -> SyncPlayLine
    private let titles: @MainActor (APIClient) -> CalledTitles
    /// The system's own way to a group in a call, where this device has one.
    package var door: (any CallDoor)?
    /// What this device offered to a call whose group is still to come.
    private var offered: (identifier: String, ratingKey: String, place: Double)?

    init(
        openTitle: @escaping @MainActor (String) -> Void = { PlayerOrders.shared.give(.start(ratingKey: $0)) },
        lineTo: @escaping @MainActor (ServerSeat) -> SyncPlayLine = { SyncPlayLine(seat: $0) },
        titles: @escaping @MainActor (APIClient) -> CalledTitles = { CalledTitles(api: $0) }
    ) {
        self.openTitle = openTitle
        self.lineTo = lineTo
        self.titles = titles
    }

    package func observe(_ change: @escaping @MainActor (Change) -> Void) -> UUID {
        let id = UUID()
        observers[id] = change
        return id
    }

    package func stopObserving(_ id: UUID) { observers[id] = nil }

    private func tell(_ change: Change) {
        observers.values.forEach { $0(change) }
        if change == .group { player?.groupChanged() }
    }

    /// How a stretch is skipped now. In a group nothing skips by itself: a skip moves everyone, so a viewer has to want it.
    package static func skipping(_ mode: SkipMode) -> SkipMode { shared.group == nil || mode == .off ? mode : .button }

    /// Everyone in the group but the viewer of this device.
    package var others: [String] {
        guard var people = group?.people else { return [] }
        if let own, let place = people.firstIndex(of: own) { people.remove(at: place) }
        return people
    }

    /// How the group is, in a few words for the player; nil without one.
    package var status: String? {
        guard let group else { return nil }
        if others.isEmpty, group.unnamed == 0 { return TogetherCopy.alone }
        if isWaiting { return TogetherCopy.waiting }
        return group.unnamed > 0 ? TogetherCopy.with(group.unnamed) : TogetherCopy.with(others)
    }

    // MARK: Who keeps a group

    /// What a group for `ratingKey` would live in. Whoever is in a call watches with the people in it; everyone else with those of the server,
    /// if it keeps groups, or with whomever they call.
    private func keeper(of ratingKey: String) -> Keeper? {
        if door?.isInCall == true { return .call }
        if Self.isKept(byTheServerOf: ratingKey) { return .server }
        return door == nil ? nil : .call
    }

    /// Whether a group could watch `ratingKey`.
    func canGather(for ratingKey: String) -> Bool { keeper(of: ratingKey) != nil }

    /// Whether the server that has the title keeps groups. Plex took its own away, and Emby never told others how to speak to its.
    private nonisolated static func isKept(byTheServerOf ratingKey: String) -> Bool { ServerFleet.kind(of: ratingKey) == .jellyfin }

    /// Whether a group could watch anything here: in a call, or on one of the viewer's servers.
    package nonisolated static var isOffered: Bool { AppPlatform.hasCalls || !keepers.isEmpty }

    // MARK: Groups on a server

    private nonisolated static var keepers: [ServerSeat] {
        (ServerKind.ofFirst == .jellyfin ? [.first] : []) + (ServerFleet.current?.members ?? []).filter { $0.kind == .jellyfin }.map(\.seat)
    }

    /// The groups on the viewer's servers that they could join now.
    package func offers() async -> [TogetherGroup] {
        await Self.kept().filter { $0.id != group?.id && !$0.people.isEmpty }.sorted { $0.name < $1.name }
    }

    private nonisolated static func kept() async -> [TogetherGroup] {
        await withTaskGroup(of: [TogetherGroup].self) { tasks in
            for seat in keepers { tasks.addTask { await SyncPlayLine.groups(at: seat) } }
            return await tasks.reduce(into: []) { $0 += $1 }
        }
    }

    /// Tells `found` of the groups the viewer could join, at first and whenever they change, for as long as the calling task runs and no title plays.
    package func watchOffers(_ found: ([TogetherGroup]) -> Void) async {
        var known: [TogetherGroup]?
        var looks = 0
        while !Task.isCancelled, !Self.keepers.isEmpty {
            if player == nil {
                let offers = group == nil ? await offers() : []
                guard !Task.isCancelled else { return }
                if offers != known { found(offers) }
                known = offers
                looks += 1
            }
            try? await Task.sleep(for: looks < Self.eagerLooks ? Self.betweenOffers : Self.betweenLazyOffers)
        }
    }

    /// Starts a group that watches `ratingKey` from `place`.
    package func start(_ ratingKey: String, at place: Double, named name: String, api: APIClient) async throws {
        if keeper(of: ratingKey) == .call { return try await offer(ratingKey, at: place, api: api) }
        let line = lineTo(ServerSeat.of(ratingKey))
        await line.open(api: api)
        try await enter(line) { try await line.make(named: name) }
        own = group?.people.first
        title = (ratingKey, place)
        line.show(ratingKey, at: place)
    }

    package func join(_ group: TogetherGroup, api: APIClient) async throws {
        let line = lineTo(ServerSeat.of(group.id))
        await line.open(api: api)
        try await enter(line) { try await line.join(group.id) }
        own = self.group?.people.first { !group.people.contains($0) }
        tell(.group)
    }

    /// Starts a group with the title on the player, from where it is.
    package func startHere(named name: String, api: APIClient) async throws {
        guard let playing, let player else { throw Trouble.unanswered }
        let isForTheServer = keeper(of: playing) == .server
        try await start(playing, at: player.togetherReading?.place ?? 0, named: name, api: api)
        if isForTheServer { tell(.started) }
    }

    /// Knocks until the server says this device is in. It answers on its other line, which may only just be opening.
    private func enter(_ line: any TogetherLine, _ knock: () async throws -> Void) async throws {
        adopt(line)
        do {
            for _ in 0..<2 {
                try await knock()
                let deadline = ContinuousClock.now.advanced(by: Self.doorPatience)
                while group == nil, ending == nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
                if let ending { throw Trouble.over(ending) }
                if group != nil { return }
            }
            throw Trouble.unanswered
        } catch {
            MidgarLog.error("No way into the group: \(error)", category: .playback)
            leave()
            throw error
        }
    }

    // MARK: Groups in a call

    /// Offers `ratingKey` to the people in a call. The group comes by itself once one of them, or this viewer, has agreed to it.
    private func offer(_ ratingKey: String, at place: Double, api: APIClient) async throws {
        guard let door else { throw Trouble.unanswered }
        let title = try await titles(api).title(ratingKey, at: place)
        offered = (title.identifier, ratingKey, place)
        do {
            switch try await door.offer(title) {
            case .shared: break
            case .alone:
                offered = nil
                if playing != ratingKey { openTitle(ratingKey) }
            case .declined: offered = nil
            }
        } catch {
            offered = nil
            throw error
        }
    }

    /// Comes into a group in a call: the one this device offered a title to, or one that somebody else's title made.
    package func receive(_ call: any SharedCall, api: APIClient) async throws {
        let line = CallLine(call: call, titles: titles(api))
        let own = offered.flatMap { $0.identifier == call.title.identifier ? (ratingKey: $0.ratingKey, place: $0.place) : nil }
        offered = nil
        adopt(line)
        do {
            try await line.open(with: own.map { ($0.ratingKey, playing == $0.ratingKey ? player?.togetherReading?.place ?? $0.place : $0.place) })
        } catch {
            MidgarLog.error("No way into the call's group: \(error)", category: .playback)
            if self.line === line { leave() }
            throw error
        }
    }

    // MARK: The line

    /// Hears of the group through `line` from now on.
    package func adopt(_ line: any TogetherLine) {
        leave()
        ending = nil
        self.line = line
        line.onNews = { [weak self, weak line] news in
            guard let self, let line, self.line === line else { return }
            hear(news)
        }
    }

    package func leave() {
        guard let line else { return }
        self.line = nil
        line.leave()
        clear()
    }

    private func clear() {
        stopFollowing()
        pending?.cancel()
        let wasThere = group != nil
        (title, order, group, own, pending, coming) = (nil, nil, nil, nil, nil, nil)
        if wasThere { tell(.group) }
    }

    // MARK: The player

    /// Where the group is in `ratingKey`, if that is what it watches.
    package func place(toBegin ratingKey: String) -> Double? {
        guard let title, title.ratingKey == ratingKey else { return nil }
        guard case .run(let from, let at) = order else { return title.place }
        return from + max(0, TogetherClock.now - at)
    }

    /// `player` has `ratingKey` open from `place`. Another title than the group's turns the group to it.
    package func began(_ player: any TogetherPlayer, of ratingKey: String, at place: Double) {
        self.player = player
        (playing, coming) = (ratingKey, nil)
        guard let line else { return }
        guard line.canShow(ratingKey) else { return leave() }
        pending?.cancel()
        if title?.ratingKey == ratingKey {
            follow(order ?? .gather(place: title?.place ?? place))
        } else {
            title = (ratingKey, place)
            order = nil
            follow(.hold(place: place))
            line.show(ratingKey, at: place)
        }
    }

    /// This device goes on to `ratingKey`. The group hears of it before the title is open here, so that everyone loads it at the same time.
    package func turns(to ratingKey: String, at place: Double) {
        guard let line, line.canShow(ratingKey) else { return }
        stopFollowing()
        coming = ratingKey
        leaveUnlessOpened()
        guard title?.ratingKey != ratingKey else { return }
        (title, order) = ((ratingKey, place), nil)
        line.show(ratingKey, at: place)
    }

    private func leaveUnlessOpened() {
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: Self.opening)
            guard !Task.isCancelled else { return }
            self?.leave()
        }
    }

    /// The player closed or its title is over. A viewer who opens no other soon has left the group.
    package func ended(_ player: any TogetherPlayer) {
        guard self.player === player else { return }
        stopFollowing()
        let isOpeningNext = title.map { $0.ratingKey != playing } ?? false
        (self.player, playing) = (nil, nil)
        guard line != nil, !isOpeningNext else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(for: Self.parting)
            guard !Task.isCancelled else { return }
            self?.leave()
        }
    }

    private func stopFollowing() {
        beat?.cancel()
        beat = nil
        if let follower {
            habits = follower.habits
            player?.take(.pace(1))
        }
        follower = nil
        setWaiting(false)
    }

    private func follow(_ order: TogetherOrder) {
        follower = TogetherFollower(order, habits: follower?.habits ?? habits)
        beat?.cancel()
        beat = Task { [weak self] in
            while !Task.isCancelled, let wait = self?.nextWait() {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                self?.look()
            }
        }
        look()
    }

    private func nextWait() -> Double? {
        let now = TogetherClock.now
        return follower.map { max(0.005, $0.nextLook(after: now, rhythm: Self.rhythm) - now) }
    }

    /// The player did something. It is looked at now and then anyway, and a player that says so is understood sooner.
    package func look() {
        guard let player, let reading = player.togetherReading, let steps = follower?.look(reading, at: TogetherClock.now) else { return }
        for step in steps {
            switch step {
            case .ask(let wish): line?.ask(wish)
            case .ready(let place): line?.ready(at: place)
            case .waiting(let place): line?.waiting(at: place)
            case .play, .pause, .move, .pace: player.take(step)
            }
        }
        noteDistance(at: reading.place)
        if !steps.isEmpty { MidgarLog.info("Together: \(steps) at \(String(format: "%.2f", reading.place))", category: .playback) }
        setWaiting(follower?.waitsForOthers == true)
    }

    /// Writes down now and then how far this player is from where the group is, which a report of players apart starts with.
    private func noteDistance(at place: Double) {
        let now = TogetherClock.now
        guard let distance = follower?.distance, now - distanceNotedAt >= Self.betweenNotes else { return }
        distanceNotedAt = now
        MidgarLog.info("Together: \(String(format: "%+.3f", distance)) s from the group at \(String(format: "%.2f", place))", category: .playback)
    }

    private func setWaiting(_ waits: Bool) {
        guard waits else {
            noticing?.cancel()
            noticing = nil
            guard isWaiting else { return }
            isWaiting = false
            return tell(.waiting)
        }
        guard noticing == nil else { return }
        noticing = Task { [weak self] in
            try? await Task.sleep(for: Self.unnoticed)
            guard !Task.isCancelled, let self else { return }
            isWaiting = true
            tell(.waiting)
        }
    }

    // MARK: News

    private func hear(_ news: TogetherNews) {
        switch news {
        case .joined(let group):
            self.group = group
            tell(.group)
        case .person(let name, let isHere):
            if isHere { group?.people.append(name) } else if let place = group?.people.firstIndex(of: name) { group?.people.remove(at: place) }
            tell(.person(name, isHere: isHere))
            tell(.group)
        case .others(let count):
            group?.unnamed = count
            tell(.group)
        case .title(let ratingKey, let place): turn(to: ratingKey, at: place)
        case .order(let order):
            self.order = order
            follower?.take(order)
            look()
        case .stopped: break
        case .over(let end):
            ending = end
            guard line != nil else { return }
            if group == nil { return }
            line?.leave()
            line = nil
            clear()
            tell(.over(end))
        }
    }

    private func turn(to ratingKey: String, at place: Double) {
        title = (ratingKey, place)
        order = .gather(place: place)
        if coming == ratingKey { return }
        pending?.cancel()
        if playing == ratingKey, player != nil { return follow(.gather(place: place)) }
        let isOver = player != nil && player?.togetherReading == nil
        pending = Task { [weak self] in
            if isOver { try? await Task.sleep(for: Self.ownTurn) }
            guard !Task.isCancelled, let self, playing != ratingKey else { return }
            leaveUnlessOpened()
            openTitle(ratingKey)
        }
    }
}
