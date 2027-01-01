import Foundation

/// What everyone in a group does. Places are seconds into the title, times are seconds on this device's own steady clock.
package enum TogetherOrder: Sendable, Equatable {
    /// The picture runs, and is at `from` when the clock says `at`.
    case run(from: Double, at: Double)
    case hold(place: Double)
    /// Everyone goes to `place`, waits there and tells the group once their picture could run.
    case gather(place: Double)
}

/// What a viewer wants of the group, as told by what they did to their own player.
package enum TogetherWish: Sendable, Equatable {
    case run, hold
    case move(to: Double)
}

/// What a player is doing now.
package struct TogetherReading: Sendable, Equatable {
    package enum Motion: Sendable, Equatable {
        /// Opening, or on its way to another place.
        case busy
        /// Paused, with enough loaded to run at once.
        case still
        case running
        /// Told to run, and waiting for more of the title.
        case starved
    }

    package let place: Double
    package let motion: Motion

    package init(place: Double, motion: Motion) {
        self.place = place
        self.motion = motion
    }
}

package enum TogetherStep: Sendable, Equatable {
    /// For the player.
    case play, pause
    case move(to: Double)
    case pace(Double)
    /// For the group.
    case ask(TogetherWish)
    case ready(at: Double)
    case waiting(at: Double)
}

