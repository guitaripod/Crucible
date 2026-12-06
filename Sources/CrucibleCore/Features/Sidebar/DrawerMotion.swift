import Foundation

/// How the phone's sidebar follows a finger and where it goes when the finger lets go. Its place is one number, 0 shut
/// and 1 open; a pull past open follows with growing resistance, so the place can pass 1 but never by much.
package struct DrawerMotion: Equatable, Sendable {
    /// How far the panel travels between shut and open, in points.
    package var travel: Double

    /// A release faster than this, in points a second, goes the way it was moving however far it had come.
    package static let flick = 420.0
    /// How much further a slower release is taken to have meant to go: the distance it would cover in this many seconds.
    package static let carry = 0.16
    /// How much of a pull past open the panel gives way to at first.
    package static let give = 0.55
    /// The most the spring may start with, as a multiple of the distance left per second, so a hard flick near the end
    /// lands firmly instead of flying past.
    package static let fastestStart = 28.0

    package init(travel: Double) {
        self.travel = max(travel, 1)
    }

    /// Where the panel stands for a finger that took it at `start` and has moved `translation` points toward open since.
    package func place(from start: Double, translation: Double) -> Double {
        let free = Self.unbanded(start, travel: travel) + translation / travel
        guard free > 1 else { return max(free, 0) }
        return 1 + Self.rubberBand((free - 1) * travel, room: travel) / travel
    }

    /// Whether a finger that lets go at `place`, moving `velocity` points a second toward open, leaves the panel open.
    package func opens(place: Double, velocity: Double) -> Bool {
        if velocity >= Self.flick { return true }
        if velocity <= -Self.flick { return false }
        return place + velocity * Self.carry / travel >= 0.5
    }

    /// The velocity the spring from `place` to `target` starts with, as a multiple of the distance left per second, so the
    /// panel leaves the finger at the speed the finger had.
    package func springStart(from place: Double, to target: Double, velocity: Double) -> Double {
        let left = (target - place) * travel
        guard abs(left) >= 0.5 else { return 0 }
        return min(max(velocity / left, -Self.fastestStart), Self.fastestStart)
    }

    /// How long until a panel released at `place` first reaches `target`, which is when its arrival is felt.
    package func arrival(from place: Double, to target: Double, velocity: Double) -> Double {
        let left = abs(target - place) * travel
        let toward = (target - place) * velocity > 0 ? abs(velocity) : 0
        return min(max(left / max(toward, 1), 0.02), 0.2)
    }

    /// The panel's shift from where it rests open: none when open, its whole travel to the left when shut.
    package func offset(place: Double) -> Double {
        (place - 1) * travel
    }

    /// The place that puts the panel at `offset`, for taking it back from a spring in flight.
    package func place(offset: Double) -> Double {
        max(1 + offset / travel, 0)
    }

    /// How far something pulled `distance` points past its end moves: nearly all of it at first, less and less after,
    /// and never more than `room`.
    package static func rubberBand(_ distance: Double, room: Double) -> Double {
        guard distance > 0, room > 0 else { return 0 }
        return (1 - 1 / (distance * give / room + 1)) * room
    }

    /// The pull that `rubberBand` turns into `moved`, so a panel taken while past open carries on from where it is.
    package static func pull(for moved: Double, room: Double) -> Double {
        guard moved > 0, room > 0 else { return 0 }
        let share = min(moved / room, 0.999)
        return share / (1 - share) * room / give
    }

    private static func unbanded(_ place: Double, travel: Double) -> Double {
        guard place > 1 else { return place }
        return 1 + pull(for: (place - 1) * travel, room: travel) / travel
    }
}
