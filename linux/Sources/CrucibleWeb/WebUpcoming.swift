import Foundation

/// When a scheduled broadcast or premiere is asked about again: every ten minutes while its start is far off, then from
/// a few seconds after it is due, every minute until the site has it live, so it plays as soon as it begins.
package enum WebUpcoming {
    /// The longest wait between two asks while the start is still far off.
    package static let farInterval: TimeInterval = 600
    /// The wait between two asks once the start has passed and the broadcast is not live yet.
    package static let dueInterval: TimeInterval = 60
    /// The wait when the site named no start time.
    package static let unknownInterval: TimeInterval = 300
    /// How long after the start the first ask after it is made, so the broadcast has begun by then.
    package static let startSlack: TimeInterval = 5

    /// How long to wait before the next ask, given when the broadcast is due (nil when no start time is known).
    package static func recheckInterval(startsAt: Date?, now: Date) -> TimeInterval {
        guard let startsAt else { return unknownInterval }
        let remaining = startsAt.timeIntervalSince(now)
        if remaining > farInterval { return farInterval }
        if remaining > 0 { return remaining + startSlack }
        return dueInterval
    }
}
