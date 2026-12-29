import UIKit

/// Left, right, up and down from the remote as steps, for a control that takes them itself instead of letting the focus move: a
/// click on a side of the clickpad, a swipe across it, or a held side, which goes on stepping until it is let go.
@MainActor
final class TVRemotePad: NSObject, UIGestureRecognizerDelegate {
    enum Direction: CaseIterable {
        case left
        case right
        case up
        case down

        fileprivate var press: UIPress.PressType {
            switch self {
            case .left: .leftArrow
            case .right: .rightArrow
            case .up: .upArrow
            case .down: .downArrow
            }
        }

        fileprivate var swipe: UISwipeGestureRecognizer.Direction {
            switch self {
            case .left: .left
            case .right: .right
            case .up: .up
            case .down: .down
            }
        }
    }

    private static let holdDelay: TimeInterval = 0.4
    private static let holdInterval: Duration = .milliseconds(110)

    private let takes: (Direction) -> Bool
    private let onStep: (Direction) -> Void
    private var directions: [ObjectIdentifier: Direction] = [:]
    private var repeating: Task<Void, Never>?

    /// Listens on `view`. `takes` says whether a direction is wanted now; the others stay with whatever is under the pad.
    init(on view: UIView, takes: @escaping (Direction) -> Bool, onStep: @escaping (Direction) -> Void) {
        self.takes = takes
        self.onStep = onStep
        super.init()
        for direction in Direction.allCases {
            let click = UITapGestureRecognizer(target: self, action: #selector(stepped(_:)))
            click.allowedPressTypes = [NSNumber(value: direction.press.rawValue)]
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
            hold.allowedPressTypes = [NSNumber(value: direction.press.rawValue)]
            hold.minimumPressDuration = Self.holdDelay
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(stepped(_:)))
            swipe.direction = direction.swipe
            swipe.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
            for gesture in [click, hold, swipe] {
                gesture.delegate = self
                directions[ObjectIdentifier(gesture)] = direction
                view.addGestureRecognizer(gesture)
            }
        }
    }

    deinit { repeating?.cancel() }

    @objc private func stepped(_ gesture: UIGestureRecognizer) {
        guard let direction = directions[ObjectIdentifier(gesture)] else { return }
        onStep(direction)
    }

    @objc private func held(_ gesture: UIGestureRecognizer) {
        repeating?.cancel()
        guard gesture.state == .began, let direction = directions[ObjectIdentifier(gesture)] else { return }
        repeating = Task { [weak self] in
            while !Task.isCancelled, let self, takes(direction) {
                onStep(direction)
                try? await Task.sleep(for: Self.holdInterval)
            }
        }
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        directions[ObjectIdentifier(gesture)].map(takes) ?? false
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
        directions[ObjectIdentifier(gesture)].map(takes) ?? false
    }
}
