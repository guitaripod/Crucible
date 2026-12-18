import UIKit

/// Tells a screen whether the room beside it changed: a bar that moves to the other edge on the fold does, so the screen's rows
/// are measured again. The bars growing and shrinking as a large title collapses changes only the safe area's top, which leaves
/// the rows as they are; measuring every row again at each frame of a scroll away from the top dropped frames.
struct SideSafeAreaWatch {
    private var sides = UIEdgeInsets.zero

    /// Whether the safe area's leading or trailing side moved since this was last asked.
    @MainActor
    mutating func moved(in view: UIView) -> Bool {
        let insets = view.safeAreaInsets
        let now = UIEdgeInsets(top: 0, left: insets.left, bottom: 0, right: insets.right)
        guard now != sides else { return false }
        sides = now
        return true
    }
}
