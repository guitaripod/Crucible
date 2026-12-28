import UIKit

/// A tap that runs a closure.
final class TapGesture: UITapGestureRecognizer {
    private let onTap: () -> Void

    init(onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(took))
    }

    /// The recogniser is its own target, since it has no closure of its own.
    @objc private func took() { onTap() }
}
