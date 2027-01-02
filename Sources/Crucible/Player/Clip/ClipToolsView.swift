import CrucibleCore
import CrucibleDesign
import CrucibleMedia
@preconcurrency import UIKit

/// What can be done to a clip besides cutting it, one tab at a time: its format, its look, its motion and the words on it.
@MainActor
final class ClipToolsView: UIView, UITextFieldDelegate {
    enum Tab: Int, CaseIterable {
        case shape
        case look
        case motion
        case text

        var title: String {
            switch self {
            case .shape: ClipStudioCopy.shape
            case .look: ClipStudioCopy.look
            case .motion: ClipStudioCopy.motion
            case .text: ClipStudioCopy.text
            }
        }

        var symbol: String {
            switch self {
            case .shape: "aspectratio"
            case .look: "camera.filters"
            case .motion: "speedometer"
            case .text: "textformat"
            }
        }

        var identifier: String {
            switch self {
            case .shape: "clip.tab.shape"
            case .look: "clip.tab.look"
            case .motion: "clip.tab.motion"
            case .text: "clip.tab.text"
            }
        }
    }

    var onEdit: ((_ edit: (inout ClipRecipe) -> Void) -> Void)?

    private let offersSubtitles: Bool
    private let tabs = UIStackView()
    private let scroll = UIScrollView()
    private let row = UIStackView()
    private let field = UITextField()
    private var tabButtons: [UIButton] = []
    private var choices: [ClipChoiceButton] = []
    private var looks: [ClipLook: ClipLookButton] = [:]
    private(set) var tab = Tab.look
    private var recipe = ClipRecipe()

