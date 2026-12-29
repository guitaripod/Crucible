import Foundation
import Kiln

/// View data of a settings-style row (`TVRowItem`): icon well, title, subtitle, value and an accessory. A toggle is a
/// row whose value reads On or Off and flips on Select, as on tvOS.
public struct RowItem: Hashable, Sendable {
    public enum Accessory: Hashable, Sendable {
        case none, chevron, checkmark
        /// A switch, on or off, that the row's activation flips (a desk's settings).
        case toggle(Bool)
        /// A desk's choice set in place: its options side by side where they fit in two fifths of the row, otherwise a
        /// pop-up button naming the chosen one that opens them as a dropdown.
        case choices([String], selected: Int?)
        /// A track filled to `fraction` (0 to 1) with its value written beside it, moved by dragging, a click along it, or Left and
        /// Right on the focused row.
        case slider(fraction: Float, text: String)
    }

    public var id: String
    public var title: String
    public var subtitle: String?
    public var value: String?
    public var symbol: Symbol?
    public var accessory: Accessory
    public var isDestructive: Bool
    public var isEnabled: Bool
    public var isStatic: Bool
    /// A service's official mark (`trakt`, `seerr`) filling the icon well in place of the symbol.
    public var brand: String?
    /// What stands in for a subtitle the viewer has blurred, for a screen reader and over the row; the subtitle itself is drawn
    /// out of focus.
    public var coveredName: String?

    /// A setting that is on or off: a switch on a desk, "On" or "Off" as the value on a couch, as tvOS Settings shows it.
    @MainActor
    public static func onOff(id: String, title: String, subtitle: String? = nil, isOn: Bool, symbol: Symbol? = nil, isEnabled: Bool = true) -> RowItem {
        if Theme.current.density == .desk {
            return RowItem(id: id, title: title, subtitle: subtitle, symbol: symbol, accessory: .toggle(isOn), isEnabled: isEnabled)
        }
        return RowItem(id: id, title: title, subtitle: subtitle, value: Strings.lookup(isOn ? "On" : "Off"), symbol: symbol, isEnabled: isEnabled)
    }

    /// A setting with a few options: chosen in place on a desk (`Accessory.choices`), the chosen one as the value with a
    /// chevron that opens them on a couch.
    @MainActor
    public static func choice(id: String, title: String, subtitle: String? = nil, options: [String], selected: Int?, symbol: Symbol? = nil,
                              isEnabled: Bool = true) -> RowItem {
        if Theme.current.density == .desk {
            return RowItem(id: id, title: title, subtitle: subtitle, symbol: symbol, accessory: .choices(options, selected: selected), isEnabled: isEnabled)
        }
        let value = selected.flatMap { options.indices.contains($0) ? options[$0] : nil }
        return RowItem(id: id, title: title, subtitle: subtitle, value: value, symbol: symbol, accessory: .chevron, isEnabled: isEnabled)
    }

    public init(id: String, title: String, subtitle: String? = nil, value: String? = nil, symbol: Symbol? = nil, accessory: Accessory = .none,
                isDestructive: Bool = false, isEnabled: Bool = true, isStatic: Bool = false, brand: String? = nil) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.value = value
        self.symbol = symbol
        self.accessory = accessory
        self.isDestructive = isDestructive
        self.isEnabled = isEnabled
        self.isStatic = isStatic
        self.brand = brand
    }
}

/// A list row (`TVRowContentView`): bare text on the screen at rest, a light plate with dark text while focused, lifted
/// by `rowScale` and dipping while pressed. The pointer shows a faint plate.
@MainActor
public final class RowView: View {
    public var item: RowItem {
        didSet {
            guard item != oldValue else { return }
            laidOut = nil
            laidOutChoices = nil
            superview?.setNeedsLayout()
            setNeedsDisplay()
        }
    }
    public var onSelect: ((RowItem) -> Void)?
    /// Asked for the row's menu (right-click or the Menu key) with where to anchor it in the window; returns whether a
    /// menu opened.
    public var onContextMenu: ((RowItem, Rect) -> Bool)?
    /// The row took the focus.
    public var onFocus: ((RowItem) -> Void)?
    /// A click on a choice row's control: the option clicked among those side by side, or nil for the pop-up button, with
    /// where the button sits in the window for the dropdown to hang from.
    public var onChoose: ((RowItem, Int?, Rect) -> Void)?
    /// A slider row's track was pressed or dragged to this fraction.
    public var onSlide: ((RowItem, Float) -> Void)?
    /// Left (-1) or Right (1) on a focused slider row.
    public var onNudge: ((RowItem, Int) -> Void)?
    /// The row is one of a card's (a desk's settings): its plates sit inset with the card's smaller corners, and focus
    /// does not lift it out of the card.
    public var isInGroup = false { didSet { if isInGroup != oldValue { setNeedsDisplay() } } }
    /// Moves the row about its list by hand, when it can.
    weak var arranger: Arranger?
    /// Picked up to be moved, drawn as the light plate whether or not the keyboard has the focus.
    var isCarried = false { didSet { if isCarried != oldValue { update() } } }

