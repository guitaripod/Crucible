import Foundation
import Kiln

/// Liquid Glass recipes for controls, with the opaque raised surface under Reduce Transparency.
@MainActor
public enum GlassStyle {
    /// Text on glass of `tone` (0 dark glass, 1 light glass): light labels on dark glass, dark on light.
    public static func label(tone: Float) -> Color {
        Color(hex: 0xF6F3EF).mixed(with: Color(hex: 0x1A1816), amount: tone)
    }

    /// The destructive red for a label on glass: lighter on dark glass and deeper on light glass, so Delete reads over a
    /// warm backdrop where the palette's red sits too close to the glass in brightness.
    public static func destructiveLabel(tone: Float) -> Color {
        Color(hex: 0xFF8A80).mixed(with: Color(hex: 0xC4161C), amount: tone)
    }

    public static func secondaryLabel(tone: Float) -> Color {
        Color(hex: 0xF6F3EF, srgbAlpha: 0.68).mixed(with: Color(hex: 0x1A1816, srgbAlpha: 0.66), amount: tone)
    }

    /// A frosted sheet for desktop chrome that sits over pictures (a menu, the player's control bar): glass with only a hint
    /// of refraction at its rim, so it never bends the text behind it into its edge, a veil of `veil` in the sheet's own
    /// colour that keeps what is on it legible over any frame, a hairline edge and a floating shadow. Under Reduce
    /// Transparency, an opaque raised surface.
    public static func frostedSheet(in rect: Rect, radius: Float, scale: Float, dark: Bool, veil: Float, context: inout DrawContext) {
        let theme = Theme.current
        let metrics = theme.metrics
        if theme.reduceTransparency {
            context.fill(rect, radius: radius, color: dark ? Color(hex: 0x1C1A18) : theme.palette.surfaceRaised)
        } else {
            var element = LiquidGlass(
                primary: .init(centerX: rect.midX, centerY: rect.midY, halfWidth: rect.width / 2, halfHeight: rect.height / 2, radius: radius),
                lightX: rect.midX, lightY: rect.minY - rect.height
            )
            element.rimWidth = metrics.tv(5)
            element.refraction = metrics.tv(2)
            element.dispersion = 0
            element.tone = dark ? 0 : 1
            element.shadowOpacity = 0.34
            element.shadowOffsetY = metrics.tv(12)
            element.shadowRadius = metrics.tv(30)
            context.glass(element)
            context.fill(rect, radius: radius, color: dark ? Color(hex: 0x1C1A18, srgbAlpha: veil) : Color(hex: 0xF6F3EF, srgbAlpha: veil))
        }
        context.stroke(rect, radius: radius, width: 1 / max(scale, 1), color: dark ? Color.white.withAlpha(0.12) : Color.black.withAlpha(0.10))
    }

    /// A glass capsule (or rounded rectangle) filling `rect`, lit from `light`.
    public static func capsule(in rect: Rect, radius: Float? = nil, light: Point, press: Float = 0, pill: Rect? = nil,
                               floating: Bool = false, tone: Float? = nil, context: inout DrawContext) {
        let theme = Theme.current
        let cornerRadius = radius ?? rect.height / 2
        if theme.reduceTransparency {
            context.fill(rect, radius: cornerRadius, color: theme.palette.surfaceRaised)
            if let pill { context.fill(pill, radius: pill.height / 2, color: theme.palette.surfaceHigh) }
            return
        }
        var element = LiquidGlass(
            primary: .init(centerX: rect.midX, centerY: rect.midY, halfWidth: rect.width / 2, halfHeight: rect.height / 2, radius: cornerRadius),
            lightX: light.x, lightY: light.y
        )
        let metrics = theme.metrics
        element.rimWidth = min(metrics.tv(22), rect.height * 0.32)
        element.refraction = min(metrics.tv(18), rect.height * 0.22)
        element.press = press
        element.tone = tone
        element.shadowOpacity = floating ? 0.28 : 0.12
        element.shadowOffsetY = floating ? metrics.tv(10) : metrics.tv(3)
        element.shadowRadius = floating ? metrics.tv(26) : metrics.tv(8)
        if let pill {
            element.pill = .init(centerX: pill.midX, centerY: pill.midY, halfWidth: pill.width / 2, halfHeight: pill.height / 2, radius: pill.height / 2)
        }
        context.glass(element)
    }
}

