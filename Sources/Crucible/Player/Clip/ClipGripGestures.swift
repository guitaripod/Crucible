@preconcurrency import UIKit

/// Two fingers that size the clip's picture and one that moves it, read as one hand: the place it all began, how far the fingers
/// have spread since and how far they have gone.
@MainActor
final class ClipGripGestures: NSObject, UIGestureRecognizerDelegate {
    struct Grip {
        let anchor: CGPoint
        let scale: Double
        let moved: CGPoint
    }

    /// Whether a hand may take hold of the picture now.
    var canBegin: (() -> Bool)?
    /// A hand took hold, or took it anew with another number of fingers.
    var onBegin: (() -> Void)?
    var onChange: ((Grip) -> Void)?
    var onEnd: (() -> Void)?

    private let pan = UIPanGestureRecognizer()
    private let pinch = UIPinchGestureRecognizer()
    private weak var view: UIView?
    private var anchor: CGPoint?
    private var fingers = 0

    init(on view: UIView) {
        self.view = view
        super.init()
        pan.maximumNumberOfTouches = 2
        pan.allowedScrollTypesMask = .all
        for recognizer in [pan, pinch] as [UIGestureRecognizer] {
            recognizer.delegate = self
            recognizer.addTarget(self, action: #selector(moved))
            view.addGestureRecognizer(recognizer)
        }
    }

    private static func isActive(_ recognizer: UIGestureRecognizer) -> Bool { recognizer.state == .began || recognizer.state == .changed }

    /// A gesture recognizer has no closure of its own to call.
    @objc private func moved() {
        guard let view else { return }
        guard Self.isActive(pan) || Self.isActive(pinch) else {
            guard anchor != nil else { return }
            anchor = nil
            fingers = 0
            onEnd?()
            return
        }
        let count = Self.isActive(pinch) ? 2 : 1
        if anchor == nil || count != fingers {
            fingers = count
            pan.setTranslation(.zero, in: view)
            pinch.scale = 1
            anchor = (count == 2 ? pinch as UIGestureRecognizer : pan).location(in: view)
            onBegin?()
        }
        guard let anchor else { return }
        let moved = Self.isActive(pan) ? pan.translation(in: view) : .zero
        onChange?(Grip(anchor: anchor, scale: count == 2 ? Double(pinch.scale) : 1, moved: moved))
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool { canBegin?() ?? false }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        (recognizer === pan && other === pinch) || (recognizer === pinch && other === pan)
    }
}