    private var focus = Animated(0)
    private var hover = Animated(0)
    private var press = Animated(0)
    private var pressedByPointer = false
    /// The pointer holds the slider's knob.
    private var isSliding = false
    /// The part of a choice control the primary button went down on, which a release there chooses.
    private var pressedZone: ChoiceZone?
    /// The option under the pointer among those side by side.
    private var hoveredOption: Int?
    public init(item: RowItem) {
        self.item = item
        super.init()
    }

    public override var canBecomeFocused: Bool { item.isEnabled && !item.isStatic }
    /// The row whose page shows beside the list (a desk's two panes), tinted in the accent.
    public var isSelected = false { didSet { if isSelected != oldValue { setNeedsDisplay() } } }
    public override var accessibilityIsSelected: Bool? { isSelected ? true : nil }
    public override var accessibilityLabel: String? { [item.title, item.value].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ") }
    public override var accessibilityValue: String? {
        if case .toggle(let isOn) = item.accessory { return Strings.lookup(isOn ? "On" : "Off") }
        if case .choices(let options, let selected?) = item.accessory, options.indices.contains(selected) { return options[selected] }
        if case .slider(_, let text) = item.accessory { return text }
        return nil
    }

    /// A switch's track.
    static var switchSize: Size { Size(width: Theme.current.metrics.tv(88), height: Theme.current.metrics.tv(50)) }

    /// A switch in `rect`: the accent track with the knob at its end when on, a muted one with the knob at its start off.
    static func drawSwitch(_ isOn: Bool, in rect: Rect, context: inout DrawContext) {
        let palette = Theme.current.palette
        context.fill(rect, radius: rect.height / 2, color: isOn ? palette.accent : palette.label.withAlpha(0.22))
        let inset = rect.height * 0.1
        let knob = rect.height - inset * 2
        let x = isOn ? rect.maxX - inset - knob : rect.minX + inset
        context.shadow(Rect(x: x, y: rect.minY + inset, width: knob, height: knob), radius: knob / 2, blur: 3, offsetY: 1, opacity: 0.3)
        context.fill(Rect(x: x, y: rect.minY + inset, width: knob, height: knob), radius: knob / 2, color: .white)
    }

    /// The slider's track on the row's middle, with room for its value after it.
    private func sliderTrack(width: Float) -> Rect? {
        guard case .slider = item.accessory else { return nil }
        let metrics = Theme.current.metrics
        let length = min(metrics.tv(380), width * 0.3)
        let height = metrics.tv(12)
        return Rect(x: width - metrics.rowInset - Self.sliderTextWidth - length, y: (bounds.height - height) / 2, width: length, height: height)
    }

    private static var sliderTextWidth: Float { Theme.current.metrics.tv(110) }

    /// Whether `point` is on the track or near enough to take its knob.
    private func isOnSlider(_ point: Point) -> Bool {
        guard let track = sliderTrack(width: bounds.width) else { return false }
        let reach = Theme.current.metrics.tv(24)
        return point.x >= track.minX - reach && point.x <= track.maxX + reach
    }

    private func slide(to point: Point) {
        guard let track = sliderTrack(width: bounds.width) else { return }
        onSlide?(item, min(max((point.x - track.minX) / track.width, 0), 1))
    }

    public override func keyPressed(_ event: KeyEvent) -> Bool {
        guard case .slider = item.accessory, event.modifiers.isEmpty, event.key == .left || event.key == .right else { return super.keyPressed(event) }
        onNudge?(item, event.key == .left ? -1 : 1)
        return true
    }

    private func drawSlider(_ fraction: Float, text: String, in rect: Rect, context: inout DrawContext) {
        guard let track = sliderTrack(width: rect.width) else { return }
        let metrics = Theme.current.metrics
        let palette = Theme.current.palette
        let ink = palette.label.mixed(with: palette.onFocusFill, amount: focus.value)
        let radius = track.height / 2
        context.fill(track, radius: radius, color: ink.withAlpha(0.16))
        context.fill(Rect(x: track.x, y: track.y, width: max(track.width * fraction, track.height), height: track.height), radius: radius, color: palette.accent)
        let knob = metrics.tv(34)
        let place = Rect(x: track.x + track.width * fraction - knob / 2, y: rect.midY - knob / 2, width: knob, height: knob)
        context.shadow(place, radius: knob / 2, blur: 4, offsetY: 1, opacity: 0.35)
        context.fill(place, radius: knob / 2, color: .white)
        let layout = TextLayout(text, font: Theme.current.type.callout, maxLines: 1, scale: rasterScale)
        let y = ((rect.height - layout.size.height) / 2 * rasterScale).rounded() / rasterScale
        context.text(layout, at: Point(x: rect.width - metrics.rowInset - layout.size.width, y: y),
                     color: palette.labelSecondary.mixed(with: palette.onFocusFillSecondary, amount: focus.value))
    }

    public override var accessibilityHint: String? { item.coveredName ?? item.subtitle }
    public override var overdraw: Float { Theme.current.metrics.focusShadowRadius * 2 }

    private var rasterScale: Float { window?.scale ?? 1 }

    /// The row's title, subtitle and value laid out for one width.
    private struct Texts {
        let title: TextLayout
        let subtitle: TextLayout?
        let value: TextLayout?
    }

    /// A part of a choice control.
    private enum ChoiceZone: Equatable {
        case option(Int)
        case popUp
    }

    /// A choice control laid out for one width: its options side by side, or the pop-up button.
    private struct ChoiceControl {
        let frame: Rect
        let options: [TextLayout]
        let selectedOptions: [TextLayout]
        let segments: [Rect]
        let popUp: TextLayout?

        var isPopUp: Bool { popUp != nil }
    }

    private var laidOutChoices: (width: Float, scale: Float, control: ChoiceControl)?

    private static var choiceHeight: Float { Theme.current.metrics.tv(56) }

    /// The choice control for a row `width` wide, flush with the row's trailing inset and centred on it: the options side
    /// by side, each segment as wide as its label (never narrower than a short word's), when up to four fit in two fifths
    /// of the row, otherwise a pop-up button.
    private func choiceControl(width: Float) -> ChoiceControl? {
        guard case .choices(let options, let selected) = item.accessory, !options.isEmpty else { return nil }
        let scale = rasterScale
        if let laidOutChoices, laidOutChoices.width == width, laidOutChoices.scale == scale { return laidOutChoices.control }
        let metrics = Theme.current.metrics
        let type = Theme.current.type
        let height = Self.choiceHeight
        let trailing = width - metrics.rowInset
        let plain = options.map { TextLayout($0, font: type.body, maxLines: 1, scale: scale) }
        let bold = options.map { TextLayout($0, font: type.cardTitle, maxLines: 1, scale: scale) }
        let pad = metrics.tv(36)
        let widths = bold.map { max($0.size.width + pad, metrics.tv(110)) }
        let inset = metrics.tv(5)
        let total = widths.reduce(0, +) + inset * 2
        let control: ChoiceControl
        if total <= max(width * 0.4, metrics.tv(420)), options.count <= 4 {
            let frame = Rect(x: trailing - total, y: 0, width: total, height: height)
            var x = frame.x + inset
            let segments = widths.map { segmentWidth in
                defer { x += segmentWidth }
                return Rect(x: x, y: inset, width: segmentWidth, height: height - inset * 2)
            }
            control = ChoiceControl(frame: frame, options: plain, selectedOptions: bold, segments: segments, popUp: nil)
        } else {
            let title = selected.flatMap { options.indices.contains($0) ? options[$0] : nil } ?? ""
            let glyph = metrics.symbolAccessory
            let cap = max(metrics.tv(160), width * 0.4 - glyph - pad * 1.5)
            let layout = TextLayout(title, font: type.callout, maxWidth: cap, maxLines: 1, scale: scale)
            let buttonWidth = layout.size.width + glyph + pad * 1.5
            let frame = Rect(x: trailing - buttonWidth, y: 0, width: buttonWidth, height: height)
            control = ChoiceControl(frame: frame, options: [], selectedOptions: [], segments: [], popUp: layout)
        }
        laidOutChoices = (width, scale, control)
        return control
    }

    /// The control's frame placed on the row's middle.
    private func choiceFrame(_ control: ChoiceControl) -> Rect {
        Rect(x: control.frame.x, y: ((bounds.height - control.frame.height) / 2).rounded(), width: control.frame.width, height: control.frame.height)
    }

    /// Which part of the choice control `point` (row points) is on; a pop-up row answers for the whole row.
    private func choiceZone(at point: Point) -> ChoiceZone? {
        guard let control = choiceControl(width: bounds.width) else { return nil }
        if control.isPopUp { return .popUp }
        let top = choiceFrame(control).y
        for (index, segment) in control.segments.enumerated() {
            let placed = Rect(x: segment.x, y: segment.y + top, width: segment.width, height: segment.height)
            if placed.contains(point) { return .option(index) }
        }
        return nil
    }
    private var laidOut: (width: Float, scale: Float, font: Font, texts: Texts)?

    /// The texts for a row `width` points wide, kept until the item, the width, the scale or the type changes: rows
    /// draw every frame of a focus move. A value takes at most two fifths of the row, on up to two lines, so a long one
    /// (Back 10 Seconds · Ahead 10 Seconds) leaves the title and subtitle their room.
    private func texts(width: Float) -> Texts {
        let type = Theme.current.type
        let scale = rasterScale
        if let laidOut, laidOut.width == width, laidOut.scale == scale, laidOut.font == type.rowTitle { return laidOut.texts }
        let metrics = Theme.current.metrics
        var value: TextLayout?
        if let text = item.value, !text.isEmpty {
            let cap = max(40, (width - metrics.rowInset * 2) * 0.4)
            let natural = TextLayout(text, font: type.callout, maxWidth: cap, maxLines: 2, scale: scale)
            value = natural.lineCount > 1
                ? TextLayout(text, font: type.callout, maxWidth: natural.size.width + 1, maxLines: 2, alignment: .trailing, scale: scale) : natural
        }
        var textWidth = width - metrics.rowInset * 2
        if item.symbol != nil || item.brand != nil { textWidth -= metrics.rowIconWell + metrics.tv(32) }
        if case .toggle = item.accessory {
            textWidth -= RowView.switchSize.width + metrics.tv(32)
        } else if let track = sliderTrack(width: width) {
            textWidth -= width - metrics.rowInset - track.x + metrics.tv(48)
        } else if let control = choiceControl(width: width) {
            textWidth -= control.frame.width + metrics.tv(32)
        } else if item.accessory != .none || item.value != nil {
            textWidth -= metrics.symbolAccessory + metrics.tv(32)
        }
        if let value { textWidth -= value.size.width + metrics.tv(32) }
        textWidth = max(textWidth, 40)
        let subtitle = item.subtitle.flatMap { $0.isEmpty ? nil : TextLayout($0, font: type.cardSubtitle, maxWidth: textWidth, maxLines: 2, scale: scale).blurred(item.coveredName != nil) }
        let texts = Texts(title: TextLayout(item.title, font: type.rowTitle, maxWidth: textWidth, scale: scale), subtitle: subtitle, value: value)
        laidOut = (width, scale, type.rowTitle, texts)
        return texts
    }

    public override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        let texts = texts(width: size.width)
        var height = texts.title.size.height
        if let subtitle = texts.subtitle { height += 2 + subtitle.size.height }
        height = max(height, texts.value?.size.height ?? 0)
        return Size(width: size.width, height: max(metrics.rowHeight, height + metrics.tv(24)))
    }