/// Light or dark glass for one element, flipped with hysteresis from the luminance behind it, so the glass and its label
/// change together and never flicker over moving video.
@MainActor
public struct GlassTone {
    public private(set) var animated = Animated(0)
    private var isLight = false

    public init() {}

    public var value: Float { animated.value }

    /// Reads what lies under `rect`; returns whether the tone flipped (the owner then animates).
    public mutating func update(_ context: DrawContext, rect: Rect) -> Bool {
        guard let luminance = context.backdropLuminance(of: rect) else { return false }
        let light = isLight ? luminance > 0.28 : luminance > 0.42
        guard light != isLight else { return false }
        isLight = light
        animated.set(light ? 1 : 0, animation: .fade)
        return true
    }

    /// Reads the tone for text on glass whose panel reads `panel`: the text turns dark with the panel, and also where a bright
    /// patch (glare in a picture) lies right under it while the panel as a whole reads dark. Returns whether it flipped.
    public mutating func update(_ context: DrawContext, rect: Rect, on panel: GlassTone) -> Bool {
        guard let luminance = context.backdropLuminance(of: rect) else { return false }
        let glare = isLight ? luminance > 0.5 : luminance > 0.62
        let light = panel.isLight || glare
        guard light != isLight else { return false }
        isLight = light
        animated.set(light ? 1 : 0, animation: .fade)
        return true
    }

    public mutating func advance(_ dt: Float) -> Bool { animated.advance(dt) }
}

/// A button (`TVButton`): primary is the filled ember pill, glass the Liquid Glass capsule, plain a tinted text button,
/// and a chip a glass or ember capsule that shows a selection. Focused glass turns into the light pill with dark text
/// that tvOS 26 draws; the pointer lifts it and the light follows the pointer across the glass.
@MainActor
public final class ButtonView: View {
    public enum Style: Hashable, Sendable {
        case primary, glass, plain
        case chip(selected: Bool)
    }

    public var style: Style { didSet { if style != oldValue { setNeedsLayout(); setNeedsDisplay() } } }
    public var title: String? { didSet { if title != oldValue { superview?.setNeedsLayout(); setNeedsDisplay() } } }
    public var symbol: Symbol? { didSet { if symbol != oldValue { superview?.setNeedsLayout(); setNeedsDisplay() } } }
    public var symbolTrailing: Bool
    /// Drawn faint while not selected (a season the server lacks).
    public var isDimmed = false { didSet { setNeedsDisplay() } }
    public var isEnabled = true { didSet { setNeedsDisplay() } }
    /// The colour a primary button and a selected chip are filled with (Discover's Trakt purple); nil keeps the app's accent.
    public var tint: Color? { didSet { if tint != oldValue { setNeedsDisplay() } } }
    /// The title is drawn out of focus; `spokenTitle` then says what it is.
    public var isTitleBlurred = false { didSet { if isTitleBlurred != oldValue { setNeedsDisplay() } } }
    /// Labelled in the destructive red (Delete, Sign Out, Stop Stream).
    public var isDestructive = false { didSet { setNeedsDisplay() } }
    public var onPress: (() -> Void)?
    public var onContextMenu: ((Point?) -> Void)?
    /// Moves the button about its row by hand, when it can.
    weak var arranger: Arranger?
    /// Picked up to be moved, drawn as the light pill whether or not the keyboard has the focus.
    var isCarried = false { didSet { if isCarried != oldValue { updateLift() } } }
    /// Holding the button down, with the pointer, Enter or a gamepad's A; it then does not press it.
    public var onHold: (() -> Void)?

    private var holding: Task<Void, Never>?
    private static let holdDelay = Duration.milliseconds(420)
    private var lift = Animated(0)
    private var tone = GlassTone()
    private var focus = Animated(0)
    private var hover = Animated(0)
    private var press = Animated(0)
    private var light = Point(x: 0, y: 0)
    private var pressedByPointer = false

    public init(style: Style, title: String?, symbol: Symbol? = nil, symbolTrailing: Bool = false) {
        self.style = style
        self.title = title
        self.symbol = symbol
        self.symbolTrailing = symbolTrailing
        super.init()
    }

    /// What a screen reader reads after the label: what pressing the button does when its title does not say.
    public var hint: String?
    /// The name read for a button that shows only a symbol, and its tooltip.
    public var spokenTitle: String?
    /// The key that does the same, added to the tooltip ("Mark Watched (W)").
    public var shortcut: String?

