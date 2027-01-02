import CrucibleCore
import CrucibleDesign
import UIKit

/// View data of a settings-style row: icon well, title, optional subtitle, optional value and an
/// accessory. tvOS has no switch control, so a toggle is a row whose value reads On/Off and flips on Select.
struct TVRowItem: Hashable, Sendable {
    enum Accessory: Hashable, Sendable {
        case none
        case chevron
        case checkmark
    }

    var id: String
    var title: String
    var subtitle: String?
    /// Why the subtitle is drawn out of focus; it is a stand-in then, and this is what is read aloud.
    var subtitleCover: String?
    var value: String?
    /// Why the value is drawn out of focus; it is a stand-in then, and this is what is read aloud.
    var valueCover: String?
    /// How far along the value stands, from 0 to 1, drawn as a track before it.
    var gauge: Double?
    var symbol: String?
    /// A service's official mark in place of the symbol, filling the icon well.
    var brand: BrandMark?
    var accessory: Accessory
    var isDestructive: Bool
    var isEnabled: Bool
    var isStatic: Bool

    init(
        id: String,
        title: String,
        subtitle: String? = nil,
        value: String? = nil,
        symbol: String? = nil,
        brand: BrandMark? = nil,
        accessory: Accessory = .none,
        isDestructive: Bool = false,
        isEnabled: Bool = true,
        isStatic: Bool = false
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.value = value
        self.symbol = symbol
        self.brand = brand
        self.accessory = accessory
        self.isDestructive = isDestructive
        self.isEnabled = isEnabled
        self.isStatic = isStatic
    }
}

struct TVRowConfiguration: UIContentConfiguration, Hashable {
    var item: TVRowItem
    var isFocused = false

    func makeContentView() -> UIView & UIContentView {
        TVRowContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> TVRowConfiguration {
        var copy = self
        copy.isFocused = (state as? UICellConfigurationState)?.isFocused ?? false
        return copy
    }
}

final class TVRowContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let plate = UIView()
    private let iconWell = UIView()
    private let iconView = UIImageView()
    private let brandView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = CoverableLabel()
    private let valueLabel = CoverableLabel()
    private let accessoryView = UIImageView()
    private let gaugeView = TVGauge()
    /// Keeps the gauges of a list in one line whatever their values' widths.
    private lazy var gaugeValueWidth = valueLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 92)
    private var showsFocus: Bool?

    init(configuration: TVRowConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        buildHierarchy()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildHierarchy() {
        plate.layer.cornerRadius = Theme.Radius.m
        plate.layer.cornerCurve = .continuous
        plate.translatesAutoresizingMaskIntoConstraints = false
        addSubview(plate)

        iconWell.layer.cornerRadius = Theme.Radius.s
        iconWell.layer.cornerCurve = .continuous
        iconView.contentMode = .center
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: TVMetrics.Symbol.row, weight: .semibold)
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconWell.addSubview(iconView)
        brandView.contentMode = .scaleAspectFit
        brandView.translatesAutoresizingMaskIntoConstraints = false
        iconWell.addSubview(brandView)

        titleLabel.font = TVFont.rowTitle
        subtitleLabel.font = TVFont.cardSubtitle
        subtitleLabel.numberOfLines = 2
        let text = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        text.axis = .vertical
        text.spacing = 2

        valueLabel.font = Theme.Font.callout
        valueLabel.textAlignment = .right
        valueLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)
        accessoryView.contentMode = .center
        accessoryView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: TVMetrics.Symbol.accessory, weight: .semibold)
        accessoryView.setContentHuggingPriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [iconWell, text, UIView(), gaugeView, valueLabel, accessoryView])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.m
        row.insetsLayoutMarginsFromSafeArea = false
        row.isLayoutMarginsRelativeArrangement = true
        row.layoutMargins = UIEdgeInsets(
            top: TVMetrics.Row.verticalInset,
            left: TVMetrics.Row.horizontalInset,
            bottom: TVMetrics.Row.verticalInset,
            right: TVMetrics.Row.horizontalInset
        )
        row.translatesAutoresizingMaskIntoConstraints = false
        plate.addSubview(row)

        NSLayoutConstraint.activate([
            plate.topAnchor.constraint(equalTo: topAnchor),
            plate.bottomAnchor.constraint(equalTo: bottomAnchor),
            plate.leadingAnchor.constraint(equalTo: leadingAnchor),
            plate.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: plate.topAnchor),
            row.bottomAnchor.constraint(equalTo: plate.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: plate.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: plate.trailingAnchor),
            plate.heightAnchor.constraint(greaterThanOrEqualToConstant: TVMetrics.Row.height),
            gaugeView.widthAnchor.constraint(equalToConstant: 260),
            gaugeView.heightAnchor.constraint(equalToConstant: 12),
            iconWell.widthAnchor.constraint(equalToConstant: TVMetrics.Row.iconWell),
            iconWell.heightAnchor.constraint(equalToConstant: TVMetrics.Row.iconWell),
            iconView.centerXAnchor.constraint(equalTo: iconWell.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconWell.centerYAnchor),
            brandView.topAnchor.constraint(equalTo: iconWell.topAnchor),
            brandView.bottomAnchor.constraint(equalTo: iconWell.bottomAnchor),
            brandView.leadingAnchor.constraint(equalTo: iconWell.leadingAnchor),
            brandView.trailingAnchor.constraint(equalTo: iconWell.trailingAnchor),
        ])
    }

    private func apply() {
        guard let configuration = configuration as? TVRowConfiguration else { return }
        let focusChanged = showsFocus != nil && showsFocus != configuration.isFocused
        showsFocus = configuration.isFocused
        guard focusChanged, window != nil else {
            settle(configuration)
            return
        }
        TVMotion.dissolve(plate, duration: TVMetrics.Duration.focus) { self.render(configuration) }
    }

    /// Draws a row that did not change its focus at once and in place: one that scrolls in takes its content inside the scroll's own
    /// animation, where a value it did not have before would slide out from under the chevron.
    private func settle(_ configuration: TVRowConfiguration) {
        UIView.performWithoutAnimation {
            render(configuration)
            if bounds.width > 0 { layoutIfNeeded() }
        }
    }

    /// Draws the row the way tvOS draws a list row: bare text on the screen while it rests, a light plate with dark text
    /// while it has focus.
    private func render(_ configuration: TVRowConfiguration) {
        let item = configuration.item
        let focused = configuration.isFocused
        let primary = focused ? TVColor.onFocusFill : (item.isDestructive ? Theme.Color.destructive : Theme.Color.label)
        let secondary = focused ? TVColor.onFocusFillSecondary : Theme.Color.labelSecondary

        plate.backgroundColor = focused ? TVColor.focusFill : .clear
        titleLabel.text = item.title
        titleLabel.textColor = primary
        subtitleLabel.textColor = secondary
        subtitleLabel.show(item.subtitle.map { CoverableText(standIn: $0, isCovered: item.subtitleCover != nil) })
        subtitleLabel.isHidden = (item.subtitle ?? "").isEmpty
        valueLabel.textColor = secondary
        valueLabel.show(item.value.map { CoverableText(standIn: $0, isCovered: item.valueCover != nil) })
        valueLabel.isHidden = (item.value ?? "").isEmpty

        gaugeView.isHidden = item.gauge == nil
        gaugeValueWidth.isActive = item.gauge != nil
        if let gauge = item.gauge { gaugeView.show(gauge, track: secondary.withAlphaComponent(0.25), animated: true) }

        iconWell.isHidden = item.symbol == nil && item.brand == nil
        iconWell.backgroundColor = item.brand != nil ? .clear : (focused ? TVColor.onFocusFill.withAlphaComponent(0.08) : Theme.Color.accentTint)
        brandView.image = item.brand?.image
        brandView.isHidden = item.brand == nil
        iconView.isHidden = item.brand != nil
        iconView.image = item.symbol.flatMap { UIImage(systemName: $0) }
        iconView.tintColor = item.isDestructive ? Theme.Color.destructive : Theme.Color.accentText

        switch item.accessory {
        case .none:
            accessoryView.isHidden = (item.value ?? "").isEmpty
            accessoryView.image = UIImage(systemName: "chevron.right")
            accessoryView.tintColor = .clear
        case .chevron:
            accessoryView.isHidden = false
            accessoryView.image = UIImage(systemName: "chevron.right")
            accessoryView.tintColor = secondary
        case .checkmark:
            accessoryView.isHidden = false
            accessoryView.image = UIImage(systemName: "checkmark")
            accessoryView.tintColor = focused ? TVColor.onFocusFill : Theme.Color.accentText
        }
        alpha = item.isEnabled ? 1 : 0.45
    }
}

