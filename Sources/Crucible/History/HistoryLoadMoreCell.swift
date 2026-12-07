import CrucibleDesign
import UIKit

/// The foot of a history page whose next page did not arrive: says so quietly and offers the load again.
final class HistoryLoadMoreCell: UICollectionViewCell {
    private let messageLabel = UILabel()
    private let retryButton = UIButton(configuration: ThemeButton.glassConfiguration(title: String(localized: "Try Again"), symbol: "arrow.clockwise"))
    private var onRetry: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        messageLabel.text = String(localized: "Couldn't load history")
        messageLabel.font = Theme.Font.footnote
        messageLabel.adjustsFontForContentSizeCategory = true
        messageLabel.textColor = Theme.Color.labelSecondary
        messageLabel.textAlignment = .center

        retryButton.addAction(UIAction { [weak self] _ in self?.onRetry?() }, for: .primaryActionTriggered)
        retryButton.isPointerInteractionEnabled = true

        let stack = UIStackView(arrangedSubviews: [messageLabel, retryButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = Theme.Space.xs
        stack.pin(to: contentView, insets: NSDirectionalEdgeInsets(top: Theme.Space.s, leading: Theme.Space.m, bottom: Theme.Space.l, trailing: Theme.Space.m))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(isRetrying: Bool, onRetry: @escaping () -> Void) {
        self.onRetry = onRetry
        var configuration = ThemeButton.glassConfiguration(title: String(localized: "Try Again"), symbol: isRetrying ? nil : "arrow.clockwise")
        configuration.showsActivityIndicator = isRetrying
        retryButton.configuration = configuration
        retryButton.isEnabled = !isRetrying
        messageLabel.isHidden = isRetrying
        accessibilityElements = isRetrying ? [retryButton] : [messageLabel, retryButton]
    }
}
