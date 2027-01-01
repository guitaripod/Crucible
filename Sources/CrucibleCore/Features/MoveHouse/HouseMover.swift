import Foundation
import MidgarCore

/// Carries a plan out on the new server. Everything it does can be done again without harm, so a move that was cut short goes on with a
/// fresh plan.
struct HouseMover: Sendable {
    private static let atOnce = 4
    /// The server is gone when it refuses this many steps in a row.
    private static let enough = 12
    /// How many places are told far enough apart for a Plex server to know their order, which is as many as anyone looks through.
    private static let mostApart = 30
    /// The most titles named in one question.
    private static let titlesAtOnce = 100
    /// A Plex server takes each play by itself; more of one title than this are not worth the time.
    private static let mostPlays = 10

    let api: APIClient
    let kind: ServerKind
    /// How long after each refusal a step is tried again; after the last it counts as refused.
    var patience: [Duration] = [.milliseconds(500), .seconds(2)]
    /// How far apart the last things are told whose order a Plex server is to know: it counts in seconds.
    var apart: Duration = .seconds(1)

    /// Takes the steps of `plan`. `told` hears after each how many are done. Returns how many the server refused.
    func carry(out plan: MovePlan, told: @escaping @Sendable (Int) -> Void) async throws -> Int {
        var done = 0, refused = 0, inARow = 0
        func note(_ isTaken: Bool) throws {
            done += 1
            inARow = isTaken ? 0 : inARow + 1
            if !isTaken { refused += 1 }
            told(done)
            if inARow >= Self.enough { throw MoveHouseError.stopped }
        }
        let (rest, inOrder) = sorted(plan.changes)
        _ = try await HouseReader.each(rest, atOnce: Self.atOnce, { try await isMade($0) }, took: note)
        for (place, change) in inOrder.enumerated() {
            if place > max(0, inOrder.count - Self.mostApart) { try await Task.sleep(for: apart) }
            try note(try await isMade(change))
        }
        for list in plan.lists { try note(try await isMade(list)) }
        return refused
    }

    /// A Plex server takes the second it hears of something for the time it happened. So what Continue Watching is made of, every place
    /// and the last episode of every show, is told at the end, one after another and the last ones a second apart: it then has the order
    /// it had.
    private func sorted(_ changes: [HouseChange]) -> (rest: [HouseChange], inOrder: [HouseChange]) {
        guard kind == .plex else { return (changes, []) }
        let last = Dictionary(changes.compactMap { change in change.show.map { ($0, change.id) } }) { $1 }
        func isInOrder(_ change: HouseChange) -> Bool { (change.place ?? 0) > 0 || change.show.map { last[$0] == change.id } == true }
        return (changes.filter { !isInOrder($0) }, changes.filter(isInOrder))
    }

    private func isMade(_ change: HouseChange) async throws -> Bool {
        for endpoint in steps(of: change) {
            guard try await insist({ try await api.requestOnce(endpoint) }) != nil else { return false }
        }
        return true
    }

    /// A Plex server forgets a place only when the title is watched to its end, which is what happened to one that is at no place any more.
    private func steps(of change: HouseChange) -> [PlexEndpoint] {
        let stars = change.stars.map { Int($0.rounded()) }
        guard kind == .plex else { return [.settle(ratingKey: change.id, views: change.views?.all, viewedAt: change.at, place: change.place, rating: stars)] }
        let plays = min(max(change.views?.more ?? 0, change.place == 0 ? 1 : 0), Self.mostPlays)
        return Array(repeating: .scrobble(ratingKey: change.id), count: plays)
            + (change.place.flatMap { $0 > 0 ? [.progress(ratingKey: change.id, timeMs: $0)] : nil } ?? [])
            + (stars.map { [.rate(ratingKey: change.id, rating: $0)] } ?? [])
    }

    /// A list is filled in its order, as many titles at a time as a question can name.
    private func isMade(_ list: HouseListChange) async throws -> Bool {
        var parts = stride(from: 0, to: list.titles.count, by: Self.titlesAtOnce).map { Array(list.titles[$0..<min($0 + Self.titlesAtOnce, list.titles.count)]) }[...]
        var target = list.into
        if target == nil, let first = parts.popFirst() { target = try await insist { try await make(list, of: first) } ?? nil }
        guard let target else { return false }
        for part in parts {
            guard try await insist({ try await add(part, to: target, kind: list.kind) }) != nil else { return false }
        }
        return true
    }

    private func make(_ list: HouseListChange, of titles: [String]) async throws -> String? {
        switch list.kind {
        case .playlist: try await PlaylistService.create(title: list.name, adding: titles, api: api)?.ratingKey
        case .collection: try await CollectionService.create(title: list.name, adding: titles, sectionId: list.home?.section ?? "", type: list.home?.kind.plexType ?? 1, api: api)
        }
    }

    private func add(_ titles: [String], to list: String, kind: HouseList.Kind) async throws {
        switch kind {
        case .playlist: try await PlaylistService.add(titles, toPlaylist: list, api: api)
        case .collection: try await CollectionService.add(titles, to: list, api: api)
        }
    }

    /// What `step` brings, tried again after a while when the server refuses; nil when it refuses for good.
    private func insist<Outcome>(_ step: () async throws -> Outcome) async throws -> Outcome? {
        for wait in patience + [nil] {
            do {
                return try await step()
            } catch {
                try Task.checkCancellation()
                guard let wait else {
                    MidgarLog.error("The new server refused a step: \(error.localizedDescription)", category: .networking)
                    return nil
                }
                try await Task.sleep(for: wait)
            }
        }
        return nil
    }
}

private extension HouseTitle.Kind {
    var plexType: Int {
        switch self {
        case .film: 1
        case .show: 2
        case .episode: 4
        }
    }
}
