import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The invitation to a group that watches something on the server now: what it watches, who is there and Join. The whole card joins.
struct HomeInvitationConfiguration: UIContentConfiguration, Hashable {
    var isPressed = false
    let name: String
    let people: [String]

    init(_ group: TogetherGroup) { (name, people) = (group.name, group.people) }

    func makeContentView() -> UIView & UIContentView { HomeInvitationView(self) }

    func updated(for state: UIConfigurationState) -> HomeInvitationConfiguration {
        var updated = self
        updated.isPressed = state.isPressed
        return updated
    }
}

private final class HomeInvitationView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let card = UIView()
    private let nameLabel = UILabel()
    private let peopleLabel = UILabel()

    init(_ configuration: HomeInvitationConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        build()
        apply()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: HomeInvitationView, _: UITraitCollection) in view.colourBorder() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        card.backgroundColor = Theme.Color.veil
        card.layer.cornerRadius = 20
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.liftsOnHover(cornerRadius: 20)
        colourBorder()

        let symbol = UIImageView(image: UIImage(systemName: "person.2.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)))
        symbol.tintColor = Theme.Color.accent
        symbol.setContentHuggingPriority(.required, for: .horizontal)
        symbol.setContentCompressionResistancePriority(.required, for: .horizontal)

        let eyebrow = UILabel()
        eyebrow.attributedText = NSAttributedString(string: TogetherCopy.eyebrow, attributes: [.kern: 1.0])
        eyebrow.font = Theme.Font.scaled(.caption2, 11, .bold, maximum: 16)
        eyebrow.textColor = Theme.Color.labelTertiary
        nameLabel.font = Theme.Font.headline
        nameLabel.textColor = Theme.Color.label
        nameLabel.numberOfLines = 2
        peopleLabel.font = Theme.Font.footnote
        peopleLabel.textColor = Theme.Color.labelSecondary
        peopleLabel.numberOfLines = 2
        for label in [eyebrow, nameLabel, peopleLabel] { label.adjustsFontForContentSizeCategory = true }
        let text = UIStackView(arrangedSubviews: [eyebrow, nameLabel, peopleLabel])
        text.axis = .vertical
        text.spacing = 2

        let join = JoinPill()
        let row = UIStackView(arrangedSubviews: [symbol, text, join])
        row.alignment = .center
        row.spacing = Theme.Space.m
        row.translatesAutoresizingMaskIntoConstraints = false
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        card.addSubview(row)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: Theme.Space.m),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Theme.Space.m),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = TogetherCopy.join
    }

    private func colourBorder() {
        traitCollection.performAsCurrent { card.layer.borderColor = Theme.Color.separator.cgColor }
    }

    private func apply() {
        guard let content = configuration as? HomeInvitationConfiguration else { return }
        card.showsPress(content.isPressed)
        nameLabel.text = content.name
        peopleLabel.text = TogetherCopy.with(content.people)
        accessibilityLabel = [TogetherCopy.title, content.name, TogetherCopy.with(content.people)].joined(separator: ", ")
    }
}

/// Join in the accent colour, which only says what a tap on the card does.
private final class JoinPill: UILabel {
    private static let insets = UIEdgeInsets(top: 7, left: 14, bottom: 7, right: 14)

    init() {
        super.init(frame: .zero)
        text = TogetherCopy.join
        font = Theme.Font.subheadlineSemibold
        adjustsFontForContentSizeCategory = true
        textColor = Theme.Color.onAccent
        backgroundColor = Theme.Color.accent
        clipsToBounds = true
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + Self.insets.left + Self.insets.right, height: size.height + Self.insets.top + Self.insets.bottom)
    }

    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: Self.insets)) }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }
}
