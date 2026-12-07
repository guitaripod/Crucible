import Foundation

/// How far a live broadcast's playback trails the live edge: the time pauses have left behind it, and the pause under
/// way that has not been counted into it yet. A seek moves the count, so the Go Live button and the count it sits beside
/// keep their meaning after a pause or a seek.
package struct WebLiveRewind: Equatable, Sendable {
    /// The seconds playback trails the live edge before the pause under way, never negative and never not a number.
    package private(set) var behind: Double
    /// When the pause under way began, or nothing while playback plays.
    package private(set) var pausedAt: Date?

    package init(behind: Double = 0, pausedAt: Date? = nil) {
        self.behind = Self.seconds(behind)
        self.pausedAt = pausedAt
    }

    /// How far playback trails the live edge at `now`: the count plus the pause under way, or the count alone while
    /// playback plays.
    package func shownBehind(at now: Date) -> Double {
        behind + pauseLength(at: now)
    }

    /// Counts the player's state at `now`: a pause starts with the first tick that sees it, and the first tick that sees
    /// playback again adds the pause's length to `behind` once.
    package mutating func tick(paused: Bool, at now: Date) {
        if paused {
            if pausedAt == nil { pausedAt = now }
        } else if let began = pausedAt {
            behind += Self.length(from: began, to: now)
            pausedAt = nil
        }
    }

    /// Moves the count `seconds` towards the live edge, or back from it when they are negative, stopping at the edge.
    /// A pause under way keeps running, so the time it has lasted is still counted after the move.
    package mutating func seek(by seconds: Double) {
        guard seconds.isFinite, seconds != 0 else { return }
        behind = max(0, behind - seconds)
    }

    /// Puts playback back at the live edge and forgets the pause under way.
    package mutating func returnedLive() {
        behind = 0
        pausedAt = nil
    }

    /// How long the pause under way has lasted at `now`, or nothing while playback plays.
    private func pauseLength(at now: Date) -> Double {
        guard let pausedAt else { return 0 }
        return Self.length(from: pausedAt, to: now)
    }

    /// How long `began` to `now` lasted, a clock that went backwards lasting nothing.
    private static func length(from began: Date, to now: Date) -> Double {
        max(0, now.timeIntervalSince(began))
    }

    /// A count held to zero or more, with one that is not a number counting as none.
    private static func seconds(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return max(0, value)
    }
}
