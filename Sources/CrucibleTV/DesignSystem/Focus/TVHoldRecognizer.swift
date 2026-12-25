import UIKit

/// Select held down on whatever has focus inside a view. It works beside the hold that opens a card's menu, which the
/// collection view around the view listens for as well and would otherwise win.
final class TVHoldRecognizer: UILongPressGestureRecognizer, UIGestureRecognizerDelegate {
    private static let duration: TimeInterval = 0.45

    private let onHold: @MainActor () -> Void

    init(onHold: @escaping @MainActor () -> Void) {
        self.onHold = onHold
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(changed))
        allowedPressTypes = [NSNumber(value: UIPress.PressType.select.rawValue)]
        minimumPressDuration = Self.duration
        delegate = self
    }

    @objc private func changed() {
        if state == .began { onHold() }
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}