    /// A symbol-only button's name, or any button's name with its key when it has one.
    public override func tooltip(at point: Point) -> String? {
        if isTitleBlurred { return spokenTitle }
        let name = title.flatMap { $0.isEmpty ? nil : $0 } ?? spokenTitle
        guard let name else { return nil }
        if let shortcut { return "\(name) (\(shortcut))" }
        return title?.isEmpty == false ? nil : name
    }

    public override var canBecomeFocused: Bool { isEnabled }
    public override var accessibilityLabel: String? { isTitleBlurred ? spokenTitle : title ?? spokenTitle }
    public override var accessibilityHint: String? { hint }
    public override var accessibilityIsSelected: Bool? {
        if case .chip(let selected) = style { return selected }
        return nil
    }
    public override var overdraw: Float { Theme.current.metrics.tv(40) }

    private var font: Font {
        switch style {
        case .primary, .glass, .plain: Theme.current.type.control
        case .chip: Theme.current.type.cardTitle
        }
    }

    private var height: Float {
        let metrics = Theme.current.metrics
        switch style {
        case .primary, .glass: return metrics.primaryControlHeight
        case .chip: return metrics.chipHeight
        case .plain: return metrics.plainControlHeight
        }
    }

    private var inset: Float {
        let metrics = Theme.current.metrics
        switch style {
        case .primary, .glass: return metrics.controlInset
        case .chip: return metrics.chipInset
        case .plain: return metrics.plainControlInset
        }
    }

    private var rasterScale: Float { window?.scale ?? 1 }

    private var titleLayout: TextLayout? {
        guard let title, !title.isEmpty else { return nil }
        return TextLayout(title, font: font, maxWidth: max(frame.width - inset * 2 - symbolWidth, 1), scale: rasterScale).blurred(isTitleBlurred)
    }

    private var symbolSize: Float { font.size * 1.05 }
    private var symbolWidth: Float { symbol == nil ? 0 : symbolSize + (title == nil ? 0 : Theme.current.metrics.tv(16)) }

    public override func sizeThatFits(_ size: Size) -> Size {
        let text = title.map { TextLayout($0, font: font, scale: rasterScale).size.width } ?? 0
        let width = (text + symbolWidth + inset * 2).rounded(.up)
        return Size(width: title == nil ? height : max(width, height), height: height)
    }

    // MARK: Interaction

    private var isLifted: Bool { (isFocused && (window?.isFocusVisible ?? false)) || isHovered }

    /// Keyboard focus turns glass into the light pill; the pointer only lifts it and lights the glass under it, so the
    /// pill never chases the mouse.
    private func updateLift() {
        let focused = isCarried || isFocused && (window?.isFocusVisible ?? false)
        lift.set(isLifted || isCarried ? 1 : 0, animation: .focus)
        focus.set(focused ? 1 : 0, animation: .focus)
        hover.set(isHovered && !focused ? 1 : 0, animation: .focus)
        startAnimating()
    }

    public override func focusDidChange(focused: Bool, animated: Bool) { updateLift() }
    public override func focusVisibilityDidChange(_ visible: Bool) { if isFocused { updateLift() } }
    public override func pointerEntered() { updateLift() }

    public override func pointerExited() {
        pressedByPointer = false
        press.set(0, animation: .press)
        updateLift()
    }

    public override func pointerMoved(to point: Point) {
        light = point
        setNeedsDisplay()
    }

