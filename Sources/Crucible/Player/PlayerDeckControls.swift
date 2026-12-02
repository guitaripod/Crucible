import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// A control on the player's deck: a glass capsule or circle with a symbol and, when there is room, a word.
@MainActor
class DeckButton: UIView {
    enum Shape {
        case circle
        case capsule
    }

    let button = UIButton(configuration: .plain())
    var onTap: (() -> Void)?

    private let glass = Glass.effectView(fallback: .systemThinMaterialDark, interactive: true)
    private let fill = UIView()
    private let shape: Shape

    init(shape: Shape) {
        self.shape = shape
        super.init(frame: .zero)
        glass.isUserInteractionEnabled = false
        glass.clipsToBounds = true
        fill.isUserInteractionEnabled = false
        fill.isHidden = true
        fill.backgroundColor = Theme.Color.accent
        addSubview(fill)
        addSubview(glass)
        var configuration = UIButton.Configuration.plain()
        configuration.baseForegroundColor = Theme.Color.onArt
        configuration.imagePadding = 7
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)
        button.configuration = configuration
        button.addAction(UIAction { [weak self] _ in self?.onTap?() }, for: .primaryActionTriggered)
        addSubview(button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The size the inner button asks for, which is what a row of controls lays out from.
    override var intrinsicContentSize: CGSize {
        let content = button.intrinsicContentSize
        return CGSize(width: content.width, height: max(content.height, 44))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        fill.frame = bounds
        fill.layer.cornerRadius = bounds.height / 2
        fill.layer.cornerCurve = .continuous
        button.frame = bounds
        applyCorner()
    }

    private func applyCorner() {
        let radius = shape == .circle ? bounds.height / 2 : min(bounds.height / 2, 26)
        if #available(iOS 26.0, *) {
            glass.cornerConfiguration = .capsule()
        } else {
            glass.layer.cornerRadius = radius
            glass.layer.cornerCurve = .continuous
        }
        button.layer.cornerRadius = radius
        button.layer.cornerCurve = .continuous
    }

    /// The symbol the control shows, the word beside it, and whether it is the deck's primary action.
    func show(symbol: String, text: String? = nil, prominent: Bool = false) {
        var configuration = button.configuration ?? .plain()
        configuration.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: prominent ? 28 : 18, weight: .semibold))
        configuration.title = text
        configuration.baseForegroundColor = prominent ? Theme.Color.onAccent : Theme.Color.onArt
        button.configuration = configuration
        fill.isHidden = !prominent
        glass.isHidden = prominent
        setNeedsLayout()
    }

    /// What VoiceOver says, which is also what a person reading the deck sees when the word does not fit.
    var label: String? {
        get { button.accessibilityLabel }
        set { button.accessibilityLabel = newValue }
    }

    var identifier: String? {
        get { button.accessibilityIdentifier }
        set { button.accessibilityIdentifier = newValue }
    }

    /// What VoiceOver adds after the label, saying what the control will do.
    var hint: String? {
        get { button.accessibilityHint }
        set { button.accessibilityHint = newValue }
    }

    /// Whether the control carries a menu of its own, opened by a press.
    var menu: UIMenu? {
        get { button.menu }
        set {
            button.menu = newValue
            button.showsMenuAsPrimaryAction = newValue != nil
        }
    }
}

/// A control in the deck's second row: the symbol of one setting, with its name or its value when the row is wide
/// enough to carry a word.
@MainActor
final class DeckChip: DeckButton {
    let control: PlayerDeckControl
    private var value: String?

    init(_ control: PlayerDeckControl) {
        self.control = control
        super.init(shape: .capsule)
        show(symbol: control.symbol, text: control.shortTitle)
        label = control.title
        identifier = "player.deck.\(control.rawValue)"
        button.titleLabel?.lineBreakMode = .byTruncatingTail
        button.titleLabel?.font = Theme.Font.footnoteSemibold
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.85
        var configuration = button.configuration ?? .plain()
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
        button.configuration = configuration
    }

    /// The word the chip carries when it is wide: its own name, or the value it is set to.
    var showsText = true {
        didSet {
            guard showsText != oldValue else { return }
            applyTitle()
        }
    }

    func show(symbol: String) {
        var configuration = button.configuration ?? .plain()
        configuration.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
        button.configuration = configuration
    }

    func show(value text: String?) {
        value = text
        applyTitle()
    }

    /// How wide the chip's word is drawn, so the deck can tell whether a slot holds it before it draws one.
    var labelWidth: CGFloat {
        let text = (value ?? control.shortTitle) as NSString
        return text.size(withAttributes: [.font: Theme.Font.footnoteSemibold]).width.rounded(.up)
    }

    private func applyTitle() {
        var configuration = button.configuration ?? .plain()
        configuration.title = showsText ? value ?? control.shortTitle : value
        button.configuration = configuration
    }
}
