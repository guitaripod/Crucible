import Foundation

/// A note to the viewer about Crucible Pro, shown on Apple TV at the moments it is worth something: after a finished video, when
/// the Pro Week begins or is about to end, and shortly before a free trial bought before decision D22 ends.
package struct ProMoment: Equatable, Sendable {
    package enum Kind: Equatable, Sendable {
        case firstFinish
        case trialEnding(Date)
        case proWeekStarted
        case proWeekLastDay
    }

    package enum Action: Equatable, Sendable {
        case openStatistics
        case seePro
        case acknowledge
    }

    package var kind: Kind
    package var title: String
    package var message: String
    package var action: Action
    package var actionTitle: String
}

/// What each Pro moment says and when it is due. The screens only place the words; nothing here touches the store.
package enum ProTVMoments {
    package static let trialWarningWindow: TimeInterval = 2 * 24 * 60 * 60

    /// After a finished video a trial viewer is pointed at what the trial unlocked. Nothing for anyone else: a free viewer hears of
    /// Pro from the Pro Week and from Play once it is over.
    package static func firstFinish(status: ProStatus, isStoreBacked: Bool, isDemo: Bool) -> ProMoment? {
        guard isStoreBacked, !isDemo, status.entitlement?.isTrial == true else { return nil }
        return ProMoment(
            kind: .firstFinish,
            title: String(localized: "Your Crucible Pro trial is on"),
            message: String(localized: "Statistics now covers every range and library, and Top Shelf shows Continue Watching on the Apple TV Home screen."),
            action: .openStatistics,
            actionTitle: String(localized: "Open Statistics")
        )
    }

    /// The product's name alone, since an alert on Apple TV cuts a longer button off.
    private static let proButton = "Crucible Pro"

    /// The first play began the Pro Week: until when everything is open and what follows. An early copy also hears its price, and the
    /// button then leads to it.
    package static func proWeekStarted(endsAt: Date, earlyPrice: String?) -> ProMoment {
        ProMoment(
            kind: .proWeekStarted,
            title: ProWeek.startTitle,
            message: [ProWeek.startMessage(endsAt: endsAt), earlyPrice.map(ProWeek.earlyPriceLine)].compactMap { $0 }.joined(separator: "\n\n"),
            action: earlyPrice == nil ? .openStatistics : .seePro,
            actionTitle: earlyPrice == nil ? String(localized: "Open Statistics") : proButton
        )
    }

    /// The Pro Week ends within a day: when, and the way to keep everything playing.
    package static func proWeekLastDay(endsAt: Date, now: Date = Date()) -> ProMoment {
        ProMoment(
            kind: .proWeekLastDay,
            title: ProWeek.daysLeftText(until: endsAt, now: now),
            message: ProWeek.runningLine(until: endsAt),
            action: .seePro,
            actionTitle: proButton
        )
    }

    /// Within two days of the end of a free trial: the date, what happens then and, when there is watch time, what Statistics holds.
    package static func trialEnding(status: ProStatus, weekWatchSeconds: Int?, now: Date = Date()) -> ProMoment? {
        guard
            let entitlement = status.entitlement,
            entitlement.kind == .subscription,
            entitlement.isTrial,
            let endsAt = entitlement.expiresAt,
            endsAt > now,
            endsAt.timeIntervalSince(now) <= trialWarningWindow
        else { return nil }
        let date = endsAt.formatted(date: .abbreviated, time: .omitted)
        var lines = [
            entitlement.willRenew
                ? String(localized: "Your free trial ends on \(date) and Crucible Pro then renews yearly.")
                : String(localized: "Your free trial ends on \(date) and Crucible Pro will not renew.")
        ]
        if let weekWatchSeconds, weekWatchSeconds > 0 {
            let watched = Formatters.duration(Double(weekWatchSeconds))
            lines.append(String(localized: "This week you watched \(watched); full Statistics keeps every week."))
        }
        lines.append(entitlement.willRenew ? ProTVPresentation.manageSubscriptionText : String(localized: "Full Statistics and Top Shelf lock again after that date."))
        return ProMoment(
            kind: .trialEnding(endsAt),
            title: String(localized: "Your free trial ends soon"),
            message: lines.joined(separator: "\n"),
            action: .acknowledge,
            actionTitle: String(localized: "OK")
        )
    }
}

/// Remembers which Pro moments were shown, so each appears once: the first-finish note once per install, the trial note once per
/// trial end date. The Pro Week's two notes are remembered with the week itself (`ProWeekStore`), so this never holds them.
package struct ProMomentLedger {
    private static let firstFinishKey = "proMoment.firstFinishShown"
    private static let trialEndingKey = "proMoment.trialEndingShown"

    private let defaults: UserDefaults

    package init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    package func hasShown(_ kind: ProMoment.Kind) -> Bool {
        switch kind {
        case .firstFinish:
            return defaults.bool(forKey: Self.firstFinishKey)
        case .trialEnding(let endsAt):
            return defaults.object(forKey: Self.trialEndingKey) as? TimeInterval == endsAt.timeIntervalSince1970.rounded()
        case .proWeekStarted, .proWeekLastDay:
            return false
        }
    }

    package func markShown(_ kind: ProMoment.Kind) {
        switch kind {
        case .firstFinish:
            defaults.set(true, forKey: Self.firstFinishKey)
        case .trialEnding(let endsAt):
            defaults.set(endsAt.timeIntervalSince1970.rounded(), forKey: Self.trialEndingKey)
        case .proWeekStarted, .proWeekLastDay:
            break
        }
    }

    /// Forgets every shown moment, for a debug launch that starts as a new install.
    package func reset() {
        defaults.removeObject(forKey: Self.firstFinishKey)
        defaults.removeObject(forKey: Self.trialEndingKey)
    }
}
