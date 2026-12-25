import CrucibleCore
import CrucibleDesign
import UIKit

/// A horizontally scrolling row of capsule chips. A chip either toggles a filter (`onSelect`) or opens
/// a menu; the selected style is the ember tint used everywhere an option is "on". A row with an `order` can be arranged: holding
/// a chip makes them all wiggle until Done, and the order is kept.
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

    /// Where the viewer's own order of this row is kept; nil for a row whose order means something.
    var order: ControlOrder? {
        didSet { orderDidChange() }
    }

    /// How far the first and last chip sit from the view's edges; a header that already has its own margin sets none.
    var sideInset: CGFloat = Theme.Space.m {
        didSet { setNeedsLayout() }
    }

    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var shownIDs: [String] = []
    private var shownMenus: [Bool] = []
    private var chips: [Chip] = []
    /// The buttons in the order `shownIDs` names them.
    private var buttons: [UIButton] = []
    private var orderToken: UUID?
    private lazy var arranger = makeArranger()
    private lazy var arrangeBar = makeArrangeBar()
    private var resetButton: UIButton?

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

    deinit {
        guard let orderToken else { return }
        Task { @MainActor in ControlOrder.removeObserver(orderToken) }
    }

    /// The last chip stops short of the system's side bar instead of running under it; the row keeps its own 16 points of air.
    override func layoutSubviews() {
        super.layoutSubviews()
        let bar = Theme.barInsets(of: self)
        scrollView.contentInset = UIEdgeInsets(
            top: 0,
            left: sideInset + bar.leading,
            bottom: 0,
            right: sideInset + bar.trailing + (isArranging ? arrangeBar.bounds.width : 0)
        )
    }

    /// Shows `chips`. The same row again, as a recycled header is set up every time it scrolls back into view, updates the buttons it
    /// has: building each chip's button anew took 60 ms, a dropped frame on every scroll back to the top.
    func setChips(_ given: [Chip]) {
        chips = given
        guard !isArranging || Set(shownIDs) != Set(given.map(\.id)) else { return }
        endArranging()
        showChips()
    }

    /// The chips as the viewer arranged them, which for a row without an order is as they were given.
    private func showChips() {
        let ids = order?.arranged(chips.map(\.id)) ?? chips.map(\.id)
        let byID = Dictionary(chips.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let chips = ids.compactMap { byID[$0] }
        guard shownIDs == chips.map(\.id), shownMenus == chips.map({ $0.menu != nil }) else {
            rebuild(chips)
            return
        }
        for (button, chip) in zip(buttons, chips) {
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
        buttons = chips.map(makeButton)
        buttons.forEach(stack.addArrangedSubview)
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
        let button = ChipButton(configuration: Self.chipConfiguration(title: chip.title, isSelected: chip.isSelected, tint: chip.tint))
        button.waitsForTap = order != nil
        button.accessibilityIdentifier = "chip.\(chip.id)"
        if order != nil { button.accessibilityCustomActions = moveActions(for: button, id: chip.id) }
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

    // MARK: - Arranging

    var isArranging: Bool { order != nil && arranger.isArranging }

    /// Makes the chips wiggle, as holding one does.
    func beginArranging() {
        arranger.begin()
    }

    func endArranging() {
        guard isArranging else { return }
        arranger.end()
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil { endArranging() }
    }

    override func accessibilityPerformEscape() -> Bool {
        guard isArranging else { return super.accessibilityPerformEscape() }
        endArranging()
        return true
    }

    private func orderDidChange() {
        if let orderToken { ControlOrder.removeObserver(orderToken) }
        orderToken = nil
        arranger.isEnabled = order != nil
        guard let scope = order?.scope else { return }
        orderToken = ControlOrder.addObserver { [weak self] changed in
            guard let self, changed == scope, !isArranging else { return }
            showChips()
        }
    }

    private func makeArranger() -> ChipArranger {
        let arranger = ChipArranger(scrollView: scrollView, stack: stack)
        arranger.onMove = { [weak self] in self?.saveOrder() }
        arranger.onArranging = { [weak self] arranging in self?.showArrangeBar(arranging) }
        return arranger
    }

    private func saveOrder() {
        let byButton = Dictionary(uniqueKeysWithValues: zip(buttons.map(ObjectIdentifier.init), shownIDs))
        let menus = Dictionary(uniqueKeysWithValues: zip(shownIDs, shownMenus))
        shownIDs = arrangedButtons.compactMap { byButton[ObjectIdentifier($0)] }
        shownMenus = shownIDs.map { menus[$0] ?? false }
        buttons = arrangedButtons
        order?.save(shownIDs, defaultOrder: chips.map(\.id))
        updateReset()
    }

    private var arrangedButtons: [UIButton] { stack.arrangedSubviews.compactMap { $0 as? UIButton } }

    private func moveActions(for button: UIButton, id: String) -> [UIAccessibilityCustomAction] {
        [(ArrangeCopy.moveEarlier, -1), (ArrangeCopy.moveLater, 1)].map { name, offset in
            UIAccessibilityCustomAction(name: name) { [weak self, weak button] _ in
                guard let self, let button, arranger.step(button, by: offset) else { return false }
                let place = (shownIDs.firstIndex(of: id) ?? 0) + 1
                UIAccessibility.post(notification: .announcement, argument: ArrangeCopy.moved(button.configuration?.title ?? "", to: place, of: shownIDs.count))
                return true
            }
        }
    }

    /// Done, and Reset once anything has moved, over the end of the row on the canvas the row stands on.
    private func makeArrangeBar() -> UIView {
        let done = UIButton(configuration: Self.arrangeConfiguration(title: ArrangeCopy.done, isProminent: true), primaryAction: UIAction { [weak self] _ in
            Haptics.light()
            self?.endArranging()
        })
        done.accessibilityIdentifier = "chips.done"
        var resetLook = Self.arrangeConfiguration(title: nil, isProminent: false)
        resetLook.image = UIImage(systemName: "arrow.counterclockwise", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        resetLook.contentInsets = NSDirectionalEdgeInsets(top: 7, leading: 10, bottom: 7, trailing: 10)
        let reset = UIButton(configuration: resetLook, primaryAction: UIAction { [weak self] _ in self?.resetOrder() })
        reset.accessibilityLabel = ArrangeCopy.reset
        reset.accessibilityIdentifier = "chips.reset"
        resetButton = reset
        let row = UIStackView(arrangedSubviews: [reset, done])
        row.spacing = Theme.Space.xs
        row.alignment = .center
        row.isLayoutMarginsRelativeArrangement = true
        row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: Theme.Space.s, bottom: 0, trailing: Theme.Space.m)
        row.backgroundColor = Theme.Color.canvas
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        return row
    }

    private static func arrangeConfiguration(title: String?, isProminent: Bool) -> UIButton.Configuration {
        var config = chipConfiguration(title: title ?? "", isSelected: false)
        config.title = title
        guard isProminent else { return config }
        config.background.backgroundColor = Theme.Color.accent
        config.background.strokeWidth = 0
        config.baseForegroundColor = Theme.Color.onAccent
        return config
    }

    private func showArrangeBar(_ arranging: Bool) {
        updateReset()
        arrangeBar.isHidden = !arranging
        arrangeBar.layoutIfNeeded()
        setNeedsLayout()
        layoutIfNeeded()
        if !arranging { showChips() }
    }

    private func updateReset() {
        resetButton?.isHidden = order?.isCustomized != true
        setNeedsLayout()
    }

    private func resetOrder() {
        Haptics.medium()
        arranger.end()
        order?.reset()
        showChips()
        UIView.performWithoutAnimation { layoutIfNeeded() }
        arranger.begin()
    }
}
