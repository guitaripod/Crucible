import Foundation

/// The timetable of a channel made from the library, worked out from the channel, its titles and the clock alone: any device
/// with the same library gets the same airings to the second, for any moment, without asking anybody.
///
/// A week is laid out at once, from Monday 09:00 UTC, when most of the world is not watching. Titles follow one another until
/// the week is full, and what is over or missing at its end is spread over all of them, a few seconds each, so a week always
/// closes exactly where the next begins and no title is ever cut. Each choice hangs on a title's own number for that week and
/// not on its place in a list, so a title added to the library moves little else.
package enum LibraryChannelSchedule {
    package struct Reel: Hashable, Sendable {
        package let id: String
        package let length: Double
        /// The show an episode belongs to.
        package let show: String?

        package init(id: String, length: Double, show: String? = nil) {
            self.id = id
            self.length = length
            self.show = show
        }
    }

    package enum Order: Sendable {
        /// Every title once in no order, then again in another.
        case shuffled
        /// In the order given, from somewhere in the middle.
        case inOrder
        /// Two episodes of a show, then two of another, each show in its own order.
        case pairs
    }

    package struct Airing: Hashable, Sendable {
        package let reel: Reel
        package let start: Double
        package let end: Double
    }

    /// Titles shorter or longer than these are left off: trailers and whole seasons in one file.
    package static let shortest: Double = 180
    package static let longest: Double = 6 * 3600

    static let week: Double = 7 * 86_400
    /// Monday 5 January 1970, 09:00 UTC.
    private static let origin: Double = 4 * 86_400 + 9 * 3600

    static func week(of moment: Double) -> Int { Int(((moment - origin) / week).rounded(.down)) }

    /// What `channel` shows in `window`, in order, the airings that only overlap it included.
    package static func airings(channel: String, reels: [Reel], order: Order, in window: DateInterval) -> [Airing] {
        let usable = reels.filter { $0.length >= shortest && $0.length <= longest }
        guard !usable.isEmpty else { return [] }
        let from = window.start.timeIntervalSince1970, to = window.end.timeIntervalSince1970
        return (week(of: from)...max(week(of: from), week(of: to))).flatMap { number in
            layout(seed: "\(channel)|\(number)", reels: usable, order: order, start: origin + Double(number) * week)
        }
        .filter { $0.end > from && $0.start < to }
    }

    private static func layout(seed: String, reels: [Reel], order: Order, start: Double) -> [Airing] {
        var programme = Programme(seed: seed, reels: reels, order: order)
        var shown: [Reel] = []
        var total = 0.0
        while true {
            let next = programme.next()
            guard total + next.length <= week else {
                if let last = closing(week - total, next: next, recent: Set(shown.suffix(reels.count / 3 + 1).map(\.id)), reels: reels, order: order) {
                    shown.append(last)
                    total += last.length
                }
                break
            }
            shown.append(next)
            total += next.length
        }
        let share = (week - total) / Double(shown.count)
        var clock = start
        return shown.map { reel in
            let airing = Airing(reel: reel, start: clock, end: clock + reel.length + share)
            clock = airing.end
            return airing
        }
    }

    /// The title that fills the last `gap` seconds of the week best, or none when leaving them open comes closer.
    private static func closing(_ gap: Double, next: Reel, recent: Set<String>, reels: [Reel], order: Order) -> Reel? {
        let candidates = order == .shuffled ? reels.filter { !recent.contains($0.id) } : [next]
        let best = candidates.min { (abs($0.length - gap), $0.id) < (abs($1.length - gap), $1.id) }
        guard let best, recent.isEmpty || abs(best.length - gap) < gap else { return nil }
        return best
    }

    /// A title's number for one draw, the same on every device and every version of the app.
    private static func draw(_ salt: String, _ id: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in salt.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        hash = (hash ^ 0x7c) &* 0x0000_0100_0000_01b3
        for byte in id.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        hash = (hash ^ (hash >> 30)) &* 0xbf58_476d_1ce4_e5b9
        hash = (hash ^ (hash >> 27)) &* 0x94d0_49bb_1331_11eb
        return hash ^ (hash >> 31)
    }

    /// `count` of `ids`, chosen by the draw of `seed`: one more in the library changes at most one of them.
    static func pick(_ ids: [String], count: Int, seed: String) -> [String] {
        Array(ids.sorted { (draw(seed, $0), $0) < (draw(seed, $1), $1) }.prefix(count))
    }

    /// Hands out a channel's titles one after another.
    private struct Programme {
        private let seed: String
        private let order: Order
        private let shows: [[Reel]]
        private var places: [Int]
        private var round = 0
        private var waiting: [Reel] = []
        private var last: Reel?
        /// The order the round before had.
        private var before: [String] = []

        init(seed: String, reels: [Reel], order: Order) {
            self.seed = seed
            self.order = order
            switch order {
            case .shuffled: shows = [reels]
            case .inOrder: shows = [reels]
            case .pairs:
                var byShow: [String: [Reel]] = [:]
                for reel in reels { byShow[reel.show ?? reel.id, default: []].append(reel) }
                shows = byShow.sorted { $0.key < $1.key }.map(\.value)
            }
            places = shows.map { show in show.indices.min { LibraryChannelSchedule.draw(seed, show[$0].id) < LibraryChannelSchedule.draw(seed, show[$1].id) } ?? 0 }
        }

        mutating func next() -> Reel {
            while waiting.isEmpty {
                waiting = round(number: round)
                round += 1
            }
            let reel = waiting.removeFirst()
            last = reel
            return reel
        }

        private mutating func round(number: Int) -> [Reel] {
            let salt = "\(seed)|\(number)"
            switch order {
            case .inOrder:
                let show = shows[0], from = number == 0 ? places[0] : 0
                return Array(show[from...])
            case .shuffled:
                let drawn = spaced(shows[0].map { ($0, LibraryChannelSchedule.draw(salt, $0.id)) }.sorted { ($0.1, $0.0.id) < ($1.1, $1.0.id) }.map(\.0))
                before = drawn.map(\.id)
                return drawn
            case .pairs:
                let turns = separated(shows.indices.sorted { LibraryChannelSchedule.draw(salt, shows[$0][0].show ?? "") < LibraryChannelSchedule.draw(salt, shows[$1][0].show ?? "") }) { shows[$0][0].show }
                return turns.flatMap { index in
                    (0..<min(2, shows[index].count)).map { _ in
                        defer { places[index] = (places[index] + 1) % shows[index].count }
                        return shows[index][places[index]]
                    }
                }
            }
        }

        /// The round with what closed the round before kept out of its first third, so no film comes back within a day of itself.
        private func spaced(_ round: [Reel]) -> [Reel] {
            let reach = round.count / 3
            let recent = Set(before.suffix(reach))
            let opening = round.filter { !recent.contains($0.id) }.prefix(reach)
            let opens = Set(opening.map(\.id))
            return opening + round.filter { !opens.contains($0.id) }
        }

        /// The round with its first entry moved back when it is what the round before ended on.
        private func separated<Entry>(_ round: [Entry], by name: (Entry) -> String?) -> [Entry] {
            guard round.count > 1, let last, let first = name(round[0]), first == (order == .pairs ? last.show : last.id) else { return round }
            var round = round
            round.swapAt(0, 1)
            return round
        }
    }
}
