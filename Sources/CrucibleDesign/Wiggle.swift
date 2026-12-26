import MidgarCore
import UIKit

/// The small shake of things that can be moved, as icons on the Home Screen have. With Reduce Motion they stand still and
/// only fade a little.
@MainActor
package enum Wiggle {
    private static let key = "arrange.wiggle"

    /// `index` sets neighbours a little apart in time, so a row does not sway as one.
    package static func start(_ view: UIView, index: Int, degrees: CGFloat = 1.6) {
        guard !UIAccessibility.isReduceMotionEnabled else {
            view.alpha = 0.85
            return
        }
        guard view.layer.animation(forKey: key) == nil else { return }
        let angle = degrees * .pi / 180
        let turn = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        turn.preferredFrameRateRange = MidgarFrameRate.drift.range()
        turn.values = [-angle, angle, -angle]
        turn.keyTimes = [0, 0.5, 1]
        turn.duration = 0.26 + Double(index % 3) * 0.02
        turn.timeOffset = Double(index % 5) * 0.05
        turn.repeatCount = .infinity
        turn.isAdditive = true
        turn.isRemovedOnCompletion = false
        view.layer.add(turn, forKey: key)
    }

    package static func stop(_ view: UIView) {
        view.layer.removeAnimation(forKey: key)
        view.alpha = 1
    }
}
