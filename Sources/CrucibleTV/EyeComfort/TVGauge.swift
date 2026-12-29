import CrucibleDesign
import UIKit

/// How far along a setting stands, as a filled track.
final class TVGauge: UIView {
    private let fill = UIView()
    private var fraction: CGFloat = 0

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        clipsToBounds = true
        fill.backgroundColor = .systemOrange
        addSubview(fill)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ fraction: Double, track: UIColor, animated: Bool) {
        backgroundColor = track
        self.fraction = CGFloat(fraction)
        guard animated, window != nil else { return place() }
        TVMotion.animate(0.15, options: [.allowUserInteraction, .beginFromCurrentState]) { self.place() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        place()
    }

    private func place() {
        fill.frame = CGRect(x: 0, y: 0, width: bounds.width * fraction, height: bounds.height)
        fill.layer.cornerRadius = bounds.height / 2
    }
}
