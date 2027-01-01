import Foundation
import Kiln

/// The loading, empty and error screens (`TVStateView`): a spinner or a symbol, a title, a message and up to two buttons
/// in a centred column. A state with a button hands focus to it; one without holds focus on an invisible anchor, so the
/// keyboard never falls through to the tab bar while a screen loads.
@MainActor
public final class StateView: View {
    public enum State {
        case loading(title: String?)
        case empty(title: String, message: String?, symbol: Symbol, action: Action?, secondary: Action? = nil)
        case error(title: String, message: String?, retryTitle: String, retry: () -> Void, secondary: Action? = nil)
    }

    public struct Action {
        public var title: String
        public var handler: () -> Void
        /// The button's fill, for a feature with its own colour; nil keeps the app's accent.
        public var tint: Color?

        public init(title: String, handler: @escaping () -> Void, tint: Color? = nil) {
            self.title = title
            self.handler = handler
            self.tint = tint
        }
    }

    private var state: State = .loading(title: nil)
    private let spinner = SpinnerView()
    private let primary = ButtonView(style: .primary, title: nil)
    private let secondary = ButtonView(style: .glass, title: nil)
    private let anchor = FocusAnchorView()
    private var symbol: Symbol?
    private var title: String?
    private var message: String?
    /// The column as last laid out, kept for drawing until the state or the size changes.
    private var laidOut: Layout?

    /// What the state says (loading, nothing here, what went wrong), read as text; its buttons read on their own.
    public override var accessibilityLabel: String? { [title, message].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ") }

    public override init(frame: Rect = .zero) {
        super.init(frame: frame)
        addSubview(spinner)
        addSubview(primary)
        addSubview(secondary)
        addSubview(anchor)
    }

    public override var preferredFocusView: View? { primary.isHidden ? anchor : primary }

    public func show(_ newState: State) {
        state = newState
        spinner.isHidden = true
        primary.isHidden = true
        secondary.isHidden = true
        primary.tint = nil
        secondary.tint = nil
        symbol = nil
        title = nil
        message = nil
        switch newState {
        case .loading(let text):
            spinner.isHidden = false
            spinner.startAnimating()
            title = text
        case .empty(let text, let detail, let glyph, let action, let other):
            symbol = glyph
            title = text
            message = detail
            if let action { configure(primary, action) }
            if let other { configure(secondary, other) }
        case .error(let text, let detail, let retryTitle, let retry, let other):
            symbol = "exclamationmark.triangle"
            title = text
            message = detail
            configure(primary, Action(title: retryTitle, handler: retry))
            if let other { configure(secondary, other) }
        }
        anchor.isHidden = !primary.isHidden
        laidOut = nil
        setNeedsLayout()
        setNeedsDisplay()
        if containsFocus || window?.focusedView == nil { window?.focus.focus(self, animated: false) }
    }

    private func configure(_ button: ButtonView, _ action: Action) {
        button.title = action.title
        button.tint = action.tint
        button.onPress = action.handler
        button.isHidden = false
    }

    private var rasterScale: Float { window?.scale ?? 1 }

    private struct Layout {
        var symbol: Rect?
        var title: (TextLayout, Point)?
        var message: (TextLayout, Point)?
        var buttons: Float
    }

    /// The column's text laid out for `width` points, and its height with the symbol and buttons.
    private func column(width: Float) -> (title: TextLayout?, message: TextLayout?, height: Float) {
        let theme = Theme.current
        let metrics = theme.metrics
        let type = theme.type
        let textWidth = min(metrics.wideColumn, width - pageSideMargin * 2)
        var height: Float = 0
        if symbol != nil || !spinner.isHidden { height += metrics.symbolState + metrics.tv(32) }
        let titleLayout = title.map { TextLayout($0, font: type.title3, maxWidth: textWidth, maxLines: 2, alignment: .center, scale: rasterScale) }
        let messageLayout = message.map { TextLayout($0, font: type.body, maxWidth: textWidth, maxLines: 4, alignment: .center, scale: rasterScale) }
        if let titleLayout { height += titleLayout.size.height }
        if let messageLayout { height += metrics.tv(16) + messageLayout.size.height }
        if !primary.isHidden { height += metrics.tv(48) + metrics.primaryControlHeight }
        return (titleLayout, messageLayout, height)
    }

    /// The height the column needs at `size`'s width, so a state can be stacked with others instead of filling a screen.
    public override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: column(width: size.width).height)
    }

    private func measure() -> Layout {
        let metrics = Theme.current.metrics
        let symbolSize = metrics.symbolState
        let (titleLayout, messageLayout, height) = column(width: frame.width)
        var y = ((frame.height - height) / 2).rounded()
        var layout = Layout(buttons: 0)
        if symbol != nil || !spinner.isHidden {
            layout.symbol = Rect(x: (frame.width - symbolSize) / 2, y: y, width: symbolSize, height: symbolSize)
            y += symbolSize + metrics.tv(32)
        }
        if let titleLayout {
            layout.title = (titleLayout, Point(x: ((frame.width - titleLayout.size.width) / 2).rounded(), y: y))
            y += titleLayout.size.height
        }
        if let messageLayout {
            y += metrics.tv(16)
            layout.message = (messageLayout, Point(x: ((frame.width - messageLayout.size.width) / 2).rounded(), y: y))
            y += messageLayout.size.height
        }
        layout.buttons = y + metrics.tv(48)
        return layout
    }

    public override func layoutSubviews() {
        let layout = measure()
        laidOut = layout
        if let symbolRect = layout.symbol { spinner.frame = symbolRect }
        anchor.frame = Rect(x: frame.width / 2 - 1, y: frame.height / 2 - 1, width: 2, height: 2)
        let buttons = [primary, secondary].filter { !$0.isHidden }
        let sizes = buttons.map { $0.sizeThatFits(Size(width: 600, height: 200)) }
        let gap = Theme.current.metrics.tv(32)
        var x = ((frame.width - sizes.reduce(0) { $0 + $1.width } - gap * Float(max(sizes.count - 1, 0))) / 2).rounded()
        for (button, size) in zip(buttons, sizes) {
            button.frame = Rect(x: x, y: layout.buttons, width: size.width, height: size.height)
            x += size.width + gap
        }
    }

    public override func draw(_ context: inout DrawContext) {
        let palette = Theme.current.palette
        let layout = laidOut ?? measure()
        if let symbol, let rect = layout.symbol { context.symbol(symbol, in: rect, color: palette.labelTertiary) }
        if let (text, origin) = layout.title { context.text(text, at: origin, color: palette.label) }
        if let (text, origin) = layout.message { context.text(text, at: origin, color: palette.labelSecondary) }
    }
}

