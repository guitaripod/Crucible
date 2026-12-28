import Foundation

/// How far a click of the remote skips. The system player skips its own ten seconds; Crucible moves that
/// skip to the distance the viewer chose for each direction.
package enum SkipRule {
    package enum Direction: Equatable, Sendable {
        case back
        case forward
    }

    /// The distances Settings offers, in seconds.
    package static let choices = [5, 10, 15, 30, 45, 60]
    package static let defaultSeconds = 10

    /// Where a click lands on the item's timeline: `seconds` from `absolute`, never before the start and,
    /// when the duration is known, never past the end.
    package static func target(from absolute: Double, direction: Direction, seconds: Int, duration: Double) -> Double {
        let moved = absolute + (direction == .back ? -Double(seconds) : Double(seconds))
        let upper = duration > 0 ? max(0, duration - 1) : .infinity
        return min(max(0, moved), upper)
    }

    package static func label(for seconds: Int) -> String {
        if seconds == 60 { return String(localized: "1 Minute") }
        return seconds % 60 == 0 ? String(localized: "\(seconds / 60) Minutes") : String(localized: "\(seconds) Seconds")
    }
}

/// Clicks on one side made close together, which read as one skip: "−15 s", not "−5 s" three times.
package struct SkipRun: Sendable, Equatable {
    /// How long after a click the next one still belongs to the same run, in seconds.
    package static let gap = PictureTaps.runGap

    private var direction: SkipRule.Direction?
    private var total = 0
    private var last = 0.0

    package init() {}

    /// Adds a click of `seconds` made at `time` and returns what the run has added up to, negative when it goes back.
    package mutating func add(_ direction: SkipRule.Direction, seconds: Int, at time: Double) -> Int {
        if self.direction != direction || time - last > Self.gap { total = 0 }
        self.direction = direction
        last = time
        total += direction == .back ? -seconds : seconds
        return total
    }
}

/// What holding the left or right side of the remote's clickpad does. The system's own scan (rewind or
/// fast-forward through the picture) is the default; the others jump straight to a place.
package enum HoldAction: Int, CaseIterable, Sendable {
    case scan = 0
    case jumpOneMinute = 60
    case jumpTwoMinutes = 120
    case jumpFiveMinutes = 300
    case jumpTenMinutes = 600
    case edge = -1

    /// The jump in seconds, or nil for the scan and the edge.
    package var jumpSeconds: Int? {
        switch self {
        case .scan, .edge: return nil
        default: return rawValue
        }
    }

    /// The title for the side it is set on: holding left goes back, holding right goes ahead. The edge is
    /// the start of the item on the left and the next episode on the right.
    package func title(forward: Bool) -> String {
        switch self {
        case .scan: return forward ? String(localized: "Fast Forward") : String(localized: "Rewind")
        case .edge: return forward ? String(localized: "Next Episode") : String(localized: "Start Over")
        default:
            let minutes = rawValue / 60
            let amount = minutes == 1 ? String(localized: "1 Minute") : String(localized: "\(minutes) Minutes")
            return forward ? String(localized: "Jump Ahead \(amount)") : String(localized: "Jump Back \(amount)")
        }
    }
}

extension Preferences {
    private static let skipBackKey = "skipBackSeconds"
    private static let skipForwardKey = "skipForwardSeconds"
    private static let holdLeftKey = "holdLeftAction"
    private static let holdRightKey = "holdRightAction"

    /// How far a click left skips back, from `SkipRule.choices`.
    package static var skipBackSeconds: Int {
        get { skipSeconds(forKey: skipBackKey) }
        set { setSkipSeconds(newValue, forKey: skipBackKey) }
    }

    /// How far a click right skips ahead, from `SkipRule.choices`.
    package static var skipForwardSeconds: Int {
        get { skipSeconds(forKey: skipForwardKey) }
        set { setSkipSeconds(newValue, forKey: skipForwardKey) }
    }

    /// What holding the left side of the clickpad does.
    package static var holdLeftAction: HoldAction {
        get { HoldAction(rawValue: UserDefaults.standard.integer(forKey: holdLeftKey)) ?? .scan }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: holdLeftKey) }
    }

    /// What holding the right side of the clickpad does.
    package static var holdRightAction: HoldAction {
        get { HoldAction(rawValue: UserDefaults.standard.integer(forKey: holdRightKey)) ?? .scan }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: holdRightKey) }
    }

    private static func skipSeconds(forKey key: String) -> Int {
        guard let stored = UserDefaults.standard.object(forKey: key) as? Int, SkipRule.choices.contains(stored) else {
            return SkipRule.defaultSeconds
        }
        return stored
    }

    private static func setSkipSeconds(_ seconds: Int, forKey key: String) {
        UserDefaults.standard.set(SkipRule.choices.contains(seconds) ? seconds : SkipRule.defaultSeconds, forKey: key)
    }
}
