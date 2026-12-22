/// Tells a player when playback enters the credits and when the viewer goes back before them, once each, so what is offered over
/// the credits comes up once and leaves with them.
package struct CreditsWatch: Equatable, Sendable {
    package enum Step: Equatable, Sendable {
        case entered
        case left
    }

    package private(set) var isInCredits = false

    package init() {}

    /// Whether the playhead at `absolute` has come to the credits, on the very second Skip Credits does: what is offered over them
    /// arrives together. A title whose credits nobody marked has them in its last stretch.
    package static func hasReached(absolute: Double, duration: Double, creditsStart: Double?) -> Bool {
        guard duration > 0 else { return false }
        if let creditsStart { return absolute >= creditsStart }
        return ItemEndRule.isGenuineEnd(absolute: absolute, duration: duration, creditsStart: nil)
    }

    package mutating func moved(inCredits: Bool) -> Step? {
        guard inCredits != isInCredits else { return nil }
        isInCredits = inCredits
        return inCredits ? .entered : .left
    }
}