/// Keeps one player in step with its group, whoever keeps the group and whatever plays.
///
/// It is shown what the player does (`look`) and told what the group does (`take`), and answers with what is to happen next. A player that
/// does what nobody told it to was told by its viewer, so a wish is read off the player, and no button has to know of the group: a pause is a
/// pause for everyone, and so is a jump. A small distance from the group is made up by running a little faster or slower, a larger one by a
/// jump, and one that will not close by asking the others to wait.
package struct TogetherFollower: Sendable {
    /// Closer than this to the place to wait at is there: a jump may take a player seconds, and the rest is made up by starting that much
    /// sooner or later.
    static let closeness = 0.4
    /// Farther than this from the group is made up by a jump.
    static let reach = 1.2
    /// A playhead that is this far from where it could have run to was moved.
    static let jump = 2.5
    /// How much faster or slower than usual a player runs at most, which nobody hears.
    static let mostHaste = 0.06
    /// How long a player may wait for more of the title before everyone waits for it.
    static let starvation = 1.0
    /// How long a wish may take to become an order.
    static let patience = 6.0
    private static let noticeable = 0.05
    private static let even = 0.015
    /// A change of pace smaller than this is not worth one: a player may stumble over each.
    private static let worthwhile = 0.015
    /// The distance is taken this often at most. A player that says much is looked at more often than it moves.
    private static let betweenDistances = 0.2
    /// How far a playhead has to come to be running. A player says that it runs before its picture does.
    private static let underway = 0.05
    private static let haste = 5.0
    private static let rest = 2.5
    private static let mostChases = 3
    private static let longestLag = 8.0

    /// What this device's player is like, which is learned once and holds for the next title too.
    package struct Habits: Sendable, Equatable {
        /// How long it takes from being told to run until it does.
        var startLag = 0.1
        /// How far it falls behind over a jump.
        var jumpLag = 0.3

        package init() {}
    }

    package private(set) var order: TogetherOrder
    /// What the group said last. It stands again when a wish comes to nothing.
    private var agreed: TogetherOrder
    private var wishedAt: Double?
    private var owesWord: Bool
    /// Whether the player did what the order says, so that whatever else it does next is the viewer's doing.
    private var hasObeyed = false
    private var tries = 0
    private var chases = 0
    private var chasedAt: Double?
    private var seen: (place: Double, at: Double)?
    private var told: (place: Double, at: Double)?
    /// Where the playhead stood when the player said that it runs, until it does.
    private var standing: (place: Double, at: Double)?
    private var measuredAt: Double?
    /// When the player has to be told to run, for its picture to run where the group is.
    private var startsAt: Double?
    private var starvedSince: Double?
    private var drift: Double?
    private var pace = 1.0
    private(set) var habits: Habits

    package init(_ order: TogetherOrder, habits: Habits = Habits()) {
        self.order = order
        self.habits = habits
        agreed = order
        owesWord = order.isGathering
    }

    /// Whether this player is where it should be and the others are not yet.
    package var waitsForOthers: Bool { order.isGathering && hasObeyed && !owesWord && wishedAt == nil }

    /// How far ahead of the group the player last was, while both run.
    package var distance: Double? { drift }

    /// When the player has to be looked at again at the latest.
    package func nextLook(after now: Double, rhythm: Double) -> Double {
        guard let startsAt, startsAt > now else { return now + rhythm }
        return min(now + rhythm, startsAt)
    }

    package mutating func take(_ order: TogetherOrder) {
        agreed = order
        obey(order)
        owesWord = order.isGathering
        chases = 0
    }

    private mutating func obey(_ order: TogetherOrder) {
        self.order = order
        (wishedAt, hasObeyed, tries, told, startsAt, starvedSince) = (nil, false, 0, nil, nil, nil)
        (drift, standing, measuredAt) = (nil, nil, nil)
    }

    private mutating func wish(for order: TogetherOrder, at now: Double) {
        obey(order)
        owesWord = false
        wishedAt = now
    }

    package mutating func look(_ reading: TogetherReading, at now: Double) -> [TogetherStep] {
        if let wishedAt, now - wishedAt > Self.patience {
            let isOwed = agreed.isGathering
            obey(agreed)
            owesWord = isOwed
        }
        guard reading.motion != .busy else { return [] }
        if let place = jumped(reading, at: now) {
            wish(for: .gather(place: place), at: now)
            return evened() + (reading.motion == .still ? [] : [.pause]) + [.ask(.move(to: place))]
        }
        switch order {
        case .hold(let place), .gather(let place): return wait(at: place, reading)
        case .run(let from, let at):
            startsAt = nil
            return run(from + now - at, reading, at: now, isBegun: now >= at)
        }
    }

    /// The place the viewer moved the playhead to since the last look.
    private mutating func jumped(_ reading: TogetherReading, at now: Double) -> Double? {
        defer { seen = (reading.place, now) }
        guard let seen else { return nil }
        let went = reading.place - seen.place
        return went < -Self.jump || went > now - seen.at + Self.jump ? reading.place : nil
    }

    private mutating func wait(at place: Double, _ reading: TogetherReading) -> [TogetherStep] {
        guard reading.motion == .still else {
            guard hasObeyed else { return evened() + [.pause] }
            hasObeyed = false
            return [.pause, .ask(.run)]
        }
        if abs(reading.place - place) > Self.closeness, tries < 2 {
            tries += 1
            return evened() + [move(to: place)]
        }
        hasObeyed = true
        guard owesWord else { return evened() }
        owesWord = false
        return evened() + [.ready(at: place)]
    }

    private mutating func run(_ due: Double, _ reading: TogetherReading, at now: Double, isBegun: Bool) -> [TogetherStep] {
        let behind = due - reading.place
        switch reading.motion {
        case .busy: return []
        case .still:
            if hasObeyed {
                wish(for: .hold(place: reading.place), at: now)
                return evened() + [.ask(.hold)]
            }
            if behind > Self.reach { return chase(due, at: now) }
            if behind < -habits.startLag {
                guard isBegun, behind < -Self.reach else {
                    startsAt = now - behind - habits.startLag
                    return []
                }
                return chase(due, at: now)
            }
            if let told, now - told.at < Self.rest { return [] }
            told = (reading.place, now)
            return [.play]
        case .running:
            starvedSince = nil
            if !isBegun, abs(behind) > Self.reach { return [.pause] }
            hasObeyed = true
            guard isUnderway(reading.place, at: now) else { return [] }
            if let told {
                let lag = now - told.at - (reading.place - told.place)
                if lag > 0, lag < Self.rest { habits.startLag = habits.startLag * 0.5 + lag * 0.5 }
            }
            told = nil
            return keepUp(with: due, from: reading.place, at: now)
        case .starved:
            let since = starvedSince ?? now
            starvedSince = since
            guard now - since > Self.starvation else { return [] }
            return callForWait(at: due)
        }
    }

    /// Whether the picture of a player that was told to run, or to jump, has begun to move. One that takes too long is taken at its word.
    private mutating func isUnderway(_ place: Double, at now: Double) -> Bool {
        guard told != nil || chasedAt != nil else { return true }
        let from = standing ?? (told?.place ?? place, now)
        standing = from
        guard place > from.place + Self.underway || now - from.at > Self.rest else { return false }
        standing = nil
        return true
    }

    private mutating func callForWait(at place: Double) -> [TogetherStep] {
        take(.gather(place: place))
        return evened() + [.pause, .waiting(at: place)]
    }

    private mutating func keepUp(with due: Double, from place: Double, at now: Double) -> [TogetherStep] {
        let off = place - due
        if abs(off) > Self.reach { return chase(due, at: now) }
        if chasedAt != nil {
            habits.jumpLag = min(max(habits.jumpLag - off, 0), Self.longestLag)
            chasedAt = nil
        }
        chases = 0
        if let measuredAt, now - measuredAt < Self.betweenDistances { return [] }
        measuredAt = now
        let drift = self.drift.map { $0 * 0.5 + off * 0.5 } ?? off
        self.drift = drift
        let wanted: Double
        if abs(drift) < Self.even || (pace == 1 && abs(drift) < Self.noticeable) {
            wanted = 1
        } else {
            wanted = 1 - min(max(drift / Self.haste, -Self.mostHaste), Self.mostHaste)
        }
        guard abs(wanted - pace) > Self.worthwhile || (wanted == 1 && pace != 1) else { return [] }
        pace = wanted
        return [.pace(wanted)]
    }

    /// Goes after a group that is too far away to run to. What the last jump fell short by is added to the next.
    private mutating func chase(_ due: Double, at now: Double) -> [TogetherStep] {
        if let chasedAt, now - chasedAt < Self.rest { return [] }
        guard chases < Self.mostChases else { return callForWait(at: due) }
        if chasedAt != nil, let seen { habits.jumpLag = min(max(habits.jumpLag + due - seen.place, 0), Self.longestLag) }
        chases += 1
        chasedAt = now
        (drift, standing, measuredAt) = (nil, nil, nil)
        return evened() + [move(to: due + habits.jumpLag)]
    }

    private mutating func move(to place: Double) -> TogetherStep {
        seen = nil
        return .move(to: max(place, 0))
    }

    private mutating func evened() -> [TogetherStep] {
        guard pace != 1 else { return [] }
        pace = 1
        return [.pace(1)]
    }
}

extension TogetherOrder {
    var isGathering: Bool {
        if case .gather = self { true } else { false }
    }
}