    init(offersSubtitles: Bool) {
        self.offersSubtitles = offersSubtitles
        super.init(frame: .zero)
        buildTabs()
        buildRow()
        buildField()
        show(tab: .look, animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildTabs() {
        tabs.axis = .horizontal
        tabs.distribution = .fillEqually
        tabs.spacing = Theme.Space.xxs
        tabButtons = Tab.allCases.map { tab in
            let button = UIButton(configuration: .plain())
            button.isPointerInteractionEnabled = true
            button.accessibilityIdentifier = tab.identifier
            button.addAction(UIAction { [weak self] _ in
                guard let self, self.tab != tab else { return }
                Haptics.selection()
                show(tab: tab, animated: true)
            }, for: .primaryActionTriggered)
            tabs.addArrangedSubview(button)
            return button
        }
    }

    private func buildRow() {
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.xs
        row.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = false
        scroll.clipsToBounds = false
        scroll.addSubview(row)
        let column = UIStackView(arrangedSubviews: [tabs, scroll])
        column.axis = .vertical
        column.spacing = Theme.Space.xs
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            tabs.heightAnchor.constraint(equalToConstant: 44),
            scroll.heightAnchor.constraint(equalToConstant: 84),
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            row.widthAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor).withPriority(.defaultLow),
        ])
    }

    private func buildField() {
        field.delegate = self
        field.font = Theme.Font.scaled(.callout, 16, .semibold, maximum: 22)
        field.textColor = Theme.Color.label
        field.tintColor = Theme.Color.accent
        field.attributedPlaceholder = NSAttributedString(string: ClipStudioCopy.words, attributes: [.foregroundColor: Theme.Color.labelTertiary])
        field.returnKeyType = .done
        field.clearButtonMode = .whileEditing
        field.backgroundColor = Theme.Color.surfaceRaised
        field.layer.cornerRadius = 20
        field.layer.cornerCurve = .continuous
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 1))
        field.leftViewMode = .always
        field.rightView = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 1))
        field.rightViewMode = .unlessEditing
        field.accessibilityIdentifier = "clip.words"
        field.addAction(UIAction { [weak self] _ in
            guard let self, field.markedTextRange == nil else { return }
            let words = field.text ?? ""
            onEdit? { $0.words = words }
        }, for: .editingChanged)
        NSLayoutConstraint.activate([
            field.heightAnchor.constraint(equalToConstant: 44),
            field.widthAnchor.constraint(greaterThanOrEqualToConstant: 230),
        ])
    }

    // MARK: - Tabs

    func show(tab: Tab, animated: Bool) {
        self.tab = tab
        for (index, button) in tabButtons.enumerated() {
            let (own, isSelected) = (Tab.allCases[index], index == tab.rawValue)
            var configuration = UIButton.Configuration.plain()
            configuration.image = UIImage(systemName: own.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
            configuration.title = own.title
            configuration.imagePlacement = .top
            configuration.imagePadding = 3
            configuration.contentInsets = .zero
            configuration.titleLineBreakMode = .byTruncatingTail
            configuration.baseForegroundColor = isSelected ? Theme.Color.accent : Theme.Color.labelSecondary
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var outgoing = incoming
                outgoing.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
                return outgoing
            }
            button.configuration = configuration
            button.accessibilityTraits = isSelected ? [.button, .selected] : .button
        }
        if tab != .text { field.resignFirstResponder() }
        fill()
        scroll.setContentOffset(.zero, animated: false)
        guard animated, !UIAccessibility.isReduceMotionEnabled else { return }
        row.alpha = 0
        row.transform = CGAffineTransform(translationX: 0, y: 6)
        UIView.animate(withDuration: 0.22) { [row] in
            row.alpha = 1
            row.transform = .identity
        }
    }

    private func fill() {
        row.arrangedSubviews.forEach { $0.removeFromSuperview() }
        choices = []
        switch tab {
        case .shape:
            for shape in ClipShape.allCases {
                add(ClipStudioCopy.name(of: shape), symbol: shape.symbol, id: "clip.shape.\(shape.rawValue)", isOn: { $0.shape == shape }) { $0.shape = shape }
            }
            add(ClipStudioCopy.fits, symbol: "rectangle.center.inset.filled", id: "clip.fits", isOn: { !$0.fills && $0.shape != .original }, isShown: { $0.shape != .original }) { $0.fills.toggle() }
        case .look:
            for look in ClipLook.allCases { row.addArrangedSubview(button(for: look)) }
        case .motion:
            for speed in ClipSpeed.allCases {
                add(speed.label, symbol: nil, id: "clip.speed.\(speed.rawValue)", isOn: { $0.speed == speed }) { $0.speed = speed }
            }
            add(ClipStudioCopy.zooms, symbol: "plus.magnifyingglass", id: "clip.zoom", isOn: { $0.zooms }) { $0.zooms.toggle() }
        case .text:
            if offersSubtitles {
                add(ClipStudioCopy.subtitles, symbol: "captions.bubble", id: "clip.subtitles", isOn: { $0.showsSubtitles }) { $0.showsSubtitles.toggle() }
            }
            add(ClipStudioCopy.title, symbol: "text.below.photo", id: "clip.title", isOn: { $0.showsTitle }) { $0.showsTitle.toggle() }
            row.addArrangedSubview(field)
        }
        let space = UIView()
        space.setContentHuggingPriority(.init(1), for: .horizontal)
        row.addArrangedSubview(space)
        refresh()
    }

    private func add(_ title: String, symbol: String?, id: String, isOn: @escaping (ClipRecipe) -> Bool, isShown: @escaping (ClipRecipe) -> Bool = { _ in true },
                     edit: @escaping (inout ClipRecipe) -> Void) {
        let button = ClipChoiceButton(title: title, symbol: symbol, isOn: isOn, isShown: isShown)
        button.accessibilityIdentifier = id
        button.addAction(UIAction { [weak self] _ in
            Haptics.selection()
            self?.onEdit?(edit)
        }, for: .primaryActionTriggered)
        choices.append(button)
        row.addArrangedSubview(button)
    }

    private func button(for look: ClipLook) -> ClipLookButton {
        if let button = looks[look] { return button }
        let button = ClipLookButton(name: ClipStudioCopy.name(of: look))
        button.accessibilityIdentifier = "clip.look.\(look.rawValue)"
        button.addAction(UIAction { [weak self] _ in
            Haptics.selection()
            self?.onEdit? { $0.look = look }
        }, for: .primaryActionTriggered)
        looks[look] = button
        return button
    }

    // MARK: - State

    func show(_ recipe: ClipRecipe) {
        self.recipe = recipe
        refresh()
    }

    private func refresh() {
        choices.forEach { $0.show(recipe) }
        for (look, button) in looks {
            let isChosen = recipe.look == look
            if isChosen, !button.isSelected, button.window != nil { scroll.scrollRectToVisible(button.convert(button.bounds.insetBy(dx: -40, dy: 0), to: scroll), animated: true) }
            button.isSelected = isChosen
        }
    }

    func show(samples: [ClipLook: CGImage]) {
        for look in ClipLook.allCases { button(for: look).show(sample: samples[look]) }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String) -> Bool {
        let length = ((textField.text ?? "") as NSString).replacingCharacters(in: range, with: string).count
        return length <= ClipRecipe.longestWords || string.isEmpty || textField.markedTextRange != nil
    }
}

