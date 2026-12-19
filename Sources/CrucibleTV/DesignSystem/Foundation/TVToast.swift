import CrucibleDesign
import UIKit

/// A brief glass capsule near the top of the screen confirming a quick action, such as a Seerr request, without taking focus
/// or input. A newer message replaces the one showing.
@MainActor
enum TVToast {
    private static weak var current: UIVisualEffectView?

    static func flash(_ message: String, symbol: String = "checkmark.circle", in host: UIViewController?) {
        guard let host, let window = host.viewIfLoaded?.window ?? host.view.window,
              let container = window.rootViewController?.view else { return }
        current?.removeFromSuperview()
        let toast = UIVisualEffectView(effect: UIBlurEffect(style: .dark))
        toast.accessibilityIdentifier = "seerr.toast"
        toast.isAccessibilityElement = true
        toast.accessibilityLabel = message
        toast.isUserInteractionEnabled = false
        toast.layer.cornerRadius = 28
        toast.layer.cornerCurve = .continuous
        toast.clipsToBounds = true
        toast.translatesAutoresizingMaskIntoConstraints = false

        let badge = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .bold)))
        badge.tintColor = Theme.Color.onAccent
        badge.backgroundColor = Theme.Color.accent
        badge.contentMode = .center
        badge.layer.cornerRadius = 17
        badge.translatesAutoresizingMaskIntoConstraints = false

        let label = UILabel()
        label.text = message
        label.font = TVFont.cardTitle
        label.textColor = .white
        label.numberOfLines = 2
        label.translatesAutoresizingMaskIntoConstraints = false
        label.accessibilityIdentifier = "seerr.toast.text"

        let row = UIStackView(arrangedSubviews: [badge, label])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = TVMetrics.Card.badgeInset
        row.translatesAutoresizingMaskIntoConstraints = false
        toast.contentView.addSubview(row)
        container.addSubview(toast)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 34),
            badge.heightAnchor.constraint(equalToConstant: 34),
            row.leadingAnchor.constraint(equalTo: toast.contentView.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: toast.contentView.trailingAnchor, constant: -24),
            row.topAnchor.constraint(equalTo: toast.contentView.topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: toast.contentView.bottomAnchor, constant: -12),
            toast.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            toast.topAnchor.constraint(equalTo: container.safeAreaLayoutGuide.topAnchor, constant: 36),
            toast.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 64),
            toast.widthAnchor.constraint(lessThanOrEqualToConstant: 900),
        ])
        UIAccessibility.post(notification: .announcement, argument: message)
        current = toast
        toast.alpha = 0
        toast.transform = CGAffineTransform(translationX: 0, y: -12)
        UIView.animate(withDuration: TVMotion.animationsEnabled ? 0.25 : 0) {
            toast.alpha = 1
            toast.transform = .identity
        }
        UIView.animate(withDuration: TVMotion.animationsEnabled ? 0.3 : 0, delay: 2.2, options: [.beginFromCurrentState]) {
            toast.alpha = 0
        } completion: { _ in
            if current === toast { current = nil }
            toast.removeFromSuperview()
        }
    }
}
