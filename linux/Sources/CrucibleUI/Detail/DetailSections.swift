import Foundation
import Kiln

/// A title's synopsis under its hero (`TVDetailSynopsisCell`): up to four lines, and More when it runs longer, which
/// opens the whole text. The text can be selected and copied; a triple click takes all of it, the hidden part too.
@MainActor
public final class SynopsisView: View, TextSelecting {
    public var onMore: (() -> Void)?
    /// The viewer asked to see a synopsis that is out of focus.
    public var onReveal: (() -> Void)?
    /// The synopsis is drawn out of focus: its words are then nobody's. Clicking it or the button under it shows it, and the
    /// words come into focus.
    public private(set) var isCovered = false
    /// What the button under a covered synopsis says, and what is said of the synopsis itself.
    public var revealTitle = ""
    public var coveredName = ""
    private var leaving: TextLayout?
    private var focusing = Animated(1)
    private let more = ButtonView(style: .plain, title: Strings.lookup("More"))
    private let selector = TextSelector()
    public var text: String {
        didSet {
            guard text != oldValue else { return }
            changed()
        }
    }

    private func changed() {
        selector.clear()
        setNeedsLayout()
        superview?.setNeedsLayout()
        setNeedsDisplay()
    }

    /// Shows `newText`, out of focus while `covered`; one giving way to the other dissolves.
    public func show(_ newText: String, covered: Bool) {
        if covered != isCovered, !text.isEmpty, let scale = window?.scale {
            leaving = layout(scale: scale)
            focusing.reset(0)
            focusing.set(1, animation: .timed(duration: Durations.heroText, curve: .easeInOut))
            startAnimating()
        }
        isCovered = covered
        more.title = covered ? revealTitle : Strings.lookup("More")
        more.symbol = covered ? "eye" : nil
        more.hint = covered ? nil : Strings.lookup("Shows the full synopsis")
        text = newText
        changed()
    }

    public override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = focusing.advance(dt)
        if !moving { leaving = nil }
        setNeedsDisplay()
        return moving
    }

    public init(text: String) {
        self.text = text
        super.init()
        more.onPress = { [weak self] in
            guard let self else { return }
            if self.isCovered { self.onReveal?() } else { self.onMore?() }
        }
        more.hint = Strings.lookup("Shows the full synopsis")
        selector.onChange = { [weak self] in self?.setNeedsDisplay() }
        addSubview(more)
    }

    public var selectedText: String? { selector.selectedText }
    public func clearSelection() { selector.clear() }
    public override var accessibilityRole: AccessibilityRole { text.isEmpty ? .none : .paragraph }
    public override var accessibilityLabel: String? { isCovered ? coveredName : text }
    public override var isPointerInteractive: Bool { true }
    public override func cursor(at point: Point) -> Cursor {
        isOverCover(point) ? .pointer : SelectableText.cursor(at: point, selector: selector, otherwise: .default)
    }

    private func isOverCover(_ point: Point) -> Bool {
        guard isCovered, let scale = window?.scale else { return false }
        return Rect(origin: Point(x: leading, y: 0), size: layout(scale: scale).size).contains(point)
    }

    public override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        if button == .primary, isOverCover(point) {
            onReveal?()
            return true
        }
        return SelectableText.press(button, at: point, selector: selector, in: self)
    }

    public override func pointerDragged(to point: Point) { selector.drag(to: point) }
    public override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) { selector.release() }

    /// Where the text starts across the view: the page's side margin, unless a header that places the synopsis beside the
    /// hero sets it.
    public var leadingInset: Float? { didSet { if leadingInset != oldValue { setNeedsLayout(); setNeedsDisplay() } } }
    /// The most lines shown before More.
    public var maxLines = 4 { didSet { if maxLines != oldValue { superview?.setNeedsLayout(); setNeedsLayout(); setNeedsDisplay() } } }
    private var leading: Float { leadingInset ?? pageSideMargin }
    private var column: Float { Theme.current.metrics.heroTextColumn }

    private func layout(scale: Float) -> TextLayout {
        TextLayout(text, font: Theme.current.type.body, maxWidth: column, maxLines: maxLines, scale: scale).blurred(isCovered)
    }

    private var hasButton: Bool { isCovered || layout(scale: window?.scale ?? 1).isTruncated }

    public override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        let textHeight = layout(scale: window?.scale ?? 1).size.height
        let moreHeight = hasButton ? metrics.tv(12) + more.sizeThatFits(size).height : 0
        return Size(width: size.width, height: textHeight + moreHeight + metrics.tv(28))
    }

    public override func layoutSubviews() {
        let metrics = Theme.current.metrics
        more.isHidden = !hasButton
        let size = more.sizeThatFits(bounds.size)
        more.frame = Rect(x: leading - metrics.plainControlInset, y: layout(scale: window?.scale ?? 1).size.height + metrics.tv(12),
                          width: size.width, height: size.height)
    }

    public override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let laidOut = layout(scale: scale)
        let origin = Point(x: leading, y: 0)
        let color = Theme.current.palette.labelSecondary
        selector.beginDrawing()
        if !isCovered { selector.draw(laidOut, key: "synopsis", at: origin, color: SelectableText.highlight, in: &context) }
        if let leaving, focusing.value < 1 {
            context.faded(1 - focusing.value) { $0.text(leaving, at: origin, color: color) }
        }
        context.faded(leaving == nil ? 1 : focusing.value) { $0.text(laidOut, at: origin, color: color) }
    }
}