private extension NSLayoutConstraint {
    func withPriority(_ priority: UILayoutPriority) -> NSLayoutConstraint {
        self.priority = priority
        return self
    }
}

private extension ClipShape {
    var symbol: String {
        switch self {
        case .original: "rectangle"
        case .tall: "rectangle.portrait"
        case .square: "square"
        }
    }
}

/// A choice about the clip that lights up while it holds.
@MainActor
private final class ClipChoiceButton: UIButton {
    private let isOn: (ClipRecipe) -> Bool
    private let isShown: (ClipRecipe) -> Bool

    init(title: String, symbol: String?, isOn: @escaping (ClipRecipe) -> Bool, isShown: @escaping (ClipRecipe) -> Bool) {
        self.isOn = isOn
        self.isShown = isShown
        super.init(frame: .zero)
        var configuration = UIButton.Configuration.filled()
        configuration.title = title
        configuration.image = symbol.flatMap { UIImage(systemName: $0, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)) }
        configuration.imagePadding = 7
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 16)
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.scaled(.subheadline, 15, .semibold, maximum: 20)
            return outgoing
        }
        self.configuration = configuration
        configurationUpdateHandler = { button in
            button.configuration?.baseBackgroundColor = button.isSelected ? Theme.Color.accent : Theme.Color.surfaceRaised
            button.configuration?.baseForegroundColor = button.isSelected ? Theme.Color.onAccent : Theme.Color.label
        }
        isPointerInteractionEnabled = true
        setContentCompressionResistancePriority(.required, for: .horizontal)
        heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ recipe: ClipRecipe) {
        isSelected = isOn(recipe)
        isHidden = !isShown(recipe)
    }
}

/// A look, shown on the clip's own first frame.
@MainActor
private final class ClipLookButton: UIButton {
    private let picture = UIImageView()
    private let name = UILabel()

    init(name text: String) {
        super.init(frame: .zero)
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.backgroundColor = Theme.Color.surfaceRaised
        picture.layer.cornerRadius = 12
        picture.layer.cornerCurve = .continuous
        picture.layer.borderColor = UIColor(hex: 0xFF9F0A).cgColor
        name.text = text
        name.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        name.textAlignment = .center
        name.adjustsFontSizeToFitWidth = true
        name.minimumScaleFactor = 0.75
        let column = UIStackView(arrangedSubviews: [picture, name])
        column.axis = .vertical
        column.spacing = 5
        column.isUserInteractionEnabled = false
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(equalTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            picture.widthAnchor.constraint(equalToConstant: 60),
            picture.heightAnchor.constraint(equalToConstant: 60),
        ])
        isAccessibilityElement = true
        accessibilityLabel = text
        isPointerInteractionEnabled = true
        mark()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isSelected: Bool { didSet { mark() } }

    override var isHighlighted: Bool {
        didSet { UIView.animate(withDuration: 0.15) { [self] in alpha = isHighlighted ? 0.6 : 1 } }
    }

    private func mark() {
        picture.layer.borderWidth = isSelected ? 3 : 0
        name.textColor = isSelected ? Theme.Color.accent : Theme.Color.labelSecondary
        accessibilityTraits = isSelected ? [.button, .selected] : .button
    }

    func show(sample: CGImage?) {
        guard let sample else { return }
        picture.image = UIImage(cgImage: sample)
    }
}
