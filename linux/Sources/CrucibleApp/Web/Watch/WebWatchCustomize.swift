import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln

/// The sheet that arranges the watch room's panels: whether they show at all, which side of the picture they stand on,
/// how wide the rail is, and every panel's place and whether it is open. A change applies behind the sheet at once.
@MainActor
final class WebWatchCustomizeSheet: View {
    var onChange: ((WebWatchLayout) -> Void)?
    var onDismiss: (() -> Void)?

    private(set) var layout: WebWatchLayout
    private let page = PageView()
    private var sections: [View] = []
    private let title = Label(WebWatchCopy.customize, font: Theme.current.type.title3, color: Theme.current.palette.label, maxLines: 1)
    private let close = ButtonView(style: .plain, title: nil, symbol: "xmark")
    private let restore = ButtonView(style: .glass, title: String(localized: "Restore Defaults", comment: "Button that puts a setting back the way it started"))
    private let done = ButtonView(style: .primary, title: String(localized: "Done", comment: "Button that closes a sheet"))
    private var appear = Animated(0)
    private var returnFocus: View?

    init(layout: WebWatchLayout) {
        self.layout = layout
        super.init()
        close.spokenTitle = String(localized: "Close", comment: "Button that closes a panel")
        close.onPress = { [weak self] in self?.dismiss() }
        restore.onPress = { [weak self] in self?.reset() }
        done.onPress = { [weak self] in self?.dismiss() }
        [page, title, close, restore, done].forEach(addSubview)
        page.showsIndicator = true
        rebuild()
    }