    private func update() {
        let focused = isCarried || isFocused && (window?.isFocusVisible ?? false)
        focus.set(focused ? 1 : 0, animation: .timed(duration: Durations.focus, curve: .easeInOut))
        hover.set(isHovered && !focused ? 1 : 0, animation: .focus)
        startAnimating()
    }

    public override func focusDidChange(focused: Bool, animated: Bool) {
        update()
        if focused { onFocus?(item) }
    }
    public override func focusVisibilityDidChange(_ visible: Bool) { if isFocused { update() } }
    public override func pointerEntered() { update() }

    public override func pointerExited() {
        pressedByPointer = false
        pressedZone = nil
        press.set(0, animation: .press)
        if hoveredOption != nil {
            hoveredOption = nil
            setNeedsDisplay()
        }
        update()
    }

    public override func pointerMoved(to point: Point) {
        guard case .option(let index)? = choiceZone(at: point) else {
            if hoveredOption != nil {
                hoveredOption = nil
                setNeedsDisplay()
            }
            return
        }
        guard hoveredOption != index else { return }
        hoveredOption = index
        setNeedsDisplay()
    }

    public override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        if button == .secondary, canBecomeFocused, let onContextMenu {
            window?.focus.focus(self, animated: true, reveal: false)
            let origin = frameInWindow.origin
            return onContextMenu(item, Rect(x: origin.x + point.x, y: origin.y + point.y, width: 1, height: 1))
        }
        guard button == .primary, canBecomeFocused else { return false }
        if isOnSlider(point) {
            isSliding = true
            window?.focus.focus(self, animated: true, reveal: false)
            slide(to: point)
            return true
        }
        if case .choices = item.accessory {
            pressedZone = choiceZone(at: point)
            window?.focus.focus(self, animated: true, reveal: false)
            if pressedZone == .popUp {
                press.set(1, animation: .press)
                startAnimating()
            }
            setNeedsDisplay()
            return true
        }
        pressedByPointer = true
        press.set(1, animation: .press)
        startAnimating()
        arranger?.pressed(self, at: transformToWindow.apply(point))
        return true
    }

    public override func pointerDragged(to point: Point) {
        if isSliding { return slide(to: point) }
        arranger?.dragged(to: transformToWindow.apply(point))
    }

    public override var takesHold: Bool { arranger?.canHold(self) ?? false }
    public override func heldDown() { arranger?.held(self) }

    public override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard button == .primary else { return }
        if isSliding {
            isSliding = false
            return
        }
        press.set(0, animation: .press)
        startAnimating()
        if arranger?.released() == true {
            pressedByPointer = false
            return
        }
        if let zone = pressedZone {
            pressedZone = nil
            setNeedsDisplay()
            guard inside, choiceZone(at: point) == zone, let control = choiceControl(width: bounds.width) else { return }
            let frame = frameInWindow
            let placed = choiceFrame(control)
            let anchor = Rect(x: frame.x + placed.x, y: frame.y + placed.y, width: placed.width, height: placed.height)
            switch zone {
            case .option(let index): onChoose?(item, index, anchor)
            case .popUp: onChoose?(item, nil, anchor)
            }
            return
        }
        if pressedByPointer && inside {
            window?.focus.focus(self, animated: true, reveal: false)
            onSelect?(item)
        }
        pressedByPointer = false
    }

    public override func activate() {
        if let arranger, arranger.isArranging, arranger.takes(self) { return arranger.toggle(self) }
        press.reset(1)
        press.set(0, animation: .press)
        startAnimating()
        onSelect?(item)
    }

    public override func showContextMenu(at point: Point?) -> Bool {
        let frame = frameInWindow
        let anchor = point.map { Rect(x: frame.x + $0.x, y: frame.y + $0.y, width: 1, height: 1) }
            ?? Rect(x: frame.maxX - Theme.current.metrics.tv(500), y: frame.maxY, width: 1, height: 1)
        return onContextMenu?(item, anchor) ?? false
    }

    public override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [focus.advance(dt), hover.advance(dt), press.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    public override func draw(_ context: inout DrawContext) {
        let theme = Theme.current
        let metrics = theme.metrics
        let palette = theme.palette
        let type = theme.type
        let rect = bounds
        let lift = isInGroup ? 1 : 1 + (metrics.rowScale(width: rect.width) - 1) * focus.value
        let pressDip = isInGroup ? 1 - (1 - metrics.pressedScale) * 0.4 * press.value : 1 - (1 - metrics.pressedScale) * press.value
        let scale = lift * pressDip
        let plate = isInGroup ? Rect(x: rect.x + metrics.tv(8), y: rect.y + metrics.tv(4), width: rect.width - metrics.tv(16), height: rect.height - metrics.tv(8)) : rect
        let plateRadius = isInGroup ? metrics.radiusS : metrics.radiusM
        context.faded(item.isEnabled ? 1 : 0.45) { faded in
            faded.transformed(scale: scale, about: rect.center) { inner in
                if focus.value > 0.01 {
                    if !isInGroup {
                        inner.shadow(rect, radius: metrics.radiusM, blur: metrics.focusShadowRadius, offsetY: metrics.focusShadowOffset,
                                     opacity: metrics.focusShadowOpacity * focus.value)
                    }
                    inner.fill(plate, radius: plateRadius, color: palette.focusFill.withAlpha(focus.value))
                }
                if isSelected && focus.value < 0.99 {
                    inner.fill(plate, radius: plateRadius, color: palette.accent.withAlpha(0.2 * (1 - focus.value)))
                }
                if hover.value > 0.01 {
                    inner.fill(plate, radius: plateRadius, color: palette.label.withAlpha(0.07 * hover.value))
                }
                let primary = (item.isDestructive ? palette.destructive : palette.label).mixed(with: palette.onFocusFill, amount: focus.value)
                let secondary = palette.labelSecondary.mixed(with: palette.onFocusFillSecondary, amount: focus.value)
                var x = metrics.rowInset
                if item.symbol != nil || item.brand != nil {
                    let well = Rect(x: x, y: rect.midY - metrics.rowIconWell / 2, width: metrics.rowIconWell, height: metrics.rowIconWell)
                    if let brand = item.brand, let gpu = window?.gpu, let mark = BrandMarks.texture(brand, gpu: gpu) {
                        inner.image(mark, in: well, radius: metrics.radiusS, fit: true)
                    } else if let symbol = item.symbol {
                        inner.fill(well, radius: metrics.radiusS, color: palette.accentTint.mixed(with: palette.onFocusFill.withAlpha(0.08), amount: focus.value))
                        let glyph = metrics.symbolRow
                        inner.symbol(symbol, in: Rect(x: well.midX - glyph / 2, y: well.midY - glyph / 2, width: glyph, height: glyph),
                                     color: item.isDestructive ? palette.destructive : palette.accentText.mixed(with: Palette.light.accentText, amount: focus.value))
                    }
                    x = well.maxX + metrics.tv(32)
                }
                let texts = texts(width: rect.width)
                let title = texts.title
                let subtitle = texts.subtitle
                let blockHeight = title.size.height + (subtitle.map { $0.size.height + 2 } ?? 0)
                var y = ((rect.height - blockHeight) / 2 * rasterScale).rounded() / rasterScale
                inner.text(title, at: Point(x: x, y: y), color: primary)
                y += title.size.height + 2
                if let subtitle { inner.text(subtitle, at: Point(x: x, y: y), color: secondary) }
                var trailing = rect.width - metrics.rowInset
                let accessorySize = metrics.symbolAccessory
                switch item.accessory {
                case .chevron:
                    inner.symbol("chevron.right", in: Rect(x: trailing - accessorySize, y: rect.midY - accessorySize / 2, width: accessorySize,
                                                           height: accessorySize), color: secondary)
                    trailing -= accessorySize + metrics.tv(32)
                case .checkmark:
                    inner.symbol("checkmark", in: Rect(x: trailing - accessorySize, y: rect.midY - accessorySize / 2, width: accessorySize,
                                                       height: accessorySize), color: palette.accentText.mixed(with: palette.onFocusFill, amount: focus.value))
                    trailing -= accessorySize + metrics.tv(32)
                case .toggle(let isOn):
                    let size = RowView.switchSize
                    RowView.drawSwitch(isOn, in: Rect(x: trailing - size.width, y: rect.midY - size.height / 2, width: size.width, height: size.height),
                                       context: &inner)
                    trailing -= size.width + metrics.tv(32)
                case .slider(let fraction, let text):
                    drawSlider(fraction, text: text, in: rect, context: &inner)
                case .choices(_, let selected):
                    if let control = choiceControl(width: rect.width) {
                        drawChoices(control, selected: selected, context: &inner)
                        trailing -= control.frame.width + metrics.tv(32)
                    }
                case .none:
                    if item.value != nil { trailing -= accessorySize + metrics.tv(32) }
                }
                if let layout = texts.value {
                    let valueY = ((rect.height - layout.size.height) / 2 * rasterScale).rounded() / rasterScale
                    inner.text(layout, at: Point(x: trailing - layout.size.width, y: valueY), color: secondary)
                }
            }
        }
    }
}