/// A focusable list row. Use with `TVRowList.layout()` (a plain cell in a list layout, so tvOS draws
/// no default list highlight behind it); it lifts and scales with the focus
/// animation and dips while Select is held, like the system Settings rows.
final class TVRowCell: UICollectionViewCell {
    private(set) var item: TVRowItem?
    private var showsFocus = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()
        clipsToBounds = false
        contentView.clipsToBounds = false
        isAccessibilityElement = true
        TVFocusLift.prepare(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func registration() -> UICollectionView.CellRegistration<TVRowCell, TVRowItem> {
        UICollectionView.CellRegistration<TVRowCell, TVRowItem> { cell, _, item in
            cell.configure(with: item)
        }
    }

    func configure(with item: TVRowItem) {
        self.item = item
        contentConfiguration = TVRowConfiguration(item: item)
        accessibilityLabel = [item.title, item.subtitleCover ?? item.subtitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        accessibilityValue = item.valueCover ?? item.value
        if item.isStatic {
            accessibilityTraits = .staticText
        } else {
            accessibilityTraits = item.isEnabled ? .button : [.button, .notEnabled]
        }
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        showsFocus = context.nextFocusedView === self
        TVFocusLift.animate(self, focused: showsFocus, scale: liftScale, with: coordinator)
    }

    private var liftScale: CGFloat { TVFocusLift.rowScale(width: bounds.width) }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue, showsFocus else { return }
            TVMotion.animate(TVMetrics.Duration.focus, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.transform = self.isHighlighted
                    ? CGAffineTransform(scaleX: TVMetrics.Focus.pressedScale, y: TVMetrics.Focus.pressedScale)
                    : TVFocusLift.transform(focused: true, scale: self.liftScale)
            }
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        showsFocus = false
        TVFocusLift.apply(to: self, focused: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        TVFocusLift.updateShadowPath(of: self, cornerRadius: Theme.Radius.m)
    }
}

enum TVRowList {
    /// A single-column list of `TVRowCell`s inside the safe area, ending early enough that a focused row's lift stays
    /// inside the safe edge.
    @MainActor
    static func layout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { _, environment in
            section(environment: environment)
        }
    }

    @MainActor
    static func section(environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        var configuration = UICollectionLayoutListConfiguration(appearance: .plain)
        configuration.backgroundColor = .clear
        let section = NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
        section.interGroupSpacing = TVMetrics.Row.spacing
        section.contentInsets = NSDirectionalEdgeInsets(
            top: TVMetrics.shelfVerticalInset,
            leading: 0,
            bottom: TVMetrics.shelfVerticalInset,
            trailing: TVMetrics.Row.focusRoom
        )
        return section
    }
}