/// An invisible focusable point that holds focus while a screen has nothing else to focus (`TVFocusAnchorView`).
@MainActor
public final class FocusAnchorView: View {
    public override var canBecomeFocused: Bool { !isHidden }
    public override var isPointerInteractive: Bool { false }
}

/// The activity indicator: eight petals around a circle, the brightest one walking round once a second. It rests while it
/// or anything around it is hidden and carries on when shown again.
@MainActor
public final class SpinnerView: View {
    private var phase: Float = 0

    public override func didMoveToWindow() { startAnimating() }

    /// The lit petal moves eight times a second; sixteen steps keep it on the beat without drawing the window at 90 Hz.
    public override var animationInterval: Double? { 1.0 / 16 }

    public override func advanceAnimations(_ dt: Float) -> Bool {
        guard window != nil, !Animation.reduceMotion else { return false }
        phase = (phase + dt).truncatingRemainder(dividingBy: 1)
        setNeedsDisplay()
        return true
    }

    public override func draw(_ context: inout DrawContext) {
        let palette = Theme.current.palette
        let radius = min(bounds.width, bounds.height) * 0.36
        let dot = radius * 0.32
        let lead = Animation.reduceMotion ? 0 : Int(phase * 8)
        for index in 0..<8 {
            let angle = Float(index) / 8 * 2 * .pi - .pi / 2
            let center = Point(x: bounds.midX + cos(angle) * radius, y: bounds.midY + sin(angle) * radius)
            let age = Float((lead - index + 8) % 8)
            let alpha = 1 - age / 8 * 0.8
            context.fill(Rect(x: center.x - dot / 2, y: center.y - dot / 2, width: dot, height: dot), radius: dot / 2,
                         color: palette.labelSecondary.multipliedAlpha(alpha))
        }
    }
}

