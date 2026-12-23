import CrucibleDesign
import UIKit

struct TVChipItem: Hashable, Sendable {
    var id: String
    var title: String
    /// Words after the title that are drawn out of focus.
    var coveredWords: String?
    var symbol: String?
    var isSelected: Bool
    /// Drawn faint while not selected, for something listed that is not there, such as a season the server lacks.
    var isDimmed = false
    var isTrakt = false
    var accessibilityLabel: String?
    var accessibilityHint: String?

    init(
        id: String,
        title: String,
        symbol: String? = nil,
        isSelected: Bool = false,
        isDimmed: Bool = false,
        isTrakt: Bool = false,
        accessibilityLabel: String? = nil,
        accessibilityHint: String? = nil
    ) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.isSelected = isSelected
        self.isDimmed = isDimmed
        self.isTrakt = isTrakt
        self.accessibilityLabel = accessibilityLabel
        self.accessibilityHint = accessibilityHint
    }
}

/// A chip in a `TVShelf.chips` row. The chip is a real `UIButton`, so it gets the system focus and
/// press behaviour; the cell itself is not focusable. Selection is explicit (press), never focus.
final class TVChipCell: UICollectionViewCell {
    private let button = TVTraktButton(type: .system)
    private var item: TVChipItem?
    private var onSelect: (@MainActor (TVChipItem) -> Void)?
    private var actionIdentifier: UIAction.Identifier?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()
        clipsToBounds = false
        contentView.clipsToBounds = false
        button.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: contentView.topAnchor),
            button.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            button.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFocused: Bool { false }

    /// `menu` supplies an optional long-press menu for a chip (nil for none).
    static func registration(
        onSelect: @escaping @MainActor (TVChipItem) -> Void,
        menu: (@MainActor (TVChipItem) -> UIMenu?)? = nil
    ) -> UICollectionView.CellRegistration<TVChipCell, TVChipItem> {
        UICollectionView.CellRegistration<TVChipCell, TVChipItem> { cell, _, item in
            cell.configure(with: item, onSelect: onSelect, menu: menu)
        }
    }

    func configure(
        with item: TVChipItem,
        onSelect: @escaping @MainActor (TVChipItem) -> Void,
        menu: (@MainActor (TVChipItem) -> UIMenu?)? = nil
    ) {
        self.item = item
        self.onSelect = onSelect
        button.menu = menu?(item)
        let style: TVButton.Style = item.isTrakt ? .traktChip(selected: item.isSelected) : .chip(selected: item.isSelected)
        button.configuration = TVButton.configuration(style, title: item.title, symbol: item.symbol)
        if let words = item.coveredWords {
            button.configuration?.image = SoftFocus.words(words, font: TVFont.cardTitle)
            button.configuration?.imagePlacement = .trailing
            button.configuration?.imagePadding = Theme.Space.xs
        }
        if item.isTrakt, item.isSelected {
            TVButton.applyTraktHighlight(to: button)
        } else {
            TVButton.clearTraktHighlight(on: button)
        }
        button.alpha = item.isDimmed && !item.isSelected ? 0.5 : 1
        button.accessibilityLabel = item.accessibilityLabel ?? item.title
        button.accessibilityHint = item.accessibilityHint
        button.accessibilityTraits = item.isSelected ? [.button, .selected] : .button
        button.accessibilityIdentifier = "tv.chip.\(item.id)"
        if let identifier = actionIdentifier {
            button.removeAction(identifiedBy: identifier, for: .primaryActionTriggered)
        }
        let action = UIAction { [weak self] _ in
            guard let self, let item = self.item else { return }
            self.onSelect?(item)
        }
        actionIdentifier = action.identifier
        button.addAction(action, for: .primaryActionTriggered)
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [button] }
}
