import CrucibleCore
import CrucibleDesign
import UIKit

/// The synopsis under the hero: up to four lines of text and, when the text is longer, a focusable
/// "More" button that opens the full text.
final class TVDetailSynopsisCell: UICollectionViewCell {
    private static let more = String(localized: "More", comment: "Button that expands the synopsis")
    static let lineLimit = 4
    static let width = TVMetrics.Hero.textColumnWidth
    private static let moreButtonInset: CGFloat = 20

    private let label = CoverableLabel()
    private let moreButton = UIButton(type: .system)
    private var moreBottom: NSLayoutConstraint?
    private var actionIdentifier: UIAction.Identifier?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()
        clipsToBounds = false
        contentView.clipsToBounds = false

        label.font = Theme.Font.body
        label.textColor = Theme.Color.labelSecondary
        label.numberOfLines = Self.lineLimit
        label.lineBreakMode = .byTruncatingTail

        moreButton.configuration = TVButton.configuration(.plain, title: Self.more)
        moreButton.accessibilityIdentifier = "detail.synopsis.more"

        [label, moreButton].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview($0)
        }
        let bottomWithMore = moreButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        moreBottom = bottomWithMore
        let bottomWithoutMore = label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        bottomWithoutMore.priority = .defaultLow
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: contentView.topAnchor),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            label.widthAnchor.constraint(equalToConstant: Self.width),
            moreButton.topAnchor.constraint(equalTo: label.bottomAnchor, constant: Theme.Space.xs),
            moreButton.leadingAnchor.constraint(equalTo: label.leadingAnchor, constant: -Self.moreButtonInset),
            bottomWithoutMore,
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFocused: Bool { false }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { moreButton.isHidden ? [] : [moreButton] }

    static func registration(
        text: @escaping @MainActor () -> CoverableText?,
        onMore: @escaping @MainActor () -> Void
    ) -> UICollectionView.CellRegistration<TVDetailSynopsisCell, Int> {
        UICollectionView.CellRegistration<TVDetailSynopsisCell, Int> { cell, _, _ in
            cell.configure(text: text(), onMore: onMore)
        }
    }

    /// Shows `text` with a button that reads the rest of it, or that shows it while it is out of focus. `onMore` does either.
    func configure(text: CoverableText?, onMore: @escaping @MainActor () -> Void) {
        let isCovered = text?.isCovered ?? false
        label.showsOneThing = true
        label.show(text)
        let hasButton = isCovered || Self.isTruncated(text?.text ?? "")
        moreButton.isHidden = !hasButton
        moreBottom?.isActive = hasButton
        let title = isCovered ? CoverCopy.openSynopsis : Self.more
        moreButton.configuration?.title = title
        moreButton.accessibilityLabel = title
        moreButton.accessibilityHint = isCovered ? CoverCopy.openHint : String(localized: "Shows the full synopsis")
        if let identifier = actionIdentifier {
            moreButton.removeAction(identifiedBy: identifier, for: .primaryActionTriggered)
        }
        let action = UIAction { _ in onMore() }
        actionIdentifier = action.identifier
        moreButton.addAction(action, for: .primaryActionTriggered)
        label.accessibilityLabel = isCovered ? CoverCopy.spokenSynopsis : text?.text
    }

    /// Whether `text` needs more than four lines at the synopsis width, so More is offered only when it reveals something.
    static func isTruncated(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let font = Theme.Font.body
        let height = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font],
            context: nil
        ).height
        return height > font.lineHeight * CGFloat(lineLimit) + 1
    }
}