    override var canBecomeFocused: Bool { true }
    override var isFocusScope: Bool { true }
    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .default }
    override var accessibilityRole: AccessibilityRole { .dialog }
    override var accessibilityLabel: String? { WebWatchCopy.customize }
    override var preferredFocusView: View? { page }

    func present(in window: Window) {
        returnFocus = window.focusedView
        window.contentView.addSubview(self)
        frame = window.contentView.bounds
        appear.set(1, animation: .spring(response: 0.3, dampingFraction: 0.9))
        startAnimating()
        window.focus.setVisible(true)
        window.focus.focus(page, animated: false)
    }

    func dismiss() {
        guard superview != nil else { return }
        if let returnFocus, returnFocus.window != nil { window?.focus.focus(returnFocus, animated: false) }
        removeFromSuperview()
        onDismiss?()
    }

    private func change(_ mutate: (inout WebWatchLayout) -> Void) {
        mutate(&layout)
        layout = layout.sanitized()
        rebuild()
        onChange?(layout)
    }

    private func reset() {
        layout = WebWatchLayout.standard(desk: Theme.current.density == .desk).sanitized()
        rebuild()
        onChange?(layout)
    }

    // MARK: Rows

    private func rebuild() {
        var made: [View] = []
        let show = WebWatchSwitchRow(title: WebWatchCopy.show, isOn: layout.isShown) { [weak self] isOn in
            self?.change { $0.isShown = isOn }
        }
        made.append(show)
        made.append(WebWatchChoiceRow(title: WebWatchCopy.side, options: [WebWatchCopy.left, WebWatchCopy.right],
                                      selected: layout.side == .left ? 0 : 1) { [weak self] index in
            self?.change { $0.side = index == 0 ? .left : .right }
        })
        let widths: [Float] = [340, 400, 500]
        let selected = widths.firstIndex { abs($0 - layout.width) < 1 } ?? 1
        made.append(WebWatchChoiceRow(title: WebWatchCopy.width, options: [WebWatchCopy.narrow, WebWatchCopy.regular, WebWatchCopy.wide],
                                      selected: selected) { [weak self] index in
            self?.change { $0.setWidth(widths[index]) }
        })
        made.append(WebWatchSectionTitle(title: WebWatchCopy.title))
        for (index, placement) in layout.panels.enumerated() {
            let row = WebWatchPanelRow(placement: placement, isFirst: index == 0, isLast: index == layout.panels.count - 1)
            row.onMoveUp = { [weak self] in self?.change { $0.move(placement.panel, by: -1) } }
            row.onMoveDown = { [weak self] in self?.change { $0.move(placement.panel, by: 1) } }
            row.onToggle = { [weak self] in self?.change { $0.setShown(!placement.isShown, for: placement.panel) } }
            row.onOpen = { [weak self] in self?.change { $0.toggleExpanded(placement.panel) } }
            made.append(row)
        }
        sections = made
        page.setSections(made)
        page.setNeedsLayout()
        setNeedsLayout()
    }

    /// Where the sheet's card stands and how tall it is: as tall as its rows want, never past the window.
    private func cardRect() -> Rect {
        let metrics = Theme.current.metrics
        let width = min(metrics.tv(1080), bounds.width - metrics.tv(120))
        let padding = metrics.tv(44)
        let footer = metrics.primaryControlHeight + padding
        let header = Theme.current.type.title3.size + metrics.tv(20)
        let content = sections.reduce(Float(0)) { $0 + $1.sizeThatFits(Size(width: width, height: 0)).height }
        let height = min(header + content + padding * 2 + footer, bounds.height - metrics.tv(120))
        return Rect(x: ((bounds.width - width) / 2).rounded(), y: ((bounds.height - height) / 2).rounded(), width: width, height: height)
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let panel = cardRect()
        let padding = metrics.tv(44)
        let footer = metrics.primaryControlHeight + padding
        let side = metrics.plainControlHeight
        title.frame = Rect(x: panel.minX + padding, y: panel.minY + padding, width: panel.width - padding * 2 - side - metrics.tv(16),
                           height: Theme.current.type.title3.size)
        close.frame = Rect(x: panel.maxX - padding - side, y: panel.minY + padding - metrics.tv(6), width: side, height: side)
        page.frame = Rect(x: panel.minX, y: panel.minY + padding + title.frame.height + metrics.tv(20),
                          width: panel.width, height: max(panel.height - padding * 2 - title.frame.height - metrics.tv(20) - footer, 1))
        let doneSize = done.sizeThatFits(Size(width: panel.width, height: metrics.primaryControlHeight))
        done.frame = Rect(x: panel.maxX - padding - doneSize.width, y: panel.maxY - padding - metrics.primaryControlHeight,
                          width: doneSize.width, height: metrics.primaryControlHeight)
        let restoreSize = restore.sizeThatFits(Size(width: panel.width, height: metrics.primaryControlHeight))
        restore.frame = Rect(x: panel.minX + padding, y: panel.maxY - padding - metrics.primaryControlHeight,
                             width: restoreSize.width, height: metrics.primaryControlHeight)
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = appear.advance(dt)
        alpha = appear.value
        setNeedsDisplay()
        return moving
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        context.fill(bounds, color: Color.black.withAlpha(0.55 * appear.value))
        GlassStyle.frostedSheet(in: cardRect(), radius: Theme.current.metrics.radiusL, scale: scale, dark: true, veil: 0.9, context: &context)
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        if !cardRect().contains(point) { dismiss() }
        return true
    }

    /// The wheel over the sheet scrolls its list, or nothing, but never reaches the picture under it.
    override func scrolled(_ event: ScrollEvent) -> Bool { true }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.key == .escape || event.key == .back else { return false }
        dismiss()
        return true
    }
}

/// A heading in the sheet's list.
@MainActor
private final class WebWatchSectionTitle: View {
    let title: String
    private let label: Label

    init(title: String) {
        self.title = title
        label = Label(title.uppercased(), font: Theme.current.type.eyebrow, color: Theme.current.palette.labelSecondary, maxLines: 1)
        super.init()
        addSubview(label)
    }

    private var inset: Float { Theme.current.metrics.tv(44) }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: Theme.current.metrics.tv(76))
    }

    override func layoutSubviews() {
        label.frame = Rect(x: inset, y: bounds.height - Theme.current.metrics.tv(30), width: max(bounds.width - inset * 2, 1), height: Theme.current.metrics.tv(24))
    }
}

