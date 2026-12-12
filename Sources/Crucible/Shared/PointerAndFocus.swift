@preconcurrency import UIKit

extension UIView {
    /// Artwork a trackpad pointer or a hovering Apple Pencil rests on lifts toward the viewer, the way posters do across iPadOS.
    func liftsOnHover(cornerRadius: CGFloat) {
        hoverStyle = UIHoverStyle(effect: .lift, shape: .rect(cornerRadius: cornerRadius, cornerCurve: .continuous))
    }

    /// Draws the keyboard focus ring of the cell this view sits in around `card` instead of around the whole cell and its caption.
    /// Call it from `layoutSubviews`, since the ring follows the card's frame.
    func ringsFocus(around card: UIView, cornerRadius: CGFloat) {
        var ancestor = superview
        while let view = ancestor, !(view is UICollectionViewCell) {
            ancestor = view.superview
        }
        guard let cell = ancestor as? UICollectionViewCell, !card.bounds.isEmpty else { return }
        let effect = UIFocusHaloEffect(roundedRect: card.convert(card.bounds, to: cell), cornerRadius: cornerRadius, curve: .continuous)
        effect.referenceView = card
        cell.focusEffect = effect
    }
}

extension UIView {
    /// Sinks the view a touch while a finger or pointer holds it and springs it back on release, the quiet sign that a card
    /// answers taps; under Reduce Motion it stays still.
    func showsPress(_ pressed: Bool) {
        let target = pressed && !UIAccessibility.isReduceMotionEnabled ? CGAffineTransform(scaleX: 0.96, y: 0.96) : .identity
        guard transform != target else { return }
        UIView.animate(springDuration: pressed ? 0.18 : 0.42, bounce: pressed ? 0 : 0.45, initialSpringVelocity: 0, delay: 0,
                       options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.transform = target
        }
    }
}

extension UIConfigurationState {
    /// Whether a finger or pointer is holding down the cell this state belongs to.
    var isPressed: Bool { (self as? UICellConfigurationState)?.isHighlighted ?? false }
}

extension UICollectionView {
    /// Lets a hardware keyboard move through the cells with the arrow and Tab keys and open one with Return or Space, coming back to the
    /// cell it left.
    func allowsKeyboardFocus() {
        allowsFocus = true
        remembersLastFocusedIndexPath = true
    }
}

/// The hover highlight UIKit gives its own controls, for a custom control that answers a click: standard controls and
/// collection cells already have theirs, so add this only to a bare custom view and hold one for as long as it lives.
@MainActor
final class PointerHighlight: NSObject, UIPointerInteractionDelegate {
    private weak var view: UIView?

    init(view: UIView) {
        self.view = view
        super.init()
        view.addInteraction(UIPointerInteraction(delegate: self))
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        guard let view else { return nil }
        return UIPointerStyle(effect: .highlight(UITargetedPreview(view: view)))
    }
}

extension UIView {
    /// The safe area, stepping sideways around an iPad window's controls in the top corner (iPadOS 26) instead of pushing content down.
    var cornerAdaptiveSafeArea: UILayoutGuide {
        if #available(iOS 26.0, *) {
            return layoutGuide(for: .safeArea(cornerAdaptation: .horizontal))
        }
        return safeAreaLayoutGuide
    }
}
