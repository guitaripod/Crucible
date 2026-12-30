import UIKit

/// A swipe across the remote's clickpad that calls a closure.
final class TVSwipeGesture: UISwipeGestureRecognizer {
    private let onSwipe: @MainActor () -> Void

    init(_ direction: UISwipeGestureRecognizer.Direction, onSwipe: @escaping @MainActor () -> Void) {
        self.onSwipe = onSwipe
        super.init(target: nil, action: nil)
        self.direction = direction
        addTarget(self, action: #selector(swiped))
    }

    @objc private func swiped() { onSwipe() }
}

/// A press of one of the remote's buttons that calls a closure.
final class TVPressGesture: UITapGestureRecognizer {
    private let onPress: @MainActor () -> Void

    init(_ type: UIPress.PressType, onPress: @escaping @MainActor () -> Void) {
        self.onPress = onPress
        super.init(target: nil, action: nil)
        allowedPressTypes = [NSNumber(value: type.rawValue)]
        addTarget(self, action: #selector(pressed))
    }

    @objc private func pressed() { onPress() }
}