extension RowView {
    /// A choice control: the options side by side in a recessed track, the chosen one on a raised plate in the accent's
    /// text colour and the one under the pointer lit; or the pop-up button, the chosen option beside up and down chevrons.
    /// On the focused row's light plate it takes the plate's dark ink.
    private func drawChoices(_ control: ChoiceControl, selected: Int?, context: inout DrawContext) {
        let theme = Theme.current
        let metrics = theme.metrics
        let palette = theme.palette
        let amount = focus.value
        let ink = palette.label.mixed(with: palette.onFocusFill, amount: amount)
        let secondary = palette.labelSecondary.mixed(with: palette.onFocusFillSecondary, amount: amount)
        let frame = choiceFrame(control)
        if let layout = control.popUp {
            let pressed = pressedZone == .popUp
            context.fill(frame, radius: metrics.radiusS, color: ink.withAlpha(pressed ? 0.16 : hover.value > 0.01 ? 0.11 : 0.08))
            context.stroke(frame, radius: metrics.radiusS, width: 1, color: ink.withAlpha(0.14))
            let pad = metrics.tv(22)
            let glyph = metrics.symbolAccessory
            let textY = frame.y + ((frame.height - layout.size.height) / 2 * rasterScale).rounded() / rasterScale
            context.text(layout, at: Point(x: frame.x + pad, y: textY), color: ink)
            context.symbol("chevron.up.chevron.down", in: Rect(x: frame.maxX - pad * 0.7 - glyph, y: frame.midY - glyph / 2, width: glyph, height: glyph),
                           color: secondary)
            return
        }
        context.fill(frame, radius: metrics.radiusS, color: ink.withAlpha(0.08))
        for (index, segment) in control.segments.enumerated() {
            let placed = Rect(x: segment.x, y: segment.y + frame.y, width: segment.width, height: segment.height)
            let chosen = index == selected
            if chosen {
                let raised = (palette.appearance == .light ? Color.white : palette.surfaceHigh).mixed(with: .white, amount: amount)
                context.shadow(placed, radius: metrics.radiusS - metrics.tv(4), blur: 4, offsetY: 1, opacity: 0.25)
                context.fill(placed, radius: metrics.radiusS - metrics.tv(4), color: raised)
            } else if hoveredOption == index || pressedZone == .option(index) {
                context.fill(placed, radius: metrics.radiusS - metrics.tv(4), color: ink.withAlpha(pressedZone == .option(index) ? 0.14 : 0.08))
            }
            let layout = chosen ? control.selectedOptions[index] : control.options[index]
            let origin = Point(x: (placed.midX - layout.size.width / 2).rounded(), y: placed.y + ((placed.height - layout.size.height) / 2 * rasterScale).rounded() / rasterScale)
            let color = chosen ? palette.accentText.mixed(with: Palette.light.accentText, amount: amount) : secondary
            context.text(layout, at: origin, color: color)
        }
    }
}