/// A setting that is on or off, as a switch.
@MainActor
private final class WebWatchSwitchRow: View {
    let title: String
    var isOn: Bool
    var onToggle: ((Bool) -> Void)?
    private var hover = Animated(0)
    private var focus = Animated(0)
    private let label: Label

    init(title: String, isOn: Bool, onToggle: @escaping (Bool) -> Void) {
        self.title = title
        self.isOn = isOn
        self.onToggle = onToggle
        label = Label(title, font: Theme.current.type.body, color: Theme.current.palette.label, maxLines: 1)
        super.init()
        addSubview(label)
    }

    override var canBecomeFocused: Bool { true }
    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .pointer }
    override var accessibilityRole: AccessibilityRole { .button }
    override var accessibilityLabel: String? { title }
    override var accessibilityValue: String? { Strings.lookup(isOn ? "On" : "Off") }

    private var inset: Float { Theme.current.metrics.tv(44) }
    private var track: Size { Size(width: Theme.current.metrics.tv(88), height: Theme.current.metrics.tv(50)) }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: Theme.current.metrics.tv(88))
    }

    override func layoutSubviews() {
        label.frame = Rect(x: inset, y: (bounds.height - Theme.current.metrics.tv(30)) / 2, width: max(bounds.width - inset * 2 - track.width - inset, 1),
                           height: Theme.current.metrics.tv(30))
    }

    override func draw(_ context: inout DrawContext) {
        let theme = Theme.current
        let metrics = theme.metrics
        let plate = Rect(x: metrics.tv(24), y: metrics.tv(6), width: bounds.width - metrics.tv(48), height: bounds.height - metrics.tv(12))
        if hover.value > 0.01 || focus.value > 0.01 {
            context.fill(plate, radius: metrics.tv(14), color: theme.palette.label.withAlpha(0.06 * max(hover.value, focus.value)))
        }
        if focus.value > 0.01 {
            context.stroke(plate, radius: metrics.tv(14), width: max(1.5, 2 / (window?.scale ?? 1)), color: theme.palette.accent.withAlpha(focus.value))
        }
        let rect = Rect(x: bounds.maxX - inset - track.width, y: (bounds.height - track.height) / 2, width: track.width, height: track.height)
        context.fill(rect, radius: rect.height / 2, color: isOn ? theme.palette.accent : theme.palette.label.withAlpha(0.22))
        let knob = rect.height - metrics.tv(8)
        let x = isOn ? rect.maxX - knob - metrics.tv(4) : rect.minX + metrics.tv(4)
        context.fill(Rect(x: x, y: rect.midY - knob / 2, width: knob, height: knob), radius: knob / 2, color: Color.white)
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [hover.advance(dt), focus.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    override func pointerEntered() {
        hover.set(1, animation: .fade)
        startAnimating()
    }

    override func pointerExited() {
        hover.set(0, animation: .fade)
        startAnimating()
    }

    override func focusDidChange(focused: Bool, animated: Bool) {
        focus.set(focused ? 1 : 0, animation: .fade)
        startAnimating()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary else { return false }
        flip()
        return true
    }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.key == .return || event.key == .keypadEnter || event.key == .space else { return false }
        flip()
        return true
    }

    private func flip() {
        isOn.toggle()
        onToggle?(isOn)
        setNeedsDisplay()
    }
}

/// A setting with a few options, chosen in place.
@MainActor
private final class WebWatchChoiceRow: View {
    let title: String
    let options: [String]
    var selected: Int
    var onChoose: ((Int) -> Void)?
    private var hover = Animated(0)
    private var focus = Animated(0)
    private var pressed: Int?
    private let label: Label

    init(title: String, options: [String], selected: Int, onChoose: @escaping (Int) -> Void) {
        self.title = title
        self.options = options
        self.selected = selected
        self.onChoose = onChoose
        label = Label(title, font: Theme.current.type.body, color: Theme.current.palette.label, maxLines: 1)
        super.init()
        addSubview(label)
    }

