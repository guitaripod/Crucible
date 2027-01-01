import Foundation
#if canImport(os)
import os
#endif

/// One of the viewer's servers as an end of a move.
package struct Home: Sendable, Hashable, Identifiable {
    package let seat: ServerSeat
    package let kind: ServerKind
    /// What the server calls itself among all servers.
    package let id: String
    package let name: String

    init(_ member: ServerMember) {
        seat = member.seat
        kind = member.kind
        id = member.id
        name = member.name
    }

    /// Every server of the viewer's, the one the app opens with first.
    static var all: [Home] {
        [ServerBootstrap.connection()?.asMember].compactMap(\.self).map(Home.init) + ServerRoster().members.map(Home.init)
    }
}

/// A move from one server to another: first everything is read and compared, then what is missing is written. Only the new server is
/// ever written to.
struct HouseMove: Sendable {
    let old: Home
    let new: Home
    let api: APIClient

    /// Reads both servers at the same time. `told` hears how far it is, from 0 to 1, once that is known.
    func survey(told: @escaping @Sendable (Double) -> Void) async throws -> MovePlan {
        let withCollections = await ServerOwnership.learn(new.id, api: api)
        let counts = OSAllocatedUnfairLock(initialState: [ServerSeat: (read: Int, all: Int)]())
        @Sendable func read(_ home: Home) async throws -> Household {
            try await HouseReader(api: api, seat: home.seat).household(withCollections: withCollections) { read, all in
                let known = counts.withLock { counts in
                    counts[home.seat] = (read, all)
                    return counts.count == 2 ? counts.values.reduce((0, 0)) { ($0.0 + $1.read, $0.1 + $1.all) } : (0, 0)
                }
                if known.1 > 0 { told(Double(known.0) / Double(known.1)) }
            }
        }
        async let there = read(old)
        async let here = read(new)
        var plan = MovePlan(from: try await there, to: try await here, isPlex: new.kind == .plex)
        plan.leavesCollections = !withCollections
        return plan
    }

    /// Writes what `plan` says. `told` hears how far it is, from 0 to 1. Returns how many steps the new server refused.
    func carry(out plan: MovePlan, told: @escaping @Sendable (Double) -> Void) async throws -> Int {
        let refused = try await HouseMover(api: api, kind: new.kind).carry(out: plan) { told(Double($0) / Double(max(1, plan.size))) }
        if new.kind == .plex { await tidyContinueWatching(after: plan) }
        return refused
    }

    /// A Plex server, to which everything it was just told happened today, would go on with every show anyone ever began. The ones the
    /// old server did not go on with either leave Continue Watching again.
    private func tidyContinueWatching(after plan: MovePlan) async {
        guard !plan.shows.isEmpty, let before = try? await goingOn(old), let now = try? await goingOn(new) else { return }
        let shows = Set(before.compactMap(\.grandparentRatingKey))
        for episode in now where (episode.viewOffset ?? 0) == 0 {
            guard let id = episode.ratingKey, let show = episode.grandparentRatingKey.flatMap({ plan.shows[$0] }), !shows.contains(show) else { continue }
            try? await api.requestOnce(.removeFromContinueWatching(ratingKey: id))
        }
    }

    private func goingOn(_ home: Home) async throws -> [PlexMetadata] { try await api.requestContainer(.onDeck, of: home.seat).Metadata ?? [] }
}
