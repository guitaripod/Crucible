import CrucibleCore
@preconcurrency import UIKit

/// Shades the parts of an upright clip that the apps it is for cover with their own words and buttons, while its picture is being placed.
@MainActor
final class ClipClearingView: UIView {
    private let shade = CAShapeLayer()
    private let line = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        alpha = 0
        shade.fillColor = UIColor.black.withAlphaComponent(0.3).cgColor
        shade.fillRule = .evenOdd
        line.fillColor = nil
        line.strokeColor = UIColor.white.withAlphaComponent(0.75).cgColor
        line.lineWidth = 1
        line.lineDashPattern = [5, 4]
        layer.addSublayer(shade)
        layer.addSublayer(line)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Draws what `shape` leaves clear of a clip that fills this view.
    func show(_ shape: ClipShape) {
        let clearing = ClipClearing(for: shape)
        let clear = CGRect(
            x: bounds.width * clearing.left, y: bounds.height * clearing.top,
            width: bounds.width * (1 - clearing.left - clearing.right), height: bounds.height * (1 - clearing.top - clearing.bottom)
        )
        let inside = UIBezierPath(roundedRect: clear, cornerRadius: 6)
        let outside = UIBezierPath(rect: bounds)
        outside.append(inside)
        shade.path = outside.cgPath
        line.path = inside.cgPath
    }

    func setShown(_ isShown: Bool) {
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) { self.alpha = isShown ? 1 : 0 }
    }
}
