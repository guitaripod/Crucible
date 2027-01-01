import Foundation
import MidgarCore

/// How long a change of channel takes, from the press to a picture that moves. It is written in the log once per change, on
/// every platform in the same words, so one search reads the number anywhere.
package struct LiveChannelClock: Sendable {
    private var pressed: ContinuousClock.Instant?

    package init() {}

    package mutating func press(at now: ContinuousClock.Instant = .now) {
        pressed = now
    }

    /// The picture of `channel` moves. Returns the milliseconds since the press the first time, nothing after that.
    @discardableResult
    package mutating func picture(of channel: String, at now: ContinuousClock.Instant = .now) -> Int? {
        guard let pressed else { return nil }
        self.pressed = nil
        let took = Int((pressed.duration(to: now) / .milliseconds(1)).rounded())
        MidgarLog.notice("Channel \(channel) had a picture after \(took) ms", category: .liveTV)
        return took
    }
}