/// A vertical list of rows in a centred readable column, as tvOS Settings lays them out.
@MainActor
public final class RowListView: View {
    public private(set) var items: [RowItem] = []
    public var onSelect: ((RowItem) -> Void)?
    /// The menu for a row (right-click or the Menu key), given where to anchor it in the window; returns whether one opened.
    public var onContextMenu: ((RowItem, Rect) -> Bool)?
    /// A row took the focus.
    public var onFocus: ((RowItem) -> Void)?
    /// A click on a choice row's control (`RowView.onChoose`).
    public var onChoose: ((RowItem, Int?, Rect) -> Void)?
    /// A slider row was moved by the pointer (`RowView.onSlide`) or by a key (`RowView.onNudge`).
    public var onSlide: ((RowItem, Float) -> Void)?
    public var onNudge: ((RowItem, Int) -> Void)?
    public var columnWidth: Float?
    /// The rows on one card with hairlines between them (a desk's settings), instead of each on its own.
    public var isGrouped = false {
        didSet {
            guard isGrouped != oldValue else { return }
            rows.values.forEach { $0.isInGroup = isGrouped }
            setNeedsLayout()
            setNeedsDisplay()
        }
    }
    /// The row whose page shows beside the list (a desk's two panes).
    public var selectedID: String? { didSet { rows.forEach { $0.value.isSelected = $0.key == selectedID } } }
    /// Starts the column at the screen's margin, in line with a grid below it, instead of centring it.
    public var isLeadingAligned = false { didSet { setNeedsLayout() } }
    /// How many rows stand side by side in a line, left to right, where the canvas is wide enough for more than one (a
    /// desk's scaffold); a row that only informs (`isStatic`) starts a line of its own, as a group's heading does. A list on
    /// one card (`isGrouped`) keeps one.
    public var columns = 1 {
        didSet {
            guard columns != oldValue else { return }
            superview?.setNeedsLayout()
            setNeedsLayout()
        }
    }
    private var rows: [String: RowView] = [:]
    /// Which rows can be put in another order.
    private var movable: (String) -> Bool = { _ in false }
    /// Arranging started or ended, or another row was picked up.
    public var onArranging: (() -> Void)?
    private lazy var arranger = makeArranger()

