import CrucibleDesign
import UIKit

/// Grouped-list row: a 32pt neutral icon well, title with optional badge and subtitle, and an optional
/// value. The value is never cut short: it sits at the trailing edge while it fits there beside a one-line
/// title, and moves under the title and subtitle when it would not or the text is extra large.
/// When `menu` is set the whole row is a menu button.
struct IconRowContentConfiguration: UIContentConfiguration {
    struct Toggle {
        var isOn: Bool
        var isEnabled = true
        var onChange: (Bool) -> Void
    }

    var symbol: String
    /// The symbol's colour, when it carries meaning such as a step that is done.
    var symbolColor: UIColor?
    /// The colour of the icon tile, Apple Settings style. Left nil, the row picks a colour for the
    /// symbol from ``SettingsIconStyle``; a semantic `symbolColor` keeps the tile neutral.
    var iconTint: UIColor?
    /// A service's official mark in place of the symbol, filling the icon well.
    var brand: BrandMark?
    var title: String
    var subtitle: String?
    var subtitleLines = 0
    /// The full explanation read after the row for VoiceOver when the visible subtitle is a short version.
    var hint: String?
    var badge: String?
    var value: String?
    /// The value sits under the text whatever its length, for a list of rows whose values would otherwise land in both places.
    var keepsValueUnderText = false
    var menu: UIMenu?
    var toggle: Toggle?
    var exposesToAccessibility = true
    /// The row opens a screen or runs an action, so VoiceOver calls it a button.
    var isActionable = false

    func makeContentView() -> UIView & UIContentView {
        IconRowContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> IconRowContentConfiguration {
        self
    }
}

final class IconRowContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let wellView = UIView()
    private let brandView = UIImageView()
    private let wellImage = UIImageView()
    private var wellWidth: NSLayoutConstraint!
    private var wellHeight: NSLayoutConstraint!
    private let titleLabel = UILabel()
    private let badgeLabel = UILabel()
    private let badgeContainer = UIView()
    private let subtitleLabel = UILabel()
    private let valueLabel = UILabel()
    private let menuChevron = UIImageView()
    private let toggleSwitch = UISwitch()
    private let rootStack = UIStackView()
    private let textStack = UIStackView()
    private let trailingStack = UIStackView()
    private let menuButton = UIButton(configuration: .plain())
    private var valueStacked = false

    /// The most of the row's text width a trailing value may take before it moves under the title.
    private static let trailingShare: CGFloat = 0.42

    init(configuration: IconRowContentConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        build()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)

        wellView.backgroundColor = Theme.Color.surfaceRaised
        wellView.layer.cornerRadius = 7
        wellView.layer.cornerCurve = .continuous
        wellImage.tintColor = Theme.Color.labelSecondary
        wellImage.contentMode = .scaleAspectFit
        wellImage.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        wellImage.translatesAutoresizingMaskIntoConstraints = false
        wellView.addSubview(wellImage)
        brandView.contentMode = .scaleAspectFit
        brandView.translatesAutoresizingMaskIntoConstraints = false
        wellView.addSubview(brandView)
        wellView.translatesAutoresizingMaskIntoConstraints = false
        wellWidth = wellView.widthAnchor.constraint(equalToConstant: 29)
        wellHeight = wellView.heightAnchor.constraint(equalToConstant: 29)
        NSLayoutConstraint.activate([
            wellWidth,
            wellHeight,
            wellImage.centerXAnchor.constraint(equalTo: wellView.centerXAnchor),
            wellImage.centerYAnchor.constraint(equalTo: wellView.centerYAnchor),
            wellImage.widthAnchor.constraint(lessThanOrEqualTo: wellView.widthAnchor, constant: -5),
            brandView.topAnchor.constraint(equalTo: wellView.topAnchor),
            brandView.bottomAnchor.constraint(equalTo: wellView.bottomAnchor),
            brandView.leadingAnchor.constraint(equalTo: wellView.leadingAnchor),
            brandView.trailingAnchor.constraint(equalTo: wellView.trailingAnchor),
        ])

