import CrucibleCore
import CrucibleDesign
import UIKit

/// The offer above the results to work out which film or episode the typed words describe: what is sent, and the button that
/// sends it, which alone takes the focus. Hosted in a `TVHostCell`.
final class TVSceneOfferView: UIView {
    static let height: CGFloat = 130

    private let button: UIButton

    init(offer: SceneOffer, onPress: @escaping @MainActor () -> Void) {
        let hasFailed = offer.trouble != nil
        button = TVButton.make(
            .glass, title: hasFailed ? SearchCopy.retry : SearchCopy.offerAction, symbol: hasFailed ? "arrow.clockwise" : SearchCopy.offerSymbol, action: onPress)
        super.init(frame: .zero)
        button.accessibilityIdentifier = "search.offer"
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.setContentHuggingPriority(.required, for: .horizontal)
        let title = UILabel()
        title.text = SearchCopy.offerTitle
        title.font = TVFont.screenSummary
        title.textColor = Theme.Color.label
        let message = UILabel()
        message.text = SearchCopy.offerMessage(offer)
        message.font = TVFont.screenDetail
        message.textColor = Theme.Color.labelSecondary
        message.numberOfLines = 3
        let text = UIStackView(arrangedSubviews: [title, message])
        text.axis = .vertical
        text.spacing = Theme.Space.xs
        let row = UIStackView(arrangedSubviews: [text, button])
        row.alignment = .center
        row.spacing = TVMetrics.gutter
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [button] }
}