    /// Lets the viewer arrange the rows `movable` names by hand (`Arranger`): `onMove` gets every new order of their ids.
    public func allowArranging(_ movable: @escaping (String) -> Bool, onMove: @escaping ([String]) -> Void) {
        self.movable = movable
        arranger.isEnabled = true
        arranger.onMove = onMove
    }

    public var isArranging: Bool { arranger.isArranging }
    /// The row that is picked up.
    public var carriedID: String? { arranger.carriedID }

    /// Starts arranging, with the row `id` picked up when it is given.
    public func beginArranging(carrying id: String? = nil) { arranger.begin(carrying: id) }
    public func endArranging() { arranger.end() }

    private func makeArranger() -> Arranger {
        let arranger = Arranger(host: self, axis: .down)
        arranger.ids = { [weak self] in self?.items.map(\.id).filter { self?.movable($0) ?? false } ?? [] }
        arranger.view = { [weak self] in self?.rows[$0] }
        arranger.apply = { [weak self] in self?.stand($0) }
        arranger.onChange = { [weak self] in
            guard let self else { return }
            for (id, row) in self.rows { row.isCarried = id == self.arranger.carriedID }
            self.onArranging?()
        }
        return arranger
    }

    /// Puts the movable rows in `order` in the places they have between them, the others staying where they are.
    private func stand(_ order: [String]) {
        let known = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        var next = order[...]
        items = items.map { movable($0.id) ? next.popFirst().flatMap { known[$0] } ?? $0 : $0 }
        setNeedsLayout()
    }

