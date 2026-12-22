import CrucibleCore
import CrucibleDesign
import UIKit

/// Rates one title on Apple TV, in a glass panel over the dimmed screen: ten half-star steps that Swipe moves along and Select commits,
/// and Clear Rating for a title that has one. Menu closes it without a change.
@MainActor
final class TVRatingViewController: UIViewController {
    private let titleText: String
    private let initial: UserRating?
    private let onSet: (UserRating?) -> Void
    private let panel = Glass.effectView(fallback: .regular)
    private let valueLabel = UILabel()
    private let stars = TVStarRow()
    private lazy var clearButton = TVButton.make(.glass, title: UserRatingCopy.clear, symbol: "star.slash") { [weak self] in
        self?.clear()
    }

    init(title: String, rating: UserRating?, onSet: @escaping (UserRating?) -> Void) {
        titleText = title
        initial = rating
        self.onSet = onSet
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.Color.canvas.withAlphaComponent(0.72)

        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.layer.cornerRadius = Theme.Radius.l
        panel.layer.cornerCurve = .continuous
        panel.clipsToBounds = true
        view.addSubview(panel)

        let heading = UILabel()
        heading.font = Theme.Font.title3
        heading.textColor = Theme.Color.label
        heading.text = titleText
        heading.textAlignment = .center
        heading.numberOfLines = 2
        heading.accessibilityTraits = .header

        valueLabel.font = Theme.Font.title2
        valueLabel.textColor = Theme.Color.label
        valueLabel.textAlignment = .center
        valueLabel.accessibilityIdentifier = "rating.value"

        let hint = UILabel()
        hint.font = Theme.Font.callout
        hint.textColor = Theme.Color.labelSecondary
        hint.textAlignment = .center
        hint.text = UserRatingCopy.tvHint

        stars.show(initial)
        stars.onPick = { [weak self] rating in self?.commit(rating) }
        stars.onPreview = { [weak self] rating in self?.preview(rating) }
        clearButton.isHidden = initial == nil
        clearButton.accessibilityIdentifier = "rating.clear"

        let stack = UIStackView(arrangedSubviews: [heading, stars, valueLabel, hint, clearButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = Theme.Space.m
        stack.setCustomSpacing(Theme.Space.l, after: heading)
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView.addSubview(stack)

        let inset = Theme.Space.xl
        NSLayoutConstraint.activate([
            panel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            panel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            panel.widthAnchor.constraint(equalToConstant: 1000),
            stack.topAnchor.constraint(equalTo: panel.contentView.topAnchor, constant: inset),
            stack.bottomAnchor.constraint(equalTo: panel.contentView.bottomAnchor, constant: -inset),
            stack.leadingAnchor.constraint(equalTo: panel.contentView.leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: panel.contentView.trailingAnchor, constant: -inset),
        ])
        preview(initial)
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [stars] }

    /// The step under the focus in numbers, or the title's own rating while the focus is on Clear Rating.
    private func preview(_ rating: UserRating?) {
        valueLabel.text = (rating ?? initial).map { "\($0.text) / \(UserRating.maxStars)" } ?? " "
    }

    private func commit(_ rating: UserRating) {
        onSet(rating)
        dismiss(animated: TVMotion.animationsEnabled)
    }

    private func clear() {
        onSet(nil)
        dismiss(animated: TVMotion.animationsEnabled)
    }
}
