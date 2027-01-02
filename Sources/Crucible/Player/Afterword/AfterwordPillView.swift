import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The glass button over the credits that opens the rating and comments, above where the skip button sits.
@MainActor
final class AfterwordPillView: UIView {
    private let onTap: () -> Void

    init(onTap: @escaping () -> Void) {
        self.onTap = onTap
        super.init(frame: .zero)
        var config = Glass.glassButton {
            var fallback = UIButton.Configuration.filled()
            fallback.baseBackgroundColor = UIColor.black.withAlphaComponent(0.6)
            return fallback
        }
        config.title = AfterwordCopy.open
        config.image = UIImage(systemName: AfterwordCopy.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        config.imagePadding = 8
        config.baseForegroundColor = Theme.Color.onArt
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 18, bottom: 0, trailing: 20)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.buttonLabel
            return outgoing
        }
        let button = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in self?.onTap() })
        button.isPointerInteractionEnabled = true
        button.accessibilityIdentifier = "afterword.open"
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: SkipPillView.height),
        ])
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Leaves the skip button its place, which comes and goes on its own.
    func present(in host: UIView) {
        PlayerRoom.of(host).hold(self, at: .credits)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        alpha = 0
        UIView.animate(withDuration: 0.25) { self.alpha = 1 }
    }

    func dismiss(animated: Bool) {
        isUserInteractionEnabled = false
        guard animated, !UIAccessibility.isReduceMotionEnabled else { return removeFromSuperview() }
        UIView.animate(withDuration: 0.2, delay: 0, options: .beginFromCurrentState) { self.alpha = 0 } completion: { _ in self.removeFromSuperview() }
    }
}