    public override func keyPressed(_ event: KeyEvent) -> Bool { arranger.keyPressed(event) }

    public override func descendantFocusDidChange(to view: View?) {
        if let view, !view.isDescendant(of: self) { arranger.end() }
    }

    public override func advanceAnimations(_ dt: Float) -> Bool { arranger.advance(dt) }

    public override var remembersFocus: Bool { true }
    public override var preferredFocusView: View? { items.first { $0.isEnabled && !$0.isStatic }.flatMap { rows[$0.id] } }

    /// The row showing the item `id`, for a screen that puts the focus on a particular one.
    public func row(id: String) -> View? {
        rows[id]
    }

    public func setItems(_ newItems: [RowItem]) {
        items = newItems
        var next: [String: RowView] = [:]
        for item in newItems {
            let row = rows[item.id] ?? RowView(item: item)
            row.item = item
            row.isSelected = item.id == selectedID
            row.onSelect = { [weak self] item in self?.onSelect?(item) }
            row.onFocus = { [weak self] item in self?.onFocus?(item) }
            row.onContextMenu = { [weak self] item, anchor in self?.onContextMenu?(item, anchor) ?? false }
            row.onChoose = { [weak self] item, index, anchor in self?.onChoose?(item, index, anchor) }
            row.onSlide = { [weak self] item, fraction in self?.onSlide?(item, fraction) }
            row.onNudge = { [weak self] item, steps in self?.onNudge?(item, steps) }
            row.isInGroup = isGrouped
            row.arranger = arranger.isEnabled && movable(item.id) ? arranger : nil
            if row.superview == nil { addSubview(row) }
            next[item.id] = row
        }
        for (id, row) in rows where next[id] == nil { row.removeFromSuperview() }
        rows = next
        setNeedsLayout()
    }

