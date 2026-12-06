import UIKit

/// One entry point for tactile feedback so every screen speaks the same vocabulary. Apple TV has
/// no haptic hardware, so every call is a no-op there.
@MainActor
package enum Haptics {
    #if os(iOS)
    package static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }

    package static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    package static func medium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    package static func soft() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }

    private static let thudGenerator = UIImpactFeedbackGenerator(style: .soft)

    /// Wakes the engine for a `thud` that is about to be felt, so it lands on the frame it belongs to.
    package static func readyThud() {
        thudGenerator.prepare()
    }

    /// Something heavy coming to rest, as hard as it arrived: `strength` runs from 0 to 1.
    package static func thud(strength: CGFloat) {
        thudGenerator.impactOccurred(intensity: min(max(strength, 0), 1))
    }

    package static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    package static func error() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
    #else
    package static func selection() {}

    package static func light() {}

    package static func medium() {}

    package static func soft() {}

    package static func readyThud() {}

    package static func thud(strength: CGFloat) {}

    package static func success() {}

    package static func error() {}
    #endif
}
