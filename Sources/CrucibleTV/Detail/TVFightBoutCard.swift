import CrucibleCore
import CrucibleDesign
import UIKit

/// One bout of a fight card on a title page: the two fighters in their corners, lifting under the focus like every other
/// card, and Select opens the tale of the tape. The bout that tops the night is wider and carries the nicknames.
final class TVFightBoutCard: TVFocusableSurface {
    static let height: CGFloat = 340

    static func width(headline: Bool) -> CGFloat { headline ? 1100 : 860 }

    private(set) var boutID: String
    private let bout = FightBoutView()
    private var width: NSLayoutConstraint?

    init(_ model: FightCardSheet.Bout) {
        boutID = model.id
        super.init(cornerRadius: Theme.Radius.m)
        bout.backgroundColor = .clear
        bout.isAccessibilityElement = false
        bout.translatesAutoresizingMaskIntoConstraints = false
        contentView.insertSubview(bout, at: 0)
        let width = widthAnchor.constraint(equalToConstant: Self.width(headline: model.isHeadline))
        self.width = width
        NSLayoutConstraint.activate([
            width,
            bout.topAnchor.constraint(equalTo: contentView.topAnchor),
            bout.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            bout.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            bout.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
        show(model)
    }

    func show(_ model: FightCardSheet.Bout) {
        boutID = model.id
        bout.show(model)
        width?.constant = Self.width(headline: model.isHeadline)
        accessibilityLabel = model.spoken
        accessibilityHint = SportsCardFormat.taleOfTheTape
        accessibilityIdentifier = "detail.fightCard.bout.\(model.id)"
    }
}

/// A bout's tale of the tape in a glass panel over the dimmed page, laid out the way a broadcast shows it: a fighter at
/// each side and their measures between them. Menu or Close dismisses it and focus returns to the bout that opened it.
final class TVTaleOfTheTapeViewController: UIViewController {
    private let tape: TaleOfTheTapeView
    private let panel = Glass.effectView(fallback: .regular)
    private lazy var closeButton = TVButton.make(.glass, title: String(localized: "Close", comment: "Button that dismisses the synopsis")) { [weak self] in
        self?.dismiss(animated: TVMotion.animationsEnabled)
    }

    init(bout: FightCardSheet.Bout, note: String?) {
        tape = TaleOfTheTapeView(bout: bout, note: note)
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

        tape.backgroundColor = .clear
        tape.accessibilityIdentifier = "detail.fightCard.tape"
        closeButton.accessibilityIdentifier = "detail.fightCard.tape.close"
        let stack = UIStackView(arrangedSubviews: [tape, closeButton])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = Theme.Space.m
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView.addSubview(stack)
        let inset = Theme.Space.l
        NSLayoutConstraint.activate([
            panel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            panel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            panel.heightAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.heightAnchor),
            stack.topAnchor.constraint(equalTo: panel.contentView.topAnchor, constant: inset),
            stack.bottomAnchor.constraint(equalTo: panel.contentView.bottomAnchor, constant: -inset),
            stack.leadingAnchor.constraint(equalTo: panel.contentView.leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: panel.contentView.trailingAnchor, constant: -inset),
        ])
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [closeButton] }
}