        titleLabel.font = Theme.Font.body
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = 0
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        badgeLabel.font = Theme.Font.scaled(.caption2, 10, .heavy, maximum: 14)
        badgeLabel.textColor = Theme.Color.onAccent
        badgeLabel.adjustsFontForContentSizeCategory = true
        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeContainer.backgroundColor = Theme.Color.accent
        badgeContainer.layer.cornerRadius = 5
        badgeContainer.layer.cornerCurve = .continuous
        badgeContainer.addSubview(badgeLabel)
        NSLayoutConstraint.activate([
            badgeLabel.topAnchor.constraint(equalTo: badgeContainer.topAnchor, constant: 2),
            badgeLabel.bottomAnchor.constraint(equalTo: badgeContainer.bottomAnchor, constant: -2),
            badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 6),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -6),
        ])
        badgeContainer.setContentHuggingPriority(.required, for: .horizontal)
        badgeContainer.setContentCompressionResistancePriority(.required, for: .horizontal)

        let spacer = UIView()
        spacer.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.fittingSizeLevel, for: .horizontal)
        let titleRow = UIStackView(arrangedSubviews: [titleLabel, badgeContainer, spacer])
        titleRow.axis = .horizontal
        titleRow.spacing = 8
        titleRow.alignment = .center

        subtitleLabel.font = Theme.Font.footnote
        subtitleLabel.textColor = Theme.Color.labelSecondary
        subtitleLabel.numberOfLines = 0
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        [titleRow, subtitleLabel].forEach(textStack.addArrangedSubview)
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        valueLabel.font = Theme.Font.callout
        valueLabel.textColor = Theme.Color.labelSecondary
        valueLabel.textAlignment = .right
        valueLabel.numberOfLines = 1
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)
        valueLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        valueLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        menuChevron.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        menuChevron.tintColor = Theme.Color.labelTertiary
        menuChevron.setContentHuggingPriority(.required, for: .horizontal)
        menuChevron.setContentCompressionResistancePriority(.required, for: .horizontal)
        menuChevron.contentMode = .center
        menuChevron.widthAnchor.constraint(equalToConstant: menuChevron.image?.size.width ?? 12).isActive = true

        toggleSwitch.onTintColor = Theme.Color.statusOK
        toggleSwitch.setContentHuggingPriority(.required, for: .horizontal)
        toggleSwitch.setContentCompressionResistancePriority(.required, for: .horizontal)
        toggleSwitch.addAction(UIAction { [weak self] _ in
            guard let self, let toggle = (configuration as? IconRowContentConfiguration)?.toggle else { return }
            Haptics.selection()
            toggle.onChange(toggleSwitch.isOn)
        }, for: .valueChanged)

        let trailing = trailingStack
        [valueLabel, menuChevron, toggleSwitch].forEach(trailing.addArrangedSubview)
        trailing.axis = .horizontal
        trailing.setContentHuggingPriority(.required, for: .horizontal)
        trailing.setContentCompressionResistancePriority(.required, for: .horizontal)
        trailing.spacing = 4
        trailing.alignment = .center

        let root = rootStack
        [wellView, textStack, trailing].forEach { root.addArrangedSubview($0) }
        root.axis = .horizontal
        root.spacing = 12
        root.alignment = .center
        root.translatesAutoresizingMaskIntoConstraints = false
        addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: layoutMarginsGuide.topAnchor),
            root.bottomAnchor.constraint(equalTo: layoutMarginsGuide.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
        ])

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: IconRowContentView, _: UITraitCollection) in
            view.placeValue()
            view.updateSubtitleLines()
        }
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.isPointerInteractionEnabled = true
        menuButton.configurationUpdateHandler = { button in
            var config = button.configuration
            config?.background.backgroundColor = button.isHighlighted ? Theme.Color.separator : .clear
            button.configuration = config
        }
        menuButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(menuButton)
        NSLayoutConstraint.activate([
            menuButton.topAnchor.constraint(equalTo: topAnchor),
            menuButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            menuButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            menuButton.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    private func apply() {
        guard let config = configuration as? IconRowContentConfiguration else { return }
        let tint = config.iconTint ?? (config.brand == nil && config.symbolColor == nil ? SettingsIconStyle.tint(for: config.symbol) : nil)
        wellImage.image = config.brand == nil ? UIImage(systemName: config.symbol) : nil
        wellImage.tintColor = config.symbolColor ?? (tint == nil ? Theme.Color.labelSecondary : .white)
        brandView.image = config.brand?.image
        brandView.isHidden = config.brand == nil
        wellView.backgroundColor = config.brand == nil ? (tint ?? Theme.Color.surfaceRaised) : .clear
        titleLabel.text = config.title
        subtitleLabel.text = config.subtitle
        updateSubtitleLines()
        subtitleLabel.hide(config.subtitle == nil)
        badgeContainer.hide(config.badge == nil)
        badgeLabel.attributedText = config.badge.map {
            NSAttributedString(string: $0, attributes: [.kern: 0.8])
        }
        valueLabel.text = config.value
        valueLabel.hide(config.value == nil)
        menuChevron.hide(config.menu == nil)
        toggleSwitch.hide(config.toggle == nil)
        trailingStack.setCustomSpacing(config.toggle == nil ? UIStackView.spacingUseDefault : 12, after: valueLabel)
        placeValue()
        hideEmptyTrailing()
        rootStack.isUserInteractionEnabled = config.toggle != nil
        if let toggle = config.toggle {
            toggleSwitch.setOn(toggle.isOn, animated: false)
            toggleSwitch.isEnabled = toggle.isEnabled
        }

        let spoken = [config.title, config.badge, config.subtitle, config.value].compactMap { $0 }.joined(separator: ", ")
        menuButton.menu = config.menu
        menuButton.isHidden = config.menu == nil
        menuButton.isAccessibilityElement = config.menu != nil && config.exposesToAccessibility
        menuButton.accessibilityLabel = spoken
        menuButton.accessibilityHint = config.hint ?? String(localized: "Opens a menu")
        toggleSwitch.accessibilityLabel = config.title
        toggleSwitch.accessibilityHint = config.hint ?? config.subtitle
        isAccessibilityElement = config.menu == nil && config.toggle == nil && config.exposesToAccessibility
        accessibilityElements = config.toggle == nil ? nil : [toggleSwitch]
        accessibilityLabel = spoken
        accessibilityHint = config.hint
        accessibilityTraits = config.isActionable && config.menu == nil && config.toggle == nil ? .button : []
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeValue()
    }

    /// At accessibility sizes a clipped description is worse than a taller row, so the subtitle wraps fully.
    private func updateSubtitleLines() {
        guard let config = configuration as? IconRowContentConfiguration else { return }
        subtitleLabel.numberOfLines = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? 0 : config.subtitleLines
    }

    /// Puts the value beside the text or under it (`trailingShare`), and has the cell size itself again when that changes.
    private func placeValue() {
        let stacked = valueStacks()
        guard stacked != valueStacked else { return }
        valueStacked = stacked
        valueLabel.removeFromSuperview()
        if stacked {
            textStack.addArrangedSubview(valueLabel)
            valueLabel.textAlignment = .natural
            valueLabel.numberOfLines = 0
        } else {
            trailingStack.insertArrangedSubview(valueLabel, at: 0)
            valueLabel.textAlignment = .right
            valueLabel.numberOfLines = 1
        }
        hideEmptyTrailing()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    /// A trailing stack with nothing to show leaves the row, so it cannot take the text's width.
    private func hideEmptyTrailing() {
        trailingStack.hide(trailingStack.arrangedSubviews.allSatisfy(\.isHidden))
    }

    /// Whether the value would take more than its share of the room the text has, or push the title onto a second line;
    /// both are measured on one line.
    private func valueStacks() -> Bool {
        guard let value = valueLabel.text, !value.isEmpty, !valueLabel.isHidden else { return false }
        if (configuration as? IconRowContentConfiguration)?.keepsValueUnderText == true { return true }
        if traitCollection.preferredContentSizeCategory.isAccessibilityCategory { return true }
        let width = bounds.width > 0 ? bounds.width : window?.bounds.width ?? 0
        guard width > 0 else { return false }
        var room = width - directionalLayoutMargins.leading - directionalLayoutMargins.trailing - 29 - rootStack.spacing
        if !menuChevron.isHidden { room -= menuChevron.intrinsicContentSize.width + trailingStack.spacing }
        if !toggleSwitch.isHidden { room -= toggleSwitch.intrinsicContentSize.width + trailingStack.spacing }
        let valueWidth = (value as NSString).size(withAttributes: [.font: valueLabel.font as Any]).width.rounded(.up)
        guard valueWidth <= room * Self.trailingShare else { return true }
        var titleWidth = ((titleLabel.text ?? "") as NSString).size(withAttributes: [.font: titleLabel.font as Any]).width.rounded(.up)
        if !badgeContainer.isHidden { titleWidth += badgeContainer.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width + 8 }
        return titleWidth + rootStack.spacing + valueWidth > room
    }
}

private extension UIView {
    /// A stack counts every hiding of a view while it animates, and shows the view again only after as many showings, so one that is
    /// hidden already is left alone.
    func hide(_ isHidden: Bool) {
        if self.isHidden != isHidden { self.isHidden = isHidden }
    }
}

extension UICollectionViewListCell {
    /// Surface-coloured card background that darkens while pressed, shared by every grouped list.
    func applyThemedBackground(cornerRadius: CGFloat = Theme.Radius.m) {
        configurationUpdateHandler = { cell, state in
            var background = Theme.groupedCellBackground(cornerRadius: cornerRadius)
            if state.isHighlighted || state.isSelected {
                background.backgroundColor = Theme.Color.surfaceRaised
            }
            cell.backgroundConfiguration = background
        }
    }
}

extension UICollectionLayoutListConfiguration {
    /// Theme grouped list whose separators start at the text edge of icon-well rows.
    @MainActor static func wellRows() -> UICollectionLayoutListConfiguration {
        var config = Theme.groupedListConfiguration()
        config.headerMode = .none
        config.footerMode = .none
        config.itemSeparatorHandler = { _, separator in
            var separator = separator
            separator.bottomSeparatorInsets.leading = 57
            separator.color = Theme.Color.separator
            return separator
        }
        return config
    }
}
