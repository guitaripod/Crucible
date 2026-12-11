import Foundation
import MidgarCore

/// When Crucible may ask for an App Store rating: at the end of a good moment and never while friction is still felt
/// (`docs/review-moments.md` in the Midgar monorepo). A film or episode watched to the end with nothing offered after it is the
/// peak, reported over the screen the player closed onto; a title given a rating is good, which asks only when another moment came
/// in the half hour before it. A paywall that came up holds every ask back for the rest of the session. MidgarKit's review policy
/// and prompter decide and ask; the App Store builds install them through `MidgarProAccess.installReviewMoments`, and source builds,
/// tests and previews install nothing, so they never ask. The demo's fictional library is not the viewer's own, so nothing in it counts.
@MainActor
package enum ReviewMoments {
    /// What ended, for the review policy to weigh.
    package enum Moment: Sendable, Equatable {
        case finishedTitle
        case ratedTitle
    }

    /// Reports a moment over the screen it ended on, a view controller on iOS.
    package static var note: (Moment, AnyObject?) -> Void = { _, _ in }
    /// Tells the policy a paywall came up, which also counts it as `paywall.view`.
    package static var notePaywallShown: (MidgarSignal.Placement) -> Void = { _ in }
    package static var notePurchaseFailure: () -> Void = {}

    /// A film or episode watched to the end, reported once the player has closed onto `screen`.
    package static func finishedTitle(over screen: AnyObject?, demo: DemoMode = .shared) {
        guard !demo.isActive else { return }
        note(.finishedTitle, screen)
    }

    /// A rating the viewer gave a title, reported from the screen the rating sheet closes onto.
    package static func ratedTitle(over screen: AnyObject?, demo: DemoMode = .shared) {
        guard !demo.isActive else { return }
        note(.ratedTitle, screen)
    }

    /// A paywall on screen, whatever brought it up.
    package static func paywallShown(_ placement: MidgarSignal.Placement) {
        notePaywallShown(placement)
    }
}
