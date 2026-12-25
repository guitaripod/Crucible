import CrucibleDesign
import UIKit

struct TVSectionHeader: Hashable {
    /// A menu chip in the header that changes what the screen shows, such as Home's Tonight I have.
    struct Choice {
        var title: String
        var isOn: Bool
        var menu: UIMenu
        var identifier: String
    }

    var title: String
    var secondaryText: String?
    var seeAllAction: (@MainActor () -> Void)?
    var choice: Choice?
    var usesTraktAccent = false
    /// Runs when Select is held on the header's See All or its menu chip.
    var onHold: (@MainActor () -> Void)?

    init(title: String, secondaryText: String? = nil, seeAllAction: (@MainActor () -> Void)? = nil, choice: Choice? = nil, usesTraktAccent: Bool = false) {
        self.title = title
        self.secondaryText = secondaryText
        self.seeAllAction = seeAllAction
        self.choice = choice
        self.usesTraktAccent = usesTraktAccent
    }

    static func == (lhs: TVSectionHeader, rhs: TVSectionHeader) -> Bool {
        lhs.title == rhs.title && lhs.secondaryText == rhs.secondaryText && (lhs.seeAllAction == nil) == (rhs.seeAllAction == nil)
            && lhs.choice?.title == rhs.choice?.title && lhs.choice?.isOn == rhs.choice?.isOn
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(title)
        hasher.combine(secondaryText)
        hasher.combine(seeAllAction == nil)
        hasher.combine(choice?.title)
        hasher.combine(choice?.isOn)
    }
}

/// The header above every shelf: a headline title, optional quiet secondary text, an optional menu chip
/// and an optional "See All" text button, which sit right after the title.
final class TVSectionHeaderView: UICollectionReusableView {
    private let titleLabel = UILabel()
    private let secondaryLabel = UILabel()
    let choiceButton = TVClickMenuButton(type: .system)
    private let seeAllButton = UIButton(type: .system)
    private var seeAllActionIdentifier: UIAction.Identifier?
    private var onHold: (@MainActor () -> Void)?
    private lazy var hold = TVHoldRecognizer { [weak self] in self?.onHold?() }

    override init(frame: CGRect) {
        super.init(frame: frame)
        insetsLayoutMarginsFromSafeArea = false
        directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: TVMetrics.sectionSpacing, trailing: 0)

        titleLabel.font = Theme.Font.headline
        titleLabel.textColor = Theme.Color.label
        titleLabel.accessibilityTraits = .header
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        secondaryLabel.font = Theme.Font.callout
        secondaryLabel.textColor = Theme.Color.labelSecondary
        seeAllButton.configuration = TVButton.configuration(.plain, title: String(localized: "See All"), symbol: "chevron.right", symbolTrailing: true)
        seeAllButton.accessibilityIdentifier = "tv.sectionHeader.seeAll"

        choiceButton.isHidden = true

        let row = UIStackView(arrangedSubviews: [titleLabel, choiceButton, secondaryLabel, seeAllButton, UIView()])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.m
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: layoutMarginsGuide.bottomAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
        ])
        addGestureRecognizer(hold)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func registration(
        headers: @escaping @MainActor (IndexPath) -> TVSectionHeader?
    ) -> UICollectionView.SupplementaryRegistration<TVSectionHeaderView> {
        UICollectionView.SupplementaryRegistration<TVSectionHeaderView>(elementKind: TVShelf.headerKind) { view, _, indexPath in
            view.configure(headers(indexPath))
        }
    }

    func configure(_ header: TVSectionHeader?) {
        titleLabel.text = header?.title
        onHold = header?.onHold
        hold.isEnabled = onHold != nil
        titleLabel.isHidden = (header?.title ?? "").isEmpty
        secondaryLabel.text = header?.secondaryText
        secondaryLabel.isHidden = (header?.secondaryText ?? "").isEmpty
        seeAllButton.isHidden = header?.seeAllAction == nil
        if let header {
            var configuration = TVButton.configuration(.plain, title: String(localized: "See All"), symbol: "chevron.right", symbolTrailing: true)
            if header.usesTraktAccent { configuration.baseForegroundColor = TVColor.traktText }
            seeAllButton.configuration = configuration
        }
        if let identifier = seeAllActionIdentifier {
            seeAllButton.removeAction(identifiedBy: identifier, for: .primaryActionTriggered)
            seeAllActionIdentifier = nil
        }
        if let action = header?.seeAllAction {
            let seeAll = UIAction { _ in action() }
            seeAllActionIdentifier = seeAll.identifier
            seeAllButton.addAction(seeAll, for: .primaryActionTriggered)
        }
        seeAllButton.accessibilityLabel = header.map { String(localized: "See all \($0.title)") }
        configureChoice(header?.choice)
    }

    private func configureChoice(_ choice: TVSectionHeader.Choice?) {
        choiceButton.isHidden = choice == nil
        guard let choice else {
            choiceButton.setClickMenu(nil)
            return
        }
        TVButton.configure(menu: choice.menu, title: choice.title, style: .chip(selected: choice.isOn), on: choiceButton)
        choiceButton.accessibilityIdentifier = choice.identifier
        choiceButton.accessibilityTraits = choice.isOn ? [.button, .selected] : .button
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        configure(nil)
    }
}