    override var canBecomeFocused: Bool { true }
    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .pointer }
    override var accessibilityRole: AccessibilityRole { .button }
    override var accessibilityLabel: String? { title }
    override var accessibilityValue: String? { options.indices.contains(selected) ? options[selected] : nil }

    private var inset: Float { Theme.current.metrics.tv(44) }
    private var segmentHeight: Float { Theme.current.metrics.tv(58) }

    private func segmentWidths() -> [Float] {
        let scale = window?.scale ?? 1
        return options.map { option in
            TextLayout(option, font: Theme.current.type.footnote, maxLines: 1, scale: scale).size.width + Theme.current.metrics.tv(34)
        }
    }

    private var segmentsWidth: Float { segmentWidths().reduce(0, +) + Theme.current.metrics.tv(8) }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: Theme.current.metrics.tv(88))
    }

    private func segments() -> Rect {
        Rect(x: bounds.maxX - inset - segmentsWidth, y: (bounds.height - segmentHeight) / 2, width: segmentsWidth, height: segmentHeight)
    }

    override func layoutSubviews() {
        label.frame = Rect(x: inset, y: (bounds.height - Theme.current.metrics.tv(30)) / 2, width: max(bounds.width - inset * 2 - segmentsWidth - inset, 1),
                           height: Theme.current.metrics.tv(30))
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        let plate = Rect(x: metrics.tv(24), y: metrics.tv(6), width: bounds.width - metrics.tv(48), height: bounds.height - metrics.tv(12))
        if hover.value > 0.01 || focus.value > 0.01 {
            context.fill(plate, radius: metrics.tv(14), color: theme.palette.label.withAlpha(0.06 * max(hover.value, focus.value)))
        }
        if focus.value > 0.01 {
            context.stroke(plate, radius: metrics.tv(14), width: max(1.5, 2 / scale), color: theme.palette.accent.withAlpha(focus.value))
        }
        let row = segments()
        context.fill(row, radius: row.height / 2, color: theme.palette.label.withAlpha(0.10))
        var x = row.minX + metrics.tv(4)
        for (index, option) in options.enumerated() {
            let width = segmentWidths()[index]
            let segment = Rect(x: x, y: row.minY + metrics.tv(4), width: width, height: row.height - metrics.tv(8))
            if index == selected {
                context.fill(segment, radius: segment.height / 2, color: theme.palette.accent)
            } else if pressed == index {
                context.fill(segment, radius: segment.height / 2, color: theme.palette.label.withAlpha(0.12))
            }
            let layout = TextLayout(option, font: theme.type.footnote, maxWidth: width, maxLines: 1, scale: scale)
            context.text(layout, at: Point(x: segment.midX - layout.size.width / 2, y: segment.midY - layout.size.height / 2),
                         color: index == selected ? theme.palette.onAccent : theme.palette.label)
            x += width
        }
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [hover.advance(dt), focus.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    override func pointerEntered() {
        hover.set(1, animation: .fade)
        startAnimating()
    }

    override func pointerExited() {
        hover.set(0, animation: .fade)
        startAnimating()
    }

    override func focusDidChange(focused: Bool, animated: Bool) {
        focus.set(focused ? 1 : 0, animation: .fade)
        startAnimating()
    }

    private func segment(at point: Point) -> Int? {
        let row = segments()
        guard row.contains(point) else { return nil }
        var x = row.minX + Theme.current.metrics.tv(4)
        for (index, width) in segmentWidths().enumerated() {
            if point.x >= x, point.x <= x + width { return index }
            x += width
        }
        return nil
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary, let index = segment(at: point) else { return false }
        pressed = index
        setNeedsDisplay()
        return true
    }

    override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard button == .primary else { return }
        if let pressed, inside, segment(at: point) == pressed {
            selected = pressed
            onChoose?(pressed)
        }
        self.pressed = nil
        setNeedsDisplay()
    }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        switch event.key {
        case .left:
            selected = max(selected - 1, 0)
        case .right:
            selected = min(selected + 1, options.count - 1)
        case .return, .keypadEnter, .space:
            onChoose?(selected)
            return true
        default:
            return false
        }
        onChoose?(selected)
        setNeedsDisplay()
        return true
    }
}