    private var column: Rect {
        let metrics = Theme.current.metrics
        let width = min(columnWidth ?? metrics.wideColumn, frame.width - pageSideMargin * 2)
        let x = isLeadingAligned ? pageSideMargin : ((frame.width - width) / 2).rounded()
        return Rect(x: x, y: 0, width: width, height: frame.height)
    }

    /// The room between rows, and around them inside a card.
    private var spacing: Float { isGrouped ? 0 : Theme.current.metrics.rowSpacing }
    private var cardPadding: Float { isGrouped ? Theme.current.metrics.tv(6) : 0 }

    public override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        let width = min(columnWidth ?? metrics.wideColumn, size.width - pageSideMargin * 2)
        return Size(width: size.width, height: placement(width: width, columns: columns).height + cardPadding * 2 + metrics.tv(24))
    }

    /// How tall the rows stand in a column `width` wide, `columns` to a line, without changing how they stand now.
    public func height(width: Float, columns: Int) -> Float {
        placement(width: width, columns: columns).height + cardPadding * 2 + Theme.current.metrics.tv(24)
    }

    private var columnGap: Float { Theme.current.metrics.tv(40) }

    /// Each row's frame across a column `width` wide, from the column's top left, and the height they take: one under
    /// another, or in lines of `columns` where a static row starts a line of its own and every row of a line is as tall as
    /// its tallest.
    private func placement(width: Float, columns: Int) -> (frames: [String: Rect], height: Float) {
        let count = isGrouped ? 1 : max(columns, 1)
        let cell = count > 1 ? ((width - columnGap * Float(count - 1)) / Float(count)).rounded(.down) : width
        var frames: [String: Rect] = [:]
        var line: [(id: String, height: Float)] = []
        var y = cardPadding
        func close() {
            guard !line.isEmpty else { return }
            let height = line.map(\.height).max() ?? 0
            for (index, entry) in line.enumerated() {
                frames[entry.id] = Rect(x: Float(index) * (cell + columnGap), y: y, width: cell, height: height)
            }
            y += height + spacing
            line = []
        }
        for item in items {
            guard let row = rows[item.id] else { continue }
            if count == 1 || item.isStatic {
                close()
                let height = row.sizeThatFits(Size(width: width, height: 0)).height
                frames[item.id] = Rect(x: 0, y: y, width: width, height: height)
                y += height + spacing
                continue
            }
            line.append((item.id, row.sizeThatFits(Size(width: cell, height: 0)).height))
            if line.count == count { close() }
        }
        close()
        return (frames, max(y - spacing, cardPadding) - cardPadding)
    }

    public override func layoutSubviews() {
        let area = column
        let placed = placement(width: area.width, columns: columns).frames
        for (id, row) in rows {
            guard let frame = placed[id] else { continue }
            row.frame = Rect(x: area.x + frame.x, y: frame.y, width: frame.width, height: frame.height)
        }
        if isGrouped { setNeedsDisplay() }
    }

    /// A card's surface under its rows, with a hairline between each two from the text's edge to the trailing inset.
    public override func draw(_ context: inout DrawContext) {
        guard isGrouped, !items.isEmpty else { return }
        let metrics = Theme.current.metrics
        let palette = Theme.current.palette
        let placed = items.compactMap { rows[$0.id] }
        guard let first = placed.first, let last = placed.last else { return }
        let card = Rect(x: first.frame.x, y: first.frame.y - cardPadding, width: first.frame.width, height: last.frame.maxY - first.frame.y + cardPadding * 2)
        context.fill(card, radius: metrics.radiusM, color: palette.surface)
        let scale = window?.scale ?? 1
        let hairline = 1 / scale
        for (index, row) in placed.enumerated() where index > 0 {
            let leading = row.item.symbol != nil || row.item.brand != nil ? metrics.rowInset + metrics.rowIconWell + metrics.tv(32) : metrics.rowInset
            let y = ((row.frame.y) * scale).rounded() / scale - hairline / 2
            context.fill(Rect(x: card.x + leading, y: y, width: card.width - leading - metrics.rowInset, height: hairline), color: palette.separator)
        }
    }
}
