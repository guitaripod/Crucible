import CrucibleCore
import CrucibleDesign
import UIKit

/// Asks, once Crucible Server is paired, how setting it up was: Easy or Hard. The answer is counted and thanked, and
/// after Hard a button opens a mail to say what went wrong.
final class CompanionSetupFeedbackView: UIView {
    var onVerdict: ((SetupVerdict) -> Void)?
    var onTellMore: (() -> Void)?

    private let question = UILabel()
    private let buttons = UIStackView()
    private let thanks = UILabel()
    private lazy var tellMore = UIButton(configuration: Self.plain(CompanionSetupCopy.tellMore, symbol: "bubble.left"), primaryAction: UIAction { [weak self] _ in
        self?.onTellMore?()
    })

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.Color.surface
        layer.cornerRadius = Theme.Radius.m
        layer.cornerCurve = .continuous

        question.font = Theme.Font.subheadlineSemibold
        question.textColor = Theme.Color.label
        question.numberOfLines = 0
        question.adjustsFontForContentSizeCategory = true
        question.text = CompanionSetupCopy.feedbackQuestion

        thanks.font = Theme.Font.subheadline
        thanks.textColor = Theme.Color.labelSecondary
        thanks.numberOfLines = 0
        thanks.adjustsFontForContentSizeCategory = true
        thanks.text = CompanionSetupCopy.thanks
        thanks.isHidden = true
        tellMore.isHidden = true
        tellMore.contentHorizontalAlignment = .leading
        tellMore.accessibilityIdentifier = "companionSetup.feedback.more"

        buttons.axis = .horizontal
        buttons.spacing = Theme.Space.xs
        buttons.distribution = .fillEqually
        buttons.addArrangedSubview(answer(.easy, title: CompanionSetupCopy.easy, symbol: "hand.thumbsup"))
        buttons.addArrangedSubview(answer(.hard, title: CompanionSetupCopy.hard, symbol: "hand.thumbsdown"))

        let column = UIStackView(arrangedSubviews: [question, buttons, thanks, tellMore])
        column.axis = .vertical
        column.spacing = Theme.Space.s
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.m),
            column.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.m),
            column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            column.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func answer(_ verdict: SetupVerdict, title: String, symbol: String) -> UIButton {
        var configuration = UIButton.Configuration.gray()
        configuration.title = title
        configuration.image = UIImage(systemName: symbol)
        configuration.imagePadding = 6
        configuration.cornerStyle = .capsule
        configuration.baseForegroundColor = Theme.Color.label
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)
        let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in self?.answered(verdict) })
        button.accessibilityIdentifier = "companionSetup.feedback.\(verdict.rawValue)"
        return button
    }

    /// The answer takes the place of the two buttons, with the way to say more after Hard.
    private func answered(_ verdict: SetupVerdict) {
        Haptics.selection()
        onVerdict?(verdict)
        let change = { [self] in
            buttons.isHidden = true
            thanks.isHidden = false
            tellMore.isHidden = verdict != .hard
        }
        if UIAccessibility.isReduceMotionEnabled {
            change()
        } else {
            UIView.transition(with: self, duration: 0.25, options: .transitionCrossDissolve, animations: change)
        }
        UIAccessibility.post(notification: .layoutChanged, argument: thanks)
    }

    static func plain(_ title: String, symbol: String?) -> UIButton.Configuration {
        var configuration = UIButton.Configuration.plain()
        configuration.title = title
        configuration.image = symbol.flatMap { UIImage(systemName: $0) }
        configuration.imagePadding = 6
        configuration.baseForegroundColor = Theme.Color.accentText
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0)
        return configuration
    }
}