/// The Information panel of a title page (`TVInformationSurface`): its facts (studio, directors, dates, file, audio) in a
/// two-column grid under a heading. It takes focus, so the keyboard can scroll down to it, and its values can be selected
/// and copied.
@MainActor
public final class InformationView: View, TextSelecting {
    public var facts: [(key: String, value: String)] = [] {
        didSet {
            selector.clear()
            superview?.setNeedsLayout()
            setNeedsDisplay()
        }
    }
    private var focus = Animated(0)
    private let selector = TextSelector()

    public override init(frame: Rect = .zero) {
        super.init(frame: frame)
        selector.onChange = { [weak self] in self?.setNeedsDisplay() }
    }

    public var selectedText: String? { selector.selectedText }
    public func clearSelection() { selector.clear() }
    public override func cursor(at point: Point) -> Cursor { SelectableText.cursor(at: point, selector: selector, otherwise: .default) }

    public override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        SelectableText.press(button, at: point, selector: selector, in: self)
    }

    public override func pointerDragged(to point: Point) { selector.drag(to: point) }
    public override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) { selector.release() }

    public override var canBecomeFocused: Bool { !facts.isEmpty }
    public override var accessibilityLabel: String? { ([headingTitle] + facts.map { "\($0.key) \($0.value)" }).joined(separator: ", ") }
    public override var accessibilityRole: AccessibilityRole { facts.isEmpty ? .none : .label }

    /// The section's own heading, in place of the word "Information" a Plex title page uses (a Discover page calls the same
    /// grid Details).
    public var heading = "" {
        didSet { superview?.setNeedsLayout(); setNeedsDisplay() }
    }

    private var headingTitle: String { heading.isEmpty ? Strings.lookup("Information") : heading }
    private var inset: Float { Theme.current.metrics.tv(36) }
    private var columnGap: Float { Theme.current.metrics.tv(48) }

    private func panelWidth(_ width: Float) -> Float { width - pageSideMargin * 2 }

    private func cells(width: Float, scale: Float) -> [(key: TextLayout, value: TextLayout)] {
        let type = Theme.current.type
        let column = (panelWidth(width) - inset * 2 - columnGap) / 2
        return facts.map { fact in
            (TextLayout(fact.key.uppercased(), font: type.caption1, maxWidth: column, scale: scale),
             TextLayout(fact.value, font: type.body, maxWidth: column, maxLines: 4, scale: scale))
        }
    }

    private func rowHeights(_ cells: [(key: TextLayout, value: TextLayout)]) -> [Float] {
        let spacing = Theme.current.metrics.tv(6)
        return stride(from: 0, to: cells.count, by: 2).map { start in
            cells[start..<min(start + 2, cells.count)].map { $0.key.size.height + spacing + $0.value.size.height }.max() ?? 0
        }
    }

    private func headingLayout(scale: Float) -> TextLayout {
        TextLayout(headingTitle, font: Theme.current.type.headline, scale: scale)
    }

    public override func sizeThatFits(_ size: Size) -> Size {
        guard !facts.isEmpty else { return Size(width: size.width, height: 0) }
        let metrics = Theme.current.metrics
        let scale = window?.scale ?? 1
        let rows = rowHeights(cells(width: size.width, scale: scale))
        let panel = inset * 2 + rows.reduce(0, +) + Float(max(rows.count - 1, 0)) * metrics.tv(28)
        return Size(width: size.width, height: headingLayout(scale: scale).size.height + metrics.tv(24) + panel + metrics.sectionSpacing)
    }

    public override func focusDidChange(focused: Bool, animated: Bool) {
        focus.set(focused ? 1 : 0, animation: .focus)
        startAnimating()
    }

    public override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = focus.advance(dt)
        setNeedsDisplay()
        return moving
    }

    public override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale, !facts.isEmpty else { return }
        let metrics = Theme.current.metrics
        let palette = Theme.current.palette
        let title = headingLayout(scale: scale)
        context.text(title, at: Point(x: pageSideMargin, y: 0), color: palette.label)
        let laid = cells(width: bounds.width, scale: scale)
        let rows = rowHeights(laid)
        let top = title.size.height + metrics.tv(24)
        let panel = Rect(x: pageSideMargin, y: top, width: panelWidth(bounds.width),
                         height: inset * 2 + rows.reduce(0, +) + Float(max(rows.count - 1, 0)) * metrics.tv(28))
        context.fill(panel, radius: metrics.radiusM, color: palette.surface.mixed(with: palette.surfaceRaised, amount: focus.value))
        let column = (panel.width - inset * 2 - columnGap) / 2
        var y = panel.y + inset
        selector.beginDrawing()
        for (row, height) in rows.enumerated() {
            for side in 0..<2 {
                let index = row * 2 + side
                guard index < laid.count else { continue }
                let x = panel.x + inset + Float(side) * (column + columnGap)
                let valueOrigin = Point(x: x, y: y + laid[index].key.size.height + metrics.tv(6))
                context.text(laid[index].key, at: Point(x: x, y: y), color: palette.labelTertiary)
                selector.draw(laid[index].value, key: "fact.\(index)", at: valueOrigin, color: SelectableText.highlight, in: &context)
                context.text(laid[index].value, at: valueOrigin, color: palette.label)
            }
            y += height + metrics.tv(28)
        }
    }
}