/// One panel of the sheet's list: its place in the rail, its name, whether it shows and whether it opens.
@MainActor
private final class WebWatchPanelRow: View {
    let placement: WebWatchLayout.Placement
    let isFirst: Bool
    let isLast: Bool
    var onMoveUp: (() -> Void)?
    var onMoveDown: (() -> Void)?
    var onToggle: (() -> Void)?
    var onOpen: (() -> Void)?
    private let up = ButtonView(style: .plain, title: nil, symbol: "arrow.up")
    private let down = ButtonView(style: .plain, title: nil, symbol: "arrow.down")
    private let eye = ButtonView(style: .plain, title: nil, symbol: "eye")
    private let label: Label
    private var hover = Animated(0)

    init(placement: WebWatchLayout.Placement, isFirst: Bool, isLast: Bool) {
        self.placement = placement
        self.isFirst = isFirst
        self.isLast = isLast
        label = Label(WebWatchCopy.title(of: placement.panel), font: Theme.current.type.body,
                      color: placement.isShown ? Theme.current.palette.label : Theme.current.palette.labelTertiary, maxLines: 1)
        super.init()
        up.isEnabled = !isFirst
        down.isEnabled = !isLast
        eye.symbol = placement.isShown ? "eye" : "eye.slash"
        up.spokenTitle = String(localized: "Move Up", comment: "Button that moves a panel up in the rail")
        down.spokenTitle = String(localized: "Move Down", comment: "Button that moves a panel down in the rail")
        eye.spokenTitle = placement.isShown ? WebWatchCopy.hidePanel : WebWatchCopy.showPanel
        up.onPress = { [weak self] in self?.onMoveUp?() }
        down.onPress = { [weak self] in self?.onMoveDown?() }
        eye.onPress = { [weak self] in self?.onToggle?() }
        [up, down, eye, label].forEach(addSubview)
    }

    private var inset: Float { Theme.current.metrics.tv(44) }
    private var side: Float { Theme.current.metrics.tv(56) }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: Theme.current.metrics.tv(88))
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        up.frame = Rect(x: inset, y: (bounds.height - side) / 2, width: side, height: side)
        down.frame = Rect(x: inset + side, y: (bounds.height - side) / 2, width: side, height: side)
        eye.frame = Rect(x: bounds.maxX - inset - side, y: (bounds.height - side) / 2, width: side, height: side)
        label.frame = Rect(x: inset + side * 2 + metrics.tv(16), y: (bounds.height - metrics.tv(30)) / 2,
                           width: max(bounds.width - inset * 2 - side * 3 - metrics.tv(56), 1), height: metrics.tv(30))
    }

    /// Whether the panel opens, beside its name, so the sheet says what a click on the name does.
    override func draw(_ context: inout DrawContext) {
        let metrics = Theme.current.metrics
        if hover.value > 0.01 {
            let plate = Rect(x: metrics.tv(24), y: metrics.tv(6), width: bounds.width - metrics.tv(48), height: bounds.height - metrics.tv(12))
            context.fill(plate, radius: metrics.tv(14), color: Theme.current.palette.label.withAlpha(0.05 * hover.value))
        }
        let side = metrics.tv(26)
        let chevron: Symbol = placement.isExpanded ? "chevron.up" : "chevron.down"
        let rect = Rect(x: label.frame.maxX + metrics.tv(8), y: (bounds.height - side) / 2, width: side, height: side)
        context.symbol(chevron, in: rect, color: Theme.current.palette.labelTertiary)
    }

    override func pointerEntered() {
        hover.set(1, animation: .fade)
        startAnimating()
    }

    override func pointerExited() {
        hover.set(0, animation: .fade)
        startAnimating()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary, label.frame.contains(point) else { return false }
        onOpen?()
        return true
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = hover.advance(dt)
        setNeedsDisplay()
        return moving
    }
}
