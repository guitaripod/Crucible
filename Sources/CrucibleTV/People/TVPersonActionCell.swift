import CrucibleDesign
import UIKit

/// A small focusable action tile in a person's page, such as Show All / Show Less under a long filmography. The button is
/// a real `UIButton`; the cell itself never takes focus.
@MainActor
final class TVPersonActionCell: UICollectionViewCell {
    private let button = UIButton(type: .system)
    private var actionIdentifier: UIAction.Identifier?
    private var handler: (@MainActor () -> Void)?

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

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [button] }

    static func registration(
        title: @escaping @MainActor () -> String,
        symbol: @escaping @MainActor () -> String?,
        identifier: String,
        onSelect: @escaping @MainActor () -> Void
    ) -> UICollectionView.CellRegistration<TVPersonActionCell, Int> {
        UICollectionView.CellRegistration<TVPersonActionCell, Int> { cell, _, _ in
            cell.configure(title: title(), symbol: symbol(), identifier: identifier, onSelect: onSelect)
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        if let actionIdentifier {
            button.removeAction(identifiedBy: actionIdentifier, for: .primaryActionTriggered)
            self.actionIdentifier = nil
        }
        handler = nil
        button.configuration = nil
        button.accessibilityIdentifier = nil
        button.accessibilityLabel = nil
    }

    func configure(title: String, symbol: String?, identifier: String, onSelect: @escaping @MainActor () -> Void) {
        handler = onSelect
        button.configuration = TVButton.configuration(.glass, title: title, symbol: symbol)
        button.accessibilityIdentifier = identifier
        button.accessibilityLabel = title
        if let actionIdentifier {
            button.removeAction(identifiedBy: actionIdentifier, for: .primaryActionTriggered)
        }
        let action = UIAction { [weak self] _ in self?.handler?() }
        actionIdentifier = action.identifier
        button.addAction(action, for: .primaryActionTriggered)
    }
}
