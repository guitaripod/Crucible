import CrucibleCore
import CrucibleDesign
import UIKit

/// An invitation on a title page: a mark, what accepting adds to this title, what it adds in a few words as chips, the
/// button that accepts and Not Now. The panel itself never takes focus; its two buttons do.
final class TVInvitePanel: UIView {
    /// What the panel wears: the surface of a page's other panels, or the warm card the app's own invitations wear.
    enum Look {
        case plain
        case ember
    }

    /// One thing accepting adds, as a symbol and two or three words.
    struct Chip: Hashable {
        var symbol: String
        var title: String
    }

    static let artSide: CGFloat = 88
    private static let messageWidth: CGFloat = 1100

    private let look: Look
    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let chipRow = UIStackView()
    private let text = UIStackView()
    private var shownChips: [Chip] = []
    private let primaryButton: UIButton
    private let notNowButton: UIButton
    /// Catches focus coming down onto the panel anywhere along its width and hands it to the button that accepts, which is what the
    /// panel is for; it steps aside while the focus is inside, so Up from a button still leaves the panel.
    private let entryGuide = UIFocusGuide()

    /// `identifier` names the panel to tests, and its buttons as `identifier.primaryID` and `identifier.notNow`.
    init(
        look: Look,
        art: UIView,
        identifier: String,
        primaryID: String,
        symbol: String? = nil,
        onPrimary: @escaping @MainActor () -> Void,
        onNotNow: @escaping @MainActor () -> Void
    ) {
        self.look = look
        primaryButton = TVButton.make(.primary, title: nil, symbol: symbol, action: onPrimary)
        notNowButton = TVButton.make(.glass, title: TraktInvite.notNow, action: onNotNow)
        super.init(frame: .zero)
        accessibilityIdentifier = identifier
        titleLabel.accessibilityIdentifier = "\(identifier).title"
        primaryButton.accessibilityIdentifier = "\(identifier).\(primaryID)"
        notNowButton.accessibilityIdentifier = "\(identifier).notNow"
        build(art: art)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFocused: Bool { false }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { [primaryButton] }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        entryGuide.isEnabled = !(context.nextFocusedView?.isDescendant(of: self) ?? false)
    }

    /// Shows the invitation's words and its button in place, so a refresh never takes the focus off a focused button.
    func apply(title: String, message: String, action: String, chips: [Chip] = []) {
        titleLabel.text = title
        messageLabel.text = message
        primaryButton.configuration?.title = action
        primaryButton.accessibilityLabel = action
        guard chips != shownChips else { return }
        shownChips = chips
        chipRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
        chips.map(Self.chip).forEach(chipRow.addArrangedSubview)
        chipRow.isHidden = chips.isEmpty
        text.setCustomSpacing(chips.isEmpty ? Theme.Space.l : Theme.Space.s, after: messageLabel)
    }

    /// A mark for a panel that has no brand's own: `symbol` on a soft tile, in the ember card's highlight colour.
    static func tile(symbol: String) -> UIView {
        let image = UIImageView(image: UIImage(systemName: symbol))
        image.tintColor = Theme.Color.emberEyebrow
        image.contentMode = .scaleAspectFit
        image.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 40, weight: .semibold)
        image.translatesAutoresizingMaskIntoConstraints = false
        let tile = UIView()
        tile.backgroundColor = UIColor.white.withAlphaComponent(0.16)
        tile.layer.cornerRadius = Theme.Radius.m
        tile.layer.cornerCurve = .continuous
        tile.addSubview(image)
        NSLayoutConstraint.activate([
            image.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            image.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
        ])
        return tile
    }

    private static func chip(_ chip: Chip) -> UIView {
        let symbol = UIImageView(image: UIImage(systemName: chip.symbol))
        symbol.tintColor = Theme.Color.emberEyebrow
        symbol.contentMode = .scaleAspectFit
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: Theme.Font.caption1, scale: .medium)
        symbol.setContentHuggingPriority(.required, for: .horizontal)
        let label = UILabel()
        label.font = Theme.Font.caption1
        label.textColor = Theme.Color.onArt
        label.text = chip.title
        let row = UIStackView(arrangedSubviews: [symbol, label])
        row.spacing = Theme.Space.xs
        row.alignment = .center
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 10, leading: 20, bottom: 10, trailing: 24)
        row.backgroundColor = UIColor.white.withAlphaComponent(0.13)
        row.layer.cornerRadius = 24
        row.layer.cornerCurve = .continuous
        return row
    }

    private func build(art: UIView) {
        art.isAccessibilityElement = false
        art.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = Theme.Font.title3
        titleLabel.textColor = look == .ember ? Theme.Color.onArt : Theme.Color.label
        titleLabel.numberOfLines = 0
        messageLabel.font = Theme.Font.body
        messageLabel.textColor = look == .ember ? Theme.Color.onArtSecondary : Theme.Color.labelSecondary
        messageLabel.numberOfLines = 0
        chipRow.axis = .horizontal
        chipRow.spacing = Theme.Space.xs
        chipRow.isHidden = true

        let buttons = UIStackView(arrangedSubviews: [primaryButton, notNowButton])
        buttons.axis = .horizontal
        buttons.spacing = Theme.Space.m

        [titleLabel, messageLabel, chipRow, buttons].forEach(text.addArrangedSubview)
        text.axis = .vertical
        text.alignment = .leading
        text.spacing = Theme.Space.xs
        text.setCustomSpacing(Theme.Space.l, after: messageLabel)
        text.setCustomSpacing(Theme.Space.l, after: chipRow)

        let row = UIStackView(arrangedSubviews: [art, text])
        row.axis = .horizontal
        row.alignment = .top
        row.spacing = Theme.Space.l
        row.translatesAutoresizingMaskIntoConstraints = false

        let panel = backdrop()
        panel.layer.cornerRadius = Theme.Radius.l
        panel.layer.cornerCurve = .continuous
        panel.clipsToBounds = true
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(row)
        addSubview(panel)
        entryGuide.preferredFocusEnvironments = [primaryButton]
        panel.addLayoutGuide(entryGuide)
        NSLayoutConstraint.activate([
            art.widthAnchor.constraint(equalToConstant: Self.artSide),
            art.heightAnchor.constraint(equalToConstant: Self.artSide),
            messageLabel.widthAnchor.constraint(lessThanOrEqualToConstant: Self.messageWidth),
            row.topAnchor.constraint(equalTo: panel.topAnchor, constant: Theme.Space.l),
            row.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -Theme.Space.l),
            row.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: Theme.Space.l),
            row.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -Theme.Space.l),
            panel.topAnchor.constraint(equalTo: topAnchor),
            panel.bottomAnchor.constraint(equalTo: bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: leadingAnchor),
            panel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            entryGuide.topAnchor.constraint(equalTo: panel.topAnchor),
            entryGuide.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -Theme.Space.xs),
            entryGuide.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            entryGuide.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
        ])
    }

    /// What the words sit on: the page's own surface, or the ember gradient from its dark corner to its bright one.
    private func backdrop() -> UIView {
        switch look {
        case .plain:
            let panel = UIView()
            panel.backgroundColor = Theme.Color.surface.withAlphaComponent(0.72)
            return panel
        case .ember:
            let panel = TVGradientView()
            panel.isUserInteractionEnabled = true
            panel.setColors([Theme.Color.emberTop, Theme.Color.emberMid, Theme.Color.emberBottom], from: CGPoint(x: 0, y: 0), to: CGPoint(x: 1, y: 1))
            return panel
        }
    }
}
