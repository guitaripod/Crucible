import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The invitation to set up Crucible Server as a card on Home or a title page: what it would add right there, the
/// things it adds as chips, Set Up, and Not Now. It wears the warm card the app's other invitations wear, inset like
/// the other full-width rows of a page, and Set Up opens the guided setup.
struct ServerInviteCardConfiguration: UIContentConfiguration {
    var invite: ServerInvite
    var onSetUp: () -> Void = {}
    var onNotNow: () -> Void = {}

    func makeContentView() -> UIView & UIContentView { ServerInviteCardContentView(configuration: self) }
    func updated(for state: UIConfigurationState) -> ServerInviteCardConfiguration { self }
}

final class ServerInviteCardContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let card = UIView()
    private let gradient = CAGradientLayer()
    private let sheen = CAGradientLayer()
    private let tile = UIView()
    private let symbol = UIImageView(image: UIImage(systemName: "server.rack"))
    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let chips = UIStackView()
    private let setUpButton = UIButton(configuration: .filled())
    private let notNowButton = UIButton(configuration: .plain())
    private let buttons = UIStackView()
    private var shownBenefits: [ServerInvite.Benefit] = []

    init(configuration: ServerInviteCardConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        card.layer.cornerRadius = Theme.Radius.m + 4
        card.layer.cornerCurve = .continuous
        card.layer.masksToBounds = true
        gradient.colors = [Theme.Color.emberTop, Theme.Color.emberMid, Theme.Color.emberBottom].map(\.cgColor)
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        card.layer.insertSublayer(gradient, at: 0)
        sheen.type = .radial
        sheen.colors = [UIColor.white.withAlphaComponent(0.16).cgColor, UIColor.white.withAlphaComponent(0).cgColor]
        sheen.startPoint = CGPoint(x: 1, y: 0)
        sheen.endPoint = CGPoint(x: 0.25, y: 1.1)
        card.layer.insertSublayer(sheen, above: gradient)
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m),
        ])
        installContent()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func layoutSubviews() {
        super.layoutSubviews()
        gradient.frame = card.bounds
        sheen.frame = card.bounds
    }

    private func installContent() {
        tile.backgroundColor = UIColor.white.withAlphaComponent(0.16)
        tile.layer.cornerRadius = 12
        tile.layer.cornerCurve = .continuous
        tile.translatesAutoresizingMaskIntoConstraints = false
        symbol.tintColor = Theme.Color.emberEyebrow
        symbol.contentMode = .scaleAspectFit
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
        symbol.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(symbol)

        titleLabel.font = Theme.Font.title3
        titleLabel.textColor = Theme.Color.onArt
        titleLabel.accessibilityTraits = .header
        messageLabel.font = Theme.Font.subheadline
        messageLabel.textColor = Theme.Color.onArtSecondary
        for label in [titleLabel, messageLabel] {
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
        }

        chips.axis = .vertical
        chips.alignment = .leading
        chips.spacing = Theme.Space.xs

        setUpButton.accessibilityIdentifier = "serverInvite.setUp"
        setUpButton.isPointerInteractionEnabled = true
        setUpButton.addAction(UIAction { [weak self] _ in self?.setUpTapped() }, for: .primaryActionTriggered)
        notNowButton.accessibilityIdentifier = "serverInvite.notNow"
        notNowButton.isPointerInteractionEnabled = true
        notNowButton.addAction(UIAction { [weak self] _ in self?.notNowTapped() }, for: .primaryActionTriggered)

        let heading = UIStackView(arrangedSubviews: [tile, titleLabel])
        heading.spacing = Theme.Space.s
        heading.alignment = .center
        buttons.addArrangedSubview(setUpButton)
        buttons.addArrangedSubview(notNowButton)
        buttons.spacing = Theme.Space.xs
        for button in [setUpButton, notNowButton] {
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        stackForTextSize()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: ServerInviteCardContentView, _: UITraitCollection) in
            view.stackForTextSize()
            view.shownBenefits = []
            view.apply()
        }
        let stack = UIStackView(arrangedSubviews: [heading, messageLabel, chips, buttons])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = Theme.Space.s
        stack.setCustomSpacing(Theme.Space.m, after: chips)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        let inset = Theme.Space.m + 2
        NSLayoutConstraint.activate([
            tile.widthAnchor.constraint(equalToConstant: 40),
            tile.heightAnchor.constraint(equalToConstant: 40),
            symbol.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            symbol.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: inset),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -inset),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -inset),
        ])
    }

    private func apply() {
        guard let config = configuration as? ServerInviteCardConfiguration else { return }
        accessibilityIdentifier = "serverInvite.\(config.invite.place.rawValue)"
        titleLabel.text = config.invite.title
        messageLabel.text = config.invite.message
        showChips(config.invite.benefits)

        var setUp = UIButton.Configuration.filled()
        setUp.title = config.invite.action
        setUp.baseBackgroundColor = Theme.Color.emberEyebrow
        setUp.baseForegroundColor = Theme.Color.onAccent
        setUp.cornerStyle = .capsule
        setUp.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 22, bottom: 10, trailing: 22)
        setUp.titleTextAttributesTransformer = Self.font(Theme.Font.subheadlineSemibold)
        setUpButton.configuration = setUp
        setUpButton.accessibilityLabel = ServerCardCopy.setUp

        var notNow = UIButton.Configuration.plain()
        notNow.title = TraktInvite.notNow
        notNow.baseForegroundColor = Theme.Color.onArtSecondary
        notNow.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12)
        notNow.titleTextAttributesTransformer = Self.font(Theme.Font.subheadline)
        notNowButton.configuration = notNow
    }

    /// The benefits as chips, two to a line, or one to a line at the accessibility text sizes.
    private func showChips(_ benefits: [ServerInvite.Benefit]) {
        guard benefits != shownBenefits else { return }
        shownBenefits = benefits
        chips.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let perLine = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 1 : 2
        for start in stride(from: 0, to: benefits.count, by: perLine) {
            let line = UIStackView(arrangedSubviews: benefits[start..<min(start + perLine, benefits.count)].map(Self.chip))
            line.spacing = Theme.Space.xs
            chips.addArrangedSubview(line)
        }
    }

    private static func chip(_ benefit: ServerInvite.Benefit) -> UIView {
        let symbol = UIImageView(image: UIImage(systemName: benefit.symbol))
        symbol.tintColor = Theme.Color.emberEyebrow
        symbol.contentMode = .scaleAspectFit
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(font: Theme.Font.caption1, scale: .medium)
        symbol.setContentHuggingPriority(.required, for: .horizontal)
        let label = UILabel()
        label.font = Theme.Font.caption1
        label.textColor = Theme.Color.onArt
        label.text = benefit.title
        label.adjustsFontForContentSizeCategory = true
        let row = UIStackView(arrangedSubviews: [symbol, label])
        row.spacing = 6
        row.alignment = .center
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 12)
        let well = CapsuleWell()
        well.backgroundColor = UIColor.white.withAlphaComponent(0.13)
        row.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: well.topAnchor),
            row.bottomAnchor.constraint(equalTo: well.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: well.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: well.trailingAnchor),
        ])
        well.isAccessibilityElement = true
        well.accessibilityLabel = benefit.title
        return well
    }

    /// Puts Not Now under Set Up at the accessibility text sizes, where the two no longer fit side by side.
    private func stackForTextSize() {
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        buttons.axis = large ? .vertical : .horizontal
        buttons.alignment = large ? .leading : .center
    }

    private static func font(_ font: UIFont) -> UIConfigurationTextAttributesTransformer {
        UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = font
            return outgoing
        }
    }

    private func setUpTapped() {
        Haptics.light()
        (configuration as? ServerInviteCardConfiguration)?.onSetUp()
    }

    private func notNowTapped() {
        Haptics.selection()
        (configuration as? ServerInviteCardConfiguration)?.onNotNow()
    }
}

extension ServerInviteCardConfiguration {
    /// The card as a page shows it: Set Up opens the guided setup on the page's own stack, and Not Now puts the card
    /// of this place away for good and tells the page, which then drops it.
    @MainActor
    static func standard(_ invite: ServerInvite, from host: UIViewController, putAway: @escaping @MainActor () -> Void) -> ServerInviteCardConfiguration {
        var configuration = ServerInviteCardConfiguration(invite: invite)
        configuration.onSetUp = { [weak host] in
            host?.navigationController?.pushViewController(CompanionViewController.invited(), animated: true)
        }
        configuration.onNotNow = {
            ServerInviteLedger.shared.dismiss(invite.place)
            putAway()
        }
        return configuration
    }
}

/// Tells a page when Crucible Server is paired or unpaired, so its invitation leaves and what the server adds arrives.
@MainActor
final class CompanionWatch {
    nonisolated(unsafe) private var observer: (any NSObjectProtocol)?

    init(_ changed: @escaping @MainActor () -> Void) {
        observer = NotificationCenter.default.addObserver(forName: .companionChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { changed() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}

/// A view that stays a capsule at any height.
private final class CapsuleWell: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        layer.cornerCurve = .continuous
    }
}
