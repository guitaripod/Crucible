import CrucibleDesign
import UIKit

/// A horizontally scrolling row of capsule chips. A chip either toggles a filter (`onSelect`) or opens
/// a menu; the selected style is the ember tint used everywhere an option is "on".
@MainActor
final class FilterChipsView: UIView {
    struct Chip {
        let id: String
        let title: String
        var isSelected: Bool = false
        var menu: UIMenu?
        /// The colour a selected chip wears instead of the ember tint, for a row that names another service.
        var tint: UIColor?
    }

    static let height: CGFloat = 34

    var onSelect: ((String) -> Void)?

    /// How far the first and last chip sit from the view's edges; a header that already has its own margin sets none.
    var sideInset: CGFloat = Theme.Space.m {
        didSet { setNeedsLayout() }
    }

    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var shownIDs: [String] = []
    private var shownMenus: [Bool] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.contentInset = UIEdgeInsets(top: 0, left: sideInset, bottom: 0, right: sideInset)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        stack.axis = .horizontal
        stack.spacing = Theme.Space.xs
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stack.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
            heightAnchor.constraint(equalToConstant: Self.height),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The last chip stops short of the system's side bar instead of running under it; the row keeps its own 16 points of air.
    override func layoutSubviews() {
        super.layoutSubviews()
        let bar = Theme.barInsets(of: self)
        scrollView.contentInset = UIEdgeInsets(
            top: 0,
            left: sideInset + bar.leading,
            bottom: 0,
            right: sideInset + bar.trailing
        )
    }

    /// Shows `chips`. The same row again, as a recycled header is set up every time it scrolls back into view, updates the buttons it
    /// has: building each chip's button anew took 60 ms, a dropped frame on every scroll back to the top.
    func setChips(_ chips: [Chip]) {
        guard shownIDs == chips.map(\.id), shownMenus == chips.map({ $0.menu != nil }) else {
            rebuild(chips)
            return
        }
        for (button, chip) in zip(stack.arrangedSubviews.compactMap { $0 as? UIButton }, chips) {
            style(button, for: chip)
        }
    }

    private func rebuild(_ chips: [Chip]) {
        stack.arrangedSubviews.forEach {
            stack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        shownIDs = chips.map(\.id)
        shownMenus = chips.map { $0.menu != nil }
        for chip in chips {
            stack.addArrangedSubview(makeButton(for: chip))
        }
    }

    /// The capsule every chip wears: the ember tint when selected, the raised surface otherwise, or `tint` where a row asks
    /// for another service's colour.
    static func chipConfiguration(title: String, isSelected: Bool, tint: UIColor? = nil) -> UIButton.Configuration {
        let selectedTint = isSelected ? tint : nil
        var config = UIButton.Configuration.plain()
        config.title = title
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 14, bottom: 7, trailing: 14)
        if let selectedTint {
            config.background.backgroundColor = selectedTint
            config.background.strokeColor = selectedTint
            config.background.strokeWidth = 0
            config.baseForegroundColor = .white
        } else {
            config.background.backgroundColor = isSelected ? Theme.Color.accentTint : Theme.Color.surfaceRaised
            config.background.strokeColor = isSelected ? Theme.Color.accentText : Theme.Color.separator
            config.background.strokeWidth = 1
            config.baseForegroundColor = isSelected ? Theme.Color.accentText : Theme.Color.label
        }
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.scaled(.subheadline, 14, .semibold, maximum: 20)
            return outgoing
        }
        return config
    }

    private func makeButton(for chip: Chip) -> UIButton {
        let button = UIButton(configuration: Self.chipConfiguration(title: chip.title, isSelected: chip.isSelected, tint: chip.tint))
        button.isPointerInteractionEnabled = true
        if chip.menu != nil {
            button.showsMenuAsPrimaryAction = true
        } else {
            let id = chip.id
            button.addAction(UIAction { [weak self] _ in
                Haptics.selection()
                self?.onSelect?(id)
            }, for: .primaryActionTriggered)
        }
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.height).isActive = true
        style(button, for: chip)
        return button
    }

    /// What a chip shows: its capsule, the chevron of a chip that opens a menu, and the menu itself.
    private func style(_ button: UIButton, for chip: Chip) {
        var config = Self.chipConfiguration(title: chip.title, isSelected: chip.isSelected, tint: chip.tint)
        if chip.menu != nil {
            config.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold))
            config.imagePlacement = .trailing
            config.imagePadding = 6
        }
        button.configuration = config
        button.menu = chip.menu
        button.accessibilityTraits = chip.isSelected ? [.button, .selected] : .button
    }
}