/// Grey placeholders of a screen's cards that pulse softly while it loads (`TVSkeletonView`).
@MainActor
public final class SkeletonShelfView: View {
    public var style: CardStyle
    public var count = 8
    private var pulse: Float = 0

    public init(style: CardStyle) {
        self.style = style
        super.init()
    }

    public override func didMoveToWindow() { startAnimating() }

    public override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        return Size(width: size.width, height: metrics.shelfHeaderHeight + metrics.shelfTopInset + style.itemSize.height + metrics.shelfBottomInset)
    }

    /// The pulse is a slow fade; thirty steps a second are smooth.
    public override var animationInterval: Double? { 1.0 / 30 }

    public override func advanceAnimations(_ dt: Float) -> Bool {
        guard window != nil, !Animation.reduceMotion else { return false }
        pulse = (pulse + dt / (Durations.skeletonPulse * 2)).truncatingRemainder(dividingBy: 1)
        setNeedsDisplay()
        return true
    }

    public override func draw(_ context: inout DrawContext) {
        let metrics = Theme.current.metrics
        let palette = Theme.current.palette
        let opacity = Animation.reduceMotion ? 1 : 0.775 + 0.225 * cos(pulse * 2 * .pi)
        let headerY = metrics.shelfHeaderHeight - metrics.sectionSpacing - metrics.tv(36)
        context.fill(Rect(x: pageSideMargin, y: headerY, width: metrics.tv(320), height: metrics.tv(36)), radius: metrics.radiusXS,
                     color: palette.surfaceRaised.multipliedAlpha(opacity))
        var x = pageSideMargin
        let top = metrics.shelfHeaderHeight + metrics.shelfTopInset
        for _ in 0..<count where x < frame.width {
            let art = Rect(x: x, y: top, width: style.artworkSize.width, height: style.artworkSize.height)
            context.fill(art, radius: style.shape == .circle ? art.width / 2 : metrics.cardCornerRadius, color: palette.surfaceRaised.multipliedAlpha(opacity))
            context.fill(Rect(x: x, y: art.maxY + metrics.captionSpacing, width: style.itemWidth * 0.7, height: metrics.tv(26)), radius: metrics.radiusXS,
                         color: palette.surfaceRaised.multipliedAlpha(opacity * 0.8))
            x += style.itemWidth + metrics.gutter
        }
    }
}

/// The title of a pushed screen (`TVScreenTitleView`): title2 bold with an optional summary beside it and a description
/// below, starting at the tab bar's clearance.
@MainActor
public final class ScreenTitleView: View {
    public var title: String { didSet { superview?.setNeedsLayout(); setNeedsLayout(); setNeedsDisplay() } }
    public var summary: String? { didSet { superview?.setNeedsLayout(); setNeedsLayout(); setNeedsDisplay() } }
    public var detail: String? { didSet { superview?.setNeedsLayout(); setNeedsDisplay() } }
    /// Lines the title up with a centred column of this width (a settings list) instead of the screen's margin.
    public var columnWidth: Float? { didSet { setNeedsDisplay() } }
    /// Lines the title up with a column that starts at the screen's margin (a desk's settings cards) instead of a centred one.
    public var isLeadingAligned = false { didSet { if isLeadingAligned != oldValue { setNeedsDisplay() } } }
    /// A button on the title's line, after the summary (a list's Sort).
    public var accessory: ButtonView? {
        didSet {
            guard accessory !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let accessory { addSubview(accessory) }
            superview?.setNeedsLayout()
            setNeedsLayout()
        }
    }

    public init(title: String, summary: String? = nil, detail: String? = nil) {
        self.title = title
        self.summary = summary
        self.detail = detail
        super.init()
    }

