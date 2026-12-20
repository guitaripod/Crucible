import CrucibleCore
import CrucibleDesign
import UIKit

/// A person's own page elsewhere as a focusable glass button in the link row. The button is a real `UIButton`, so it gets
/// the system focus and press behaviour; the cell itself never takes focus.
@MainActor
final class TVPersonLinkCell: UICollectionViewCell {
    private let button = UIButton(type: .system)
    private var actionIdentifier: UIAction.Identifier?
    private var kind: PlexPersonLink.Kind?
    private var handler: (@MainActor (PlexPersonLink.Kind) -> Void)?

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

    /// The height of a brand mark in the button, the cap height of the button's label so it sits as its symbol would.
    private static var markHeight: CGFloat { (TVButton.labelFont(.glass).capHeight * 1.15).rounded() }

    override var canBecomeFocused: Bool { false }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [button] }

    static func registration(
        onSelect: @escaping @MainActor (PlexPersonLink.Kind) -> Void
    ) -> UICollectionView.CellRegistration<TVPersonLinkCell, PlexPersonLink.Kind> {
        UICollectionView.CellRegistration<TVPersonLinkCell, PlexPersonLink.Kind> { cell, _, kind in
            cell.configure(kind: kind, onSelect: onSelect)
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        if let actionIdentifier {
            button.removeAction(identifiedBy: actionIdentifier, for: .primaryActionTriggered)
            self.actionIdentifier = nil
        }
        kind = nil
        handler = nil
        button.configuration = nil
        button.accessibilityIdentifier = nil
        button.accessibilityLabel = nil
    }

    func configure(kind: PlexPersonLink.Kind, onSelect: @escaping @MainActor (PlexPersonLink.Kind) -> Void) {
        self.kind = kind
        handler = onSelect
        let title = PersonCopy.linkTitle(kind)
        var configuration = TVButton.configuration(.glass, title: title, symbol: PersonCopy.linkSymbol(kind))
        if let mark = BrandMark(link: kind)?.glyph(height: Self.markHeight) { configuration.image = mark }
        button.configuration = configuration
        button.accessibilityIdentifier = "person.link.\(kind.rawValue)"
        button.accessibilityLabel = title
        if let actionIdentifier {
            button.removeAction(identifiedBy: actionIdentifier, for: .primaryActionTriggered)
        }
        let action = UIAction { [weak self] _ in
            guard let self, let kind = self.kind else { return }
            self.handler?(kind)
        }
        actionIdentifier = action.identifier
        button.addAction(action, for: .primaryActionTriggered)
    }
}
