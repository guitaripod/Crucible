import CrucibleCore
import CrucibleDesign
import UIKit

/// A row of chips the viewer can put in another order. Holding Select on one makes them all wiggle and picks that one up: Left
/// and Right carry it along the row, Select puts it down or picks up another, and Done, Back or leaving the row ends it. The
/// order is kept in `order` and redrawn wherever else the same row is on screen.
///
/// The row scrolls sideways after the focus and does not clip: it can hold more chips than the screen is wide, more so in a
/// longer language, and a focused chip lifts in full.
final class TVArrangeableRow: UIView {
    struct Chip {
        var id: String
        var title: String
        var symbol: String?
        var isSelected = false
        var menu: UIMenu?
        var accessibilityLabel: String?
    }

    /// The shortest time between two steps of a carried chip, so one swipe does not send it across the row.
    private static let stepInterval: TimeInterval = 0.11

    var onSelect: (@MainActor (String) -> Void)?
    var onArranging: (@MainActor (Bool) -> Void)?
    private(set) var isArranging = false

    private let order: ControlOrder
    private let identifier: (String) -> String
    private let scroller = UIScrollView()
    private let stack = UIStackView()
    private let doneButton = TVButton.make(.chip(selected: true), title: ArrangeCopy.done, symbol: "checkmark")
    private let resetButton = TVButton.make(.chip(selected: false), title: ArrangeCopy.reset, symbol: "arrow.counterclockwise")
    private var chips: [Chip] = []
    private var buttons: [String: TVClickMenuButton] = [:]
    private var carried: String?
    private var lastStep: TimeInterval = 0
    private var orderObserver: UUID?
    private lazy var back = UITapGestureRecognizer(target: self, action: #selector(backPressed))

    /// `identifier` names the accessibility identifier of the chip with an id.
    init(order: ControlOrder, identifier: @escaping (String) -> String) {
        self.order = order
        self.identifier = identifier
        super.init(frame: .zero)
        buildHierarchy()
        installPresses()
        orderObserver = ControlOrder.addObserver { [weak self] scope in
            guard let self, scope == order.scope else { return }
            placeButtons()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        guard let orderObserver else { return }
        Task { @MainActor in ControlOrder.removeObserver(orderObserver) }
    }

    func button(for id: String) -> UIButton? { buttons[id] }

    /// The chip Up from the posters lands on: the first one that is on, or the first of the row.
    var entryButton: UIButton? {
        let ids = arrangedIDs
        let on = ids.first { id in chips.first { $0.id == id }?.isSelected == true }
        return (on ?? ids.first).flatMap { buttons[$0] }
    }

    /// Shows `chips`, given in their default order. A chip that stays keeps its button, so the one with focus keeps it.
    func setChips(_ chips: [Chip]) {
        self.chips = chips
        let ids = Set(chips.map(\.id))
        for (id, button) in buttons where !ids.contains(id) {
            button.removeFromSuperview()
            buttons[id] = nil
        }
        if let carried, !ids.contains(carried) { self.carried = nil }
        for chip in chips where buttons[chip.id] == nil { buttons[chip.id] = makeButton(for: chip.id) }
        chips.forEach(draw)
        placeButtons()
    }

    func beginArranging(carrying id: String? = nil) {
        guard !isArranging else { return }
        isArranging = true
        carried = id
        back.isEnabled = true
        chips.forEach(draw)
        doneButton.isHidden = false
        updateReset()
        wiggle()
        onArranging?(true)
    }

    func endArranging() {
        guard isArranging else { return }
        let lost = [doneButton, resetButton].contains { $0.isFocused }
        isArranging = false
        carried = nil
        back.isEnabled = false
        buttons.values.forEach(Wiggle.stop)
        chips.forEach(draw)
        if lost {
            focus(entryButton)
        }
        doneButton.isHidden = true
        resetButton.isHidden = true
        onArranging?(false)
    }

    private var arrangedIDs: [String] { order.arranged(chips.map(\.id)) }

    private func buildHierarchy() {
        clipsToBounds = false
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = Theme.Space.xs
        stack.translatesAutoresizingMaskIntoConstraints = false
        [resetButton, doneButton].forEach {
            $0.isHidden = true
            stack.addArrangedSubview($0)
        }
        doneButton.accessibilityIdentifier = "tv.arrange.done"
        resetButton.accessibilityIdentifier = "tv.arrange.reset"
        doneButton.addAction(UIAction { [weak self] _ in self?.endArranging() }, for: .primaryActionTriggered)
        resetButton.addAction(UIAction { [weak self] _ in self?.reset() }, for: .primaryActionTriggered)

        scroller.clipsToBounds = false
        scroller.contentInsetAdjustmentBehavior = .never
        scroller.showsHorizontalScrollIndicator = false
        scroller.showsVerticalScrollIndicator = false
        scroller.translatesAutoresizingMaskIntoConstraints = false
        scroller.addSubview(stack)
        addSubview(scroller)
        let content = scroller.contentLayoutGuide
        NSLayoutConstraint.activate([
            scroller.topAnchor.constraint(equalTo: topAnchor),
            scroller.bottomAnchor.constraint(equalTo: bottomAnchor),
            scroller.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroller.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.heightAnchor.constraint(equalTo: scroller.frameLayoutGuide.heightAnchor),
            heightAnchor.constraint(equalToConstant: TVMetrics.Control.chipHeight),
        ])
    }

    private func installPresses() {
        addGestureRecognizer(TVHoldRecognizer { [weak self] in self?.held() })
        back.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
        back.isEnabled = false
        addGestureRecognizer(back)
    }

    private func makeButton(for id: String) -> TVClickMenuButton {
        let button = TVClickMenuButton(type: .system)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.accessibilityIdentifier = identifier(id)
        button.addAction(UIAction { [weak self] _ in self?.pressed(id) }, for: .primaryActionTriggered)
        return button
    }

    /// Draws one chip as it is, or while the row is being arranged without its menu, so Select picks it up.
    private func draw(_ chip: Chip) {
        guard let button = buttons[chip.id] else { return }
        let isCarried = isArranging && carried == chip.id
        if let menu = chip.menu, !isArranging {
            TVButton.configure(menu: menu, title: chip.title, style: .chip(selected: chip.isSelected), on: button)
        } else {
            button.setClickMenu(nil)
            button.configuration = TVButton.configuration(
                .chip(selected: chip.isSelected),
                title: chip.title,
                symbol: isCarried ? "arrow.left.and.right" : chip.symbol
            )
        }
        button.accessibilityLabel = chip.accessibilityLabel ?? chip.title
        button.accessibilityTraits = chip.isSelected || isCarried ? [.button, .selected] : .button
    }

    private func placeButtons() {
        for (index, id) in arrangedIDs.enumerated() {
            guard let button = buttons[id], stack.arrangedSubviews.firstIndex(of: button) != index else { continue }
            stack.insertArrangedSubview(button, at: index)
        }
        if isArranging {
            updateReset()
            wiggle()
        }
    }

    private func wiggle() {
        for (index, id) in arrangedIDs.enumerated() {
            guard let button = buttons[id] else { continue }
            if id == carried { Wiggle.stop(button) } else { Wiggle.start(button, index: index, degrees: 1.2) }
        }
    }

    private func updateReset() {
        resetButton.isHidden = !order.isCustomized
    }

    private func pressed(_ id: String) {
        guard isArranging else {
            onSelect?(id)
            return
        }
        carry(carried == id ? nil : id)
    }

    private func carry(_ id: String?) {
        carried = id
        chips.forEach(draw)
        wiggle()
    }

    private func reset() {
        order.reset()
        if resetButton.isFocused { focus(doneButton) }
        updateReset()
    }

    /// Moves the carried chip one place along the row.
    private func step(by offset: Int) {
        let now = CACurrentMediaTime()
        guard let carried, let button = buttons[carried], now - lastStep >= Self.stepInterval else { return }
        var ids = arrangedIDs
        guard let index = ids.firstIndex(of: carried), ids.indices.contains(index + offset) else { return }
        lastStep = now
        ids.swapAt(index, index + offset)
        layoutIfNeeded()
        order.save(ids, defaultOrder: chips.map(\.id))
        TVMotion.animate(TVMetrics.Duration.focus, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.layoutIfNeeded()
            self.scroller.scrollRectToVisible(button.frame.insetBy(dx: -TVMetrics.gutter * 2, dy: 0), animated: false)
        }
        let title = chips.first { $0.id == carried }?.title ?? ""
        UIAccessibility.post(notification: .announcement, argument: ArrangeCopy.moved(title, to: index + offset + 1, of: ids.count))
    }

    private func focus(_ button: UIButton?) {
        guard let button else { return }
        focusTarget = button
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        focusTarget = nil
    }

    private var focusTarget: UIButton?

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        [focusTarget ?? entryButton].compactMap { $0 }
    }

    override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        guard isArranging, carried != nil, !context.focusHeading.isEmpty else { return super.shouldUpdateFocus(in: context) }
        let forward: UIFocusHeading = effectiveUserInterfaceLayoutDirection == .rightToLeft ? .left : .right
        if context.focusHeading.contains(forward) {
            step(by: 1)
        } else if !context.focusHeading.isDisjoint(with: [.left, .right]) {
            step(by: -1)
        }
        return false
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        guard isArranging, let next = context.nextFocusedView, !next.isDescendant(of: self) else { return }
        endArranging()
    }

    private func held() {
        guard let id = buttons.first(where: { $0.value.isFocused })?.key else { return }
        if isArranging {
            carry(id)
        } else {
            beginArranging(carrying: id)
        }
    }

    @objc private func backPressed() {
        endArranging()
    }
}