    public override var accessibilityRole: AccessibilityRole { title.isEmpty ? .none : .heading }
    public override var accessibilityLabel: String? { title }
    public override var accessibilityHint: String? {
        let lines = [summary, detail].compactMap { $0 }.filter { !$0.isEmpty }
        return lines.isEmpty ? nil : lines.joined(separator: " ")
    }

    private var rasterScale: Float { window?.scale ?? 1 }

    private var leading: Float {
        let metrics = Theme.current.metrics
        guard let columnWidth else { return pageSideMargin }
        if isLeadingAligned { return pageSideMargin + metrics.rowInset }
        let width = min(columnWidth, frame.width - pageSideMargin * 2)
        return ((frame.width - width) / 2).rounded() + metrics.rowInset
    }

    private func layouts(width: Float) -> (TextLayout, TextLayout?, TextLayout?) {
        let type = Theme.current.type
        let metrics = Theme.current.metrics
        let column = width - leading - pageSideMargin
        let line = column - (accessorySize.width > 0 ? accessorySize.width + metrics.tv(40) : 0)
        let titleLayout = TextLayout(title, font: type.screenTitle, maxWidth: max(line, 1), scale: rasterScale)
        let summaryRoom = line - titleLayout.size.width - metrics.tv(32)
        let summaryLayout = summaryRoom < metrics.tv(80) && accessory != nil ? nil
            : summary.map { TextLayout($0, font: type.screenSummary, maxWidth: summaryRoom, scale: rasterScale) }
        let detailLayout = detail.map { TextLayout($0, font: type.screenDetail, maxWidth: min(column, metrics.messageColumn), maxLines: 3, scale: rasterScale) }
        return (titleLayout, summaryLayout, detailLayout)
    }

    public override func sizeThatFits(_ size: Size) -> Size {
        let (title, _, detail) = layouts(width: size.width)
        let metrics = Theme.current.metrics
        let titleHeight = self.title.isEmpty ? 0 : title.size.height
        return Size(width: size.width, height: titleDrop * 2 + titleHeight + (detail.map { (titleHeight > 0 ? metrics.tv(16) : 0) + $0.size.height } ?? 0) + metrics.tv(24))
    }

    private var accessorySize: Size {
        accessory?.sizeThatFits(Size(width: 2000, height: Theme.current.metrics.chipHeight)) ?? Size(width: 0, height: 0)
    }

    /// How far the title sits below the top so an accessory taller than its line stays centred on it.
    private var titleDrop: Float {
        guard accessory != nil else { return 0 }
        let title = TextLayout(self.title, font: Theme.current.type.screenTitle, scale: rasterScale).size.height
        return max(0, ((accessorySize.height - title) / 2).rounded(.up))
    }

    public override func layoutSubviews() {
        guard let accessory else { return }
        let (title, summary, _) = layouts(width: frame.width)
        let gap = Theme.current.metrics.tv(40)
        let end = leading + title.size.width + (summary.map { $0.size.width + Theme.current.metrics.tv(32) } ?? 0)
        let size = accessorySize
        accessory.frame = Rect(x: end + gap, y: (titleDrop + title.size.height / 2 - size.height / 2).rounded(), width: size.width, height: size.height)
    }

    public override func draw(_ context: inout DrawContext) {
        let palette = Theme.current.palette
        let metrics = Theme.current.metrics
        let (title, summary, detail) = layouts(width: frame.width)
        let x = leading
        let drop = titleDrop
        let titleHeight = self.title.isEmpty ? 0 : title.size.height + drop * 2
        if !self.title.isEmpty { context.text(title, at: Point(x: x, y: drop), color: palette.label) }
        if let summary {
            let baselineShift = drop + title.baseline - summary.baseline
            context.text(summary, at: Point(x: x + title.size.width + metrics.tv(32), y: baselineShift), color: palette.labelSecondary)
        }
        if let detail {
            context.text(detail, at: Point(x: x, y: titleHeight + (titleHeight > 0 ? metrics.tv(16) : 0)), color: palette.labelSecondary)
        }
    }
}