    public override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard isEnabled else { return true }
        if button == .secondary, let onContextMenu {
            onContextMenu(point)
            return true
        }
        guard button == .primary else { return false }
        pressedByPointer = true
        press.set(1, animation: .press)
        startAnimating()
        arranger?.pressed(self, at: transformToWindow.apply(point))
        waitForHold()
        return true
    }

    public override func pointerDragged(to point: Point) {
        arranger?.dragged(to: transformToWindow.apply(point))
    }

    public override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard button == .primary else { return }
        press.set(0, animation: .press)
        startAnimating()
        holding?.cancel()
        let wasHeld = arranger?.released() ?? false
        if pressedByPointer && inside && isEnabled && !wasHeld { onPress?() }
        pressedByPointer = false
    }

    /// Runs `onHold` once the pointer has rested on the button long enough, which uses the press up.
    private func waitForHold() {
        guard onHold != nil else { return }
        holding?.cancel()
        holding = Task { [weak self] in
            try? await Task.sleep(for: Self.holdDelay)
            guard !Task.isCancelled, let self, self.pressedByPointer else { return }
            self.pressedByPointer = false
            self.onHold?()
        }
    }

    public override var takesHold: Bool { isEnabled && (onHold != nil || arranger?.canHold(self) == true) }

    public override func heldDown() {
        if let onHold { onHold() } else { arranger?.held(self) }
    }

    public override func activate() {
        guard isEnabled else { return }
        if let arranger, arranger.isArranging, arranger.takes(self) { return arranger.toggle(self) }
        press.reset(1)
        press.set(0, animation: .press)
        startAnimating()
        onPress?()
    }

    public override func showContextMenu(at point: Point?) -> Bool {
        guard let onContextMenu else { return false }
        onContextMenu(point)
        return true
    }

    public override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [lift.advance(dt), focus.advance(dt), hover.advance(dt), press.advance(dt), tone.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    // MARK: Drawing

    public override func draw(_ context: inout DrawContext) {
        let palette = Theme.current.palette
        let metrics = Theme.current.metrics
        let rect = bounds
        let scale = (1 + (metrics.focusScale - 1) * lift.value) * (1 - (1 - metrics.pressedScale) * press.value)
        let lightPoint = isHovered ? light : Point(x: rect.midX, y: rect.minY - rect.height)
        let faded: Float = !isEnabled ? 0.4 : (isDimmed && style != .chip(selected: true)) ? 0.5 : 1
        context.faded(faded) { inner in
            inner.transformed(scale: scale, about: rect.center) { drawn in
                let foreground: Color
                switch style {
                case .primary, .chip(selected: true):
                    if lift.value > 0.01 {
                        drawn.shadow(rect, radius: rect.height / 2, blur: metrics.focusShadowRadius * 0.6, offsetY: metrics.focusShadowOffset * 0.5,
                                     opacity: 0.4 * lift.value)
                    }
                    drawn.fill(rect, radius: rect.height / 2, color: tint ?? palette.accent)
                    drawn.glow(in: rect, radius: rect.height / 2, center: lightPoint, glowRadius: rect.width * 0.8,
                               color: Color.white.withAlpha(0.18 * lift.value + 0.1 * press.value))
                    foreground = tint == nil ? palette.onAccent : .white
                case .glass, .chip(selected: false):
                    if tone.update(drawn, rect: rect) { startAnimating() }
                    GlassStyle.capsule(in: rect, light: lightPoint, press: press.value + 0.5 * hover.value, tone: tone.value, context: &drawn)
                    if focus.value > 0.01 {
                        drawn.fill(rect, radius: rect.height / 2, color: palette.focusFill.withAlpha(focus.value))
                    }
                    foreground = isDestructive ? palette.destructive : GlassStyle.label(tone: tone.value).mixed(with: palette.onFocusFill, amount: focus.value)
                case .plain:
                    if lift.value > 0.01 {
                        drawn.fill(rect, radius: rect.height / 2, color: palette.label.withAlpha(0.12 * lift.value))
                    }
                    foreground = tint ?? palette.accentText
                }
                drawLabel(in: rect, color: foreground, context: &drawn)
            }
        }
    }

    private func drawLabel(in rect: Rect, color: Color, context: inout DrawContext) {
        let layout = titleLayout
        let textWidth = layout?.size.width ?? 0
        let total = textWidth + symbolWidth
        var x = ((rect.width - total) / 2 * rasterScale).rounded() / rasterScale
        let gap = Theme.current.metrics.tv(16)
        if let symbol, !symbolTrailing {
            context.symbol(symbol, in: Rect(x: x, y: rect.midY - symbolSize / 2, width: symbolSize, height: symbolSize), color: color)
            x += symbolSize + (layout == nil ? 0 : gap)
        }
        if let layout {
            let y = ((rect.height - layout.size.height) / 2 * rasterScale).rounded() / rasterScale
            context.text(layout, at: Point(x: x, y: y), color: color)
            x += layout.size.width + gap
        }
        if let symbol, symbolTrailing {
            let small = symbolSize * 0.8
            context.symbol(symbol, in: Rect(x: x, y: rect.midY - small / 2, width: small, height: small), color: color)
        }
    }
}

