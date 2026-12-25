import UIKit

/// A touch and hold that runs a closure when it takes.
final class HoldGesture: UILongPressGestureRecognizer {
    var onHold: (() -> Void)?

    init(onHold: (() -> Void)? = nil) {
        self.onHold = onHold
        super.init(target: nil, action: nil)
        minimumPressDuration = 0.42
        addTarget(self, action: #selector(took))
    }

    /// The recogniser is its own target, since it has no closure of its own.
    @objc private func took() {
        if state == .began { onHold?() }
    }
}
