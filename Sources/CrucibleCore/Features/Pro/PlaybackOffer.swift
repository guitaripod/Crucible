import Foundation

/// What the end of a playback leads to: the announcement of the Pro Week its first play began (`ProAccess.requestPlayback`), and on
/// the week's last day the way to keep everything playing. After the week the next Play itself says so, so nothing is said here.
@MainActor
package enum PlaybackOffer {
    package enum Outcome: Equatable, Sendable {
        /// Nothing to show.
        case nothing
        /// The Pro Week has begun and the viewer has not been told yet.
        case proWeekStarted(endsAt: Date)
        /// The Pro Week ends within a day and the viewer has not been told yet.
        case proWeekLastDay(endsAt: Date)
    }

    /// What to show now that a player has closed. The demo is silent unless it previews the free version.
    package static func afterPlaying(access: ProAccess = .shared, demo: DemoMode = .shared) -> Outcome {
        guard access.isStoreBacked, let endsAt = access.proWeekEndsAt, !demo.isActive || demo.previewsFreeVersion else { return .nothing }
        if access.isProWeekAnnouncementDue { return .proWeekStarted(endsAt: endsAt) }
        return access.isProWeekLastDayNoticeDue ? .proWeekLastDay(endsAt: endsAt) : .nothing
    }
}