/// A row of chips (filters, seasons, recent searches) that wraps onto further lines where the width ends, so every chip is in
/// reach of a mouse without scrolling sideways. With `allowArranging` the viewer puts them in another order (`Arranger`), and
/// Done and Reset Order stand after them meanwhile.
@MainActor
public final class ChipRowView: View {
    public struct Chip: Hashable, Sendable {
        public var id: String
        public var title: String
        public var symbol: Symbol?
        public var isSelected: Bool
        public var isDimmed: Bool
        /// The title is drawn out of focus, and this said and shown on hover in its place.
        public var coveredName: String?
        /// A chip that opens a menu carries a trailing chevron as its only image (`TVButton.menuButton`).
        public var opensMenu: Bool

        public init(id: String, title: String, symbol: Symbol? = nil, isSelected: Bool = false, isDimmed: Bool = false, opensMenu: Bool = false) {
            self.id = id
            self.title = title
            self.symbol = symbol
            self.isSelected = isSelected
            self.isDimmed = isDimmed
            self.opensMenu = opensMenu
        }
    }

    public var onSelect: ((Chip) -> Void)?
    /// A right click or the Menu key on a chip, with where to anchor a menu; nil leaves chips without one.
    public var onContextMenu: ((Chip, Point?) -> Void)?
    /// The colour selected chips are filled with, given to every chip it holds; nil keeps the app's accent.
    public var tint: Color? {
        didSet {
            guard tint != oldValue else { return }
            for button in buttons.values { button.tint = tint }
        }
    }
    /// Whether the chips stand in an order of the viewer's own, so Reset Order shows while they are arranged.
    public var isCustomized: () -> Bool = { false }
    /// Arranging started or ended.
    public var onArranging: ((Bool) -> Void)?
    private var chips: [Chip] = []
    private var buttons: [String: ButtonView] = [:]
    private let doneButton = ButtonView(style: .chip(selected: true), title: nil, symbol: "checkmark")
    private let resetButton = ButtonView(style: .chip(selected: false), title: nil, symbol: "arrow.counterclockwise")
    private lazy var arranger = makeArranger()

    /// Lets the viewer arrange the chips: `onMove` gets every new order of their ids, `onReset` puts the default back.
    public func allowArranging(onMove: @escaping ([String]) -> Void, onReset: @escaping () -> Void) {
        arranger.isEnabled = true
        arranger.onMove = onMove
        doneButton.title = Strings.text("Done")
        doneButton.onPress = { [weak self] in self?.endArranging() }
        resetButton.title = Strings.text("Reset Order")
        resetButton.onPress = { [weak self] in
            guard let self else { return }
            self.window?.focus.focus(self.doneButton, animated: true, reveal: false)
            onReset()
            self.arrangingChanged()
        }
        for button in buttons.values { button.arranger = arranger }
    }

    public var isArranging: Bool { arranger.isArranging }

    /// Starts arranging, with the chip `id` picked up when it is given.
    public func beginArranging(carrying id: String? = nil) { arranger.begin(carrying: id) }
    public func endArranging() { arranger.end() }

    private func makeArranger() -> Arranger {
        let arranger = Arranger(host: self, axis: .across)
        arranger.ids = { [weak self] in self?.chips.map(\.id) ?? [] }
        arranger.view = { [weak self] in self?.buttons[$0] }
        arranger.apply = { [weak self] in self?.stand($0) }
        arranger.onChange = { [weak self] in self?.arrangingChanged() }
        return arranger
    }

    private func stand(_ order: [String]) {
        let known = Dictionary(uniqueKeysWithValues: chips.map { ($0.id, $0) })
        chips = order.compactMap { known[$0] }
        setNeedsLayout()
    }

    /// Shows the chips as arranging has them: the carried one marked, every menu chevron gone, Done and Reset Order after them.
    private func arrangingChanged() {
        let arranging = arranger.isArranging
        let hadFocus = doneButton.isFocused || resetButton.isFocused
        for (button, shown) in [(doneButton, arranging), (resetButton, arranging && isCustomized())] {
            if shown, button.superview == nil { addSubview(button) }
        }
        if !arranging, hadFocus, let target = preferredFocusView { window?.focus.focus(target, animated: true, reveal: false) }
        if !arranging { doneButton.removeFromSuperview() }
        if !arranging || !isCustomized() { resetButton.removeFromSuperview() }
        chips.forEach(dress)
        setNeedsLayout()
        superview?.setNeedsLayout()
        if arranging != wasArranging {
            wasArranging = arranging
            onArranging?(arranging)
        }
    }

    private var wasArranging = false

    public override func keyPressed(_ event: KeyEvent) -> Bool { arranger.keyPressed(event) }

    public override func descendantFocusDidChange(to view: View?) {
        if let view, !view.isDescendant(of: self) { arranger.end() }
    }

    public override func advanceAnimations(_ dt: Float) -> Bool { arranger.advance(dt) }

    public override var remembersFocus: Bool { true }
    public override var preferredFocusView: View? {
        chips.first(where: \.isSelected).flatMap { buttons[$0.id] } ?? chips.first.flatMap { buttons[$0.id] }
    }

    /// Where a chip sits in the window, for a menu to open from it.
    public func frameInWindow(of id: String) -> Rect? {
        buttons[id]?.frameInWindow
    }

    public func setChips(_ newChips: [Chip]) {
        chips = newChips
        var next: [String: ButtonView] = [:]
        for chip in newChips {
            let button = buttons[chip.id] ?? ButtonView(style: .chip(selected: chip.isSelected), title: chip.title, symbol: chip.symbol)
            buttons[chip.id] = button
            dress(chip)
            button.tint = tint
            button.arranger = arranger.isEnabled ? arranger : nil
            button.onPress = { [weak self] in self?.onSelect?(chip) }
            button.onContextMenu = onContextMenu == nil ? nil : { [weak self, weak button] point in
                guard let self, let button else { return }
                let frame = button.frameInWindow
                self.onContextMenu?(chip, point ?? Point(x: frame.minX, y: frame.maxY))
            }
            if button.superview == nil { addSubview(button) }
            next[chip.id] = button
        }
        for (id, button) in buttons where next[id] == nil { button.removeFromSuperview() }
        buttons = next
        setNeedsLayout()
    }

    /// Gives a chip's button its look: its own, or while arranging one that says whether it is picked up.
    private func dress(_ chip: Chip) {
        guard let button = buttons[chip.id] else { return }
        let isCarried = arranger.carriedID == chip.id
        button.isCarried = isCarried
        button.style = .chip(selected: chip.isSelected && !isCarried)
        button.title = chip.title
        button.symbol = isCarried ? "arrow.left.arrow.right" : chip.opensMenu ? (arranger.isArranging ? nil : "chevron.down") : chip.symbol
        button.symbolTrailing = chip.opensMenu && !isCarried
        button.isDimmed = chip.isDimmed
        button.isTitleBlurred = chip.coveredName != nil
        button.spokenTitle = chip.coveredName
    }

    private var padding: Float { Theme.current.metrics.tv(48) }

    private func flow(width: Float) -> FlowLayout {
        let metrics = Theme.current.metrics
        return FlowLayout(leading: pageSideMargin, width: width - pageSideMargin * 2, spacing: metrics.tv(24), lineSpacing: metrics.tv(16))
    }

    private var buttonsInOrder: [ButtonView] {
        chips.compactMap { buttons[$0.id] } + [doneButton, resetButton].filter { $0.superview != nil }
    }

    /// Each chip's size, which is its own: a chip is as wide as its title, and one too wide for a line of `width` is cut to
    /// the line, its title ending in an ellipsis.
    private func chipSizes(width: Float) -> [Size] {
        let limit = Size(width: 1000, height: Theme.current.metrics.chipHeight)
        let line = max(width - pageSideMargin * 2, 1)
        return buttonsInOrder.map {
            let size = $0.sizeThatFits(limit)
            return Size(width: min(size.width, line), height: size.height)
        }
    }

    public override func sizeThatFits(_ size: Size) -> Size {
        let placed = flow(width: size.width).place(chipSizes(width: size.width))
        return Size(width: size.width, height: max(placed.height, Theme.current.metrics.chipHeight) + padding)
    }

    public override func layoutSubviews() {
        let sizes = chipSizes(width: frame.width)
        let placed = flow(width: frame.width).place(sizes)
        for (index, button) in buttonsInOrder.enumerated() {
            button.frame = Rect(x: placed.origins[index].x, y: padding / 2 + placed.origins[index].y, width: sizes[index].width, height: sizes[index].height)
        }
    }
}
