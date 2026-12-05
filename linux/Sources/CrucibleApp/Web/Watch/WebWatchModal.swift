import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln

/// The sheet of panels over a web video: a frosted column on the picture's side holding every panel the viewer opened
/// from the watch bar, stacked top to bottom, each with its name, what it holds and a close button, and each scrolling on
/// its own. Dividers between them share out the height and a grip at the edge widens or narrows the column. The picture
/// behind keeps the whole window; only the chrome around the sheet gives way.
@MainActor
final class WebWatchModal: View {
    /// What one pane shows: a panel's name, its detail line, its view and its share of the sheet's height.
    struct Content {
        let panel: WebWatchLayout.Panel
        let title: String
        let detail: String?
        let view: View
        let share: Float
    }

    var side: WebWatchLayout.Side = .right { didSet { setNeedsLayout() } }
    var width: Float = WebWatchLayout.defaultWidth { didSet { setNeedsLayout() } }
    /// Where the sheet starts, below the watch bar.
    var topInset: Float = 0 { didSet { setNeedsLayout() } }
    var onClose: ((WebWatchLayout.Panel) -> Void)?
    var onResize: ((Point) -> Void)?
    var onResizeEnd: (() -> Void)?
    /// A divider moved by a share of the sheet's height: the index of the pane above it and how far.
    var onDivide: ((Int, Float) -> Void)?
    var onDivideEnd: (() -> Void)?

    private var panes: [WebWatchPane] = []
    private var dividers: [WebWatchDivider] = []
    private var shares: [Float] = []
    private let edge = WebWatchEdge()
    private var appear = Animated(0)
    private var hiding = false
    private var activePanel: WebWatchLayout.Panel?

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        edge.onDrag = { [weak self] point in self?.onResize?(point) }
        edge.onRelease = { [weak self] in self?.onResizeEnd?() }
        addSubview(edge)
        isHidden = true
    }

    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .default }
    override var accessibilityRole: AccessibilityRole { .dialog }
    override var accessibilityLabel: String? { WebWatchCopy.title }
    override var isFocusScope: Bool { true }
    override var canBecomeFocused: Bool { true }

    /// The panels the sheet shows now, top to bottom, while it is up.
    var panels: [WebWatchLayout.Panel] { isHidden || hiding ? [] : panes.map(\.panel) }

    /// The sheet's place: the configured side, below the bar, never covering the whole picture.
    var sheet: Rect {
        let margin = Theme.current.metrics.tv(40)
        let room = max(bounds.width - margin * 2 - WebWatchLayout.leastPictureWidth, Theme.current.metrics.tv(560))
        let width = min(self.width, room)
        let x = side == .right ? bounds.maxX - margin - width : margin
        let height = max(bounds.height - margin - topInset, 1)
        return Rect(x: x, y: topInset, width: width, height: height)
    }

    private var dividerHeight: Float { Theme.current.metrics.tv(20) }

    /// The hit test reaches only the sheet and its grip: the picture and the transport around it keep their own clicks.
    override func hitTest(_ point: Point) -> View? {
        guard !isHidden, alpha > 0.01 else { return nil }
        let area = sheet.insetBy(-Theme.current.metrics.tv(24), 0)
        guard area.contains(point) else { return nil }
        return super.hitTest(point) ?? self
    }

    /// A click on the sheet's own glass does nothing, rather than reaching the picture and pausing.
    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool { true }

    /// The wheel over the sheet scrolls the pane under it, or nothing once that pane is at its end; it never reaches the
    /// picture, where it would seek.
    override func scrolled(_ event: ScrollEvent) -> Bool { true }

    /// Shows `contents` as the sheet's panes, keeping the view and scroll place of every panel that stays.
    func show(_ contents: [Content]) {
        guard !contents.isEmpty else {
            hide()
            return
        }
        var kept: [WebWatchPane] = []
        for content in contents {
            let pane = panes.first { $0.panel == content.panel } ?? makePane(for: content.panel)
            pane.title = content.title
            pane.detail = content.detail
            pane.setContent(content.view)
            kept.append(pane)
        }
        for pane in panes where !kept.contains(where: { $0 === pane }) { pane.removeFromSuperview() }
        let added = kept.first { pane in !panes.contains { $0 === pane } }
        panes = kept
        shares = contents.map(\.share)
        if let added { activePanel = added.panel } else if !panes.contains(where: { $0.panel == activePanel }) { activePanel = panes.last?.panel }
        syncDividers()
        hiding = false
        isHidden = false
        appear.set(1, animation: .timed(duration: 0.18, curve: .easeOut))
        startAnimating()
        setNeedsLayout()
        setNeedsDisplay()
    }

    func update(detail: String?, for panel: WebWatchLayout.Panel) {
        panes.first { $0.panel == panel }?.detail = detail
    }

    /// A panel changed what it holds, so its pane takes the new size.
    func relayout() {
        panes.forEach { $0.relayout() }
        setNeedsLayout()
    }

    func hide(animated: Bool = true) {
        guard !isHidden else { return }
        guard animated else {
            isHidden = true
            hiding = false
            appear.reset(0)
            return
        }
        hiding = true
        appear.set(0, animation: .timed(duration: 0.16, curve: .easeIn))
        startAnimating()
    }

    private func makePane(for panel: WebWatchLayout.Panel) -> WebWatchPane {
        let pane = WebWatchPane(panel: panel)
        pane.onClose = { [weak self] in self?.onClose?(panel) }
        pane.onActive = { [weak self] in self?.activePanel = panel }
        insertSubview(pane, below: edge)
        return pane
    }

    private func syncDividers() {
        let needed = max(panes.count - 1, 0)
        while dividers.count > needed { dividers.removeLast().removeFromSuperview() }
        while dividers.count < needed {
            let divider = WebWatchDivider()
            let index = dividers.count
            divider.onDrag = { [weak self] delta in
                guard let self else { return }
                let room = self.paneRoom
                guard room > 0 else { return }
                self.onDivide?(index, delta / room)
            }
            divider.onRelease = { [weak self] in self?.onDivideEnd?() }
            insertSubview(divider, below: edge)
            dividers.append(divider)
        }
    }

    /// The height the panes share, less the dividers between them.
    private var paneRoom: Float {
        max(sheet.height - dividerHeight * Float(max(panes.count - 1, 0)), 1)
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = appear.advance(dt)
        alpha = appear.value
        if hiding, appear.value <= 0.001, !appear.isAnimating {
            isHidden = true
            hiding = false
        }
        setNeedsDisplay()
        return moving
    }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        let pane = panes.first { $0.panel == activePanel } ?? panes.last
        switch event.key {
        case .escape, .back:
            if let pane { onClose?(pane.panel) }
            return true
        default:
            return pane?.scroll(event) ?? false
        }
    }

    override func layoutSubviews() {
        let sheet = sheet
        let room = paneRoom
        let total = shares.reduce(Float(0), +)
        var y = sheet.minY
        for (index, pane) in panes.enumerated() {
            let share = total > 0 && shares.indices.contains(index) ? shares[index] / total : 1 / Float(panes.count)
            let height = index == panes.count - 1 ? sheet.maxY - y : (room * share).rounded()
            pane.frame = Rect(x: sheet.minX, y: y, width: sheet.width, height: max(height, 1))
            y += height
            if dividers.indices.contains(index) {
                dividers[index].frame = Rect(x: sheet.minX, y: y, width: sheet.width, height: dividerHeight)
                y += dividerHeight
            }
        }
        let edgeWidth = Theme.current.metrics.tv(24)
        edge.frame = Rect(x: side == .right ? sheet.minX - edgeWidth : sheet.maxX, y: sheet.minY, width: edgeWidth, height: sheet.height)
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let metrics = Theme.current.metrics
        let sheet = sheet
        context.shadow(sheet, radius: metrics.radiusL, blur: metrics.tv(80), offsetY: metrics.tv(24), opacity: 0.4)
        GlassStyle.frostedSheet(in: sheet, radius: metrics.radiusL, scale: scale, dark: true, veil: 0.82, context: &context)
    }
}

/// One panel in the sheet: its name and detail line over a close button, and its view on a page that scrolls on its own.
@MainActor
final class WebWatchPane: View {
    let panel: WebWatchLayout.Panel
    var title = "" { didSet { if title != oldValue { titleLabel.text = title; setNeedsLayout() } } }
    var detail: String? { didSet { if detail != oldValue { detailLabel.text = detail ?? ""; setNeedsLayout() } } }
    var onClose: (() -> Void)?
    /// The pointer came over the pane, so the keyboard's scrolling goes to it.
    var onActive: (() -> Void)?

    private let page = PageView()
    private let titleLabel = Label("", font: Theme.current.type.headline, color: Theme.current.palette.label, maxLines: 1)
    private let detailLabel = Label("", font: Theme.current.type.footnote, color: Theme.current.palette.labelSecondary, maxLines: 1)
    private let closeButton = ButtonView(style: .plain, title: nil, symbol: "xmark")
    private var content: View?

    init(panel: WebWatchLayout.Panel) {
        self.panel = panel
        super.init()
        closeButton.spokenTitle = WebWatchCopy.closePanel
        closeButton.onPress = { [weak self] in self?.onClose?() }
        page.showsIndicator = true
        page.bottomInset = Theme.current.metrics.tv(24)
        [page, titleLabel, detailLabel, closeButton].forEach(addSubview)
    }

    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .default }
    override var accessibilityRole: AccessibilityRole { .group }
    override var accessibilityLabel: String? { title }

    private var titleHeight: Float { titleLabel.sizeThatFits(Size(width: bounds.width, height: 0)).height }
    private var detailHeight: Float { detailLabel.text.isEmpty ? 0 : detailLabel.sizeThatFits(Size(width: bounds.width, height: 0)).height }
    private var headerHeight: Float {
        let metrics = Theme.current.metrics
        let lines = titleHeight + (detailHeight > 0 ? metrics.tv(4) + detailHeight : 0)
        return max(lines + metrics.tv(40), closeSide + metrics.tv(12))
    }
    private var inset: Float { Theme.current.metrics.tv(40) }
    private var closeSide: Float { Theme.current.metrics.tv(64) }

    override func pointerEntered() {
        onActive?()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        onActive?()
        return true
    }

    func setContent(_ view: View) {
        guard content !== view else { return }
        content?.removeFromSuperview()
        content = view
        page.setSections([view])
        page.setOffset(0, animated: false)
        if let transcript = view as? WebWatchTranscriptView {
            transcript.onReveal = { [weak self, weak view] rect in
                guard let self, let view else { return }
                self.page.reveal(rect, of: view, animated: true)
            }
        }
        setNeedsLayout()
    }

    func relayout() {
        page.setNeedsLayout()
        setNeedsLayout()
    }

    /// The keyboard's scrolling of the pane: arrows a step, Page Up and Down a screen, Home and End the ends.
    func scroll(_ event: KeyEvent) -> Bool {
        let step = Theme.current.metrics.tv(220)
        switch event.key {
        case .up: page.setOffset(page.offset - step, animated: true)
        case .down: page.setOffset(page.offset + step, animated: true)
        case .pageUp: page.setOffset(page.offset - page.frame.height * 0.85, animated: true)
        case .pageDown: page.setOffset(page.offset + page.frame.height * 0.85, animated: true)
        case .home: page.setOffset(0, animated: true)
        case .end: page.setOffset(page.maximumOffset, animated: true)
        default: return false
        }
        return true
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let textWidth = max(bounds.width - inset * 2 - closeSide - metrics.tv(16), 1)
        let header = headerHeight
        let lines = titleHeight + (detailHeight > 0 ? metrics.tv(4) + detailHeight : 0)
        let top = ((header - lines) / 2).rounded()
        titleLabel.frame = Rect(x: inset, y: top, width: textWidth, height: titleHeight)
        detailLabel.isHidden = detailHeight == 0
        detailLabel.frame = Rect(x: inset, y: titleLabel.frame.maxY + metrics.tv(4), width: textWidth, height: detailHeight)
        closeButton.frame = Rect(x: bounds.width - inset - closeSide + metrics.tv(10), y: (header - closeSide) / 2,
                                 width: closeSide, height: closeSide)
        let pageTop = min(header, bounds.height)
        page.frame = Rect(x: 0, y: pageTop, width: bounds.width, height: max(bounds.height - pageTop, 1))
    }

    override func draw(_ context: inout DrawContext) {
        let theme = Theme.current
        context.fill(Rect(x: inset, y: headerHeight - 1, width: bounds.width - inset * 2, height: 1), color: theme.palette.separator)
    }
}

/// The rule between two panes: a drag moves it, giving one pane's height to the other, and the shares are kept.
@MainActor
final class WebWatchDivider: View {
    var onDrag: ((Float) -> Void)?
    var onRelease: (() -> Void)?
    private var dragFrom: Float?
    private var hover = Animated(0)

    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .default }

    override func pointerEntered() {
        hover.set(1, animation: .fade)
        startAnimating()
    }

    override func pointerExited() {
        guard dragFrom == nil else { return }
        hover.set(0, animation: .fade)
        startAnimating()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary else { return false }
        dragFrom = transformToWindow.apply(point).y
        return true
    }

    override func pointerDragged(to point: Point) {
        guard let from = dragFrom else { return }
        let y = transformToWindow.apply(point).y
        dragFrom = y
        onDrag?(y - from)
    }

    override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard dragFrom != nil else { return }
        dragFrom = nil
        if !inside {
            hover.set(0, animation: .fade)
            startAnimating()
        }
        onRelease?()
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = hover.advance(dt)
        setNeedsDisplay()
        return moving
    }

    override func draw(_ context: inout DrawContext) {
        let theme = Theme.current
        let inset = theme.metrics.tv(24)
        context.fill(Rect(x: inset, y: (bounds.height - 1) / 2, width: bounds.width - inset * 2, height: 1),
                     color: theme.palette.label.withAlpha(0.14))
        guard hover.value > 0.01 else { return }
        let grip = Rect(x: bounds.width / 2 - theme.metrics.tv(36), y: bounds.height / 2 - 2, width: theme.metrics.tv(72), height: 4)
        context.fill(grip, radius: 2, color: theme.palette.label.withAlpha(0.45 * hover.value))
    }
}

/// The grip between the picture and a sheet: a drag widens or narrows the sheet, and the width is kept.
@MainActor
final class WebWatchEdge: View {
    var onDrag: ((Point) -> Void)?
    var onRelease: (() -> Void)?
    private var dragging = false
    private var hover = Animated(0)

    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .default }

    override func pointerEntered() {
        hover.set(1, animation: .fade)
        startAnimating()
    }

    override func pointerExited() {
        hover.set(0, animation: .fade)
        startAnimating()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary else { return false }
        dragging = true
        return true
    }

    override func pointerDragged(to point: Point) {
        guard dragging else { return }
        onDrag?(transformToWindow.apply(point))
    }

    override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard dragging else { return }
        dragging = false
        onRelease?()
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = hover.advance(dt)
        setNeedsDisplay()
        return moving
    }

    override func draw(_ context: inout DrawContext) {
        guard hover.value > 0.01 else { return }
        let width: Float = 2
        let bar = Rect(x: (bounds.width - width) / 2, y: bounds.height * 0.5 - bounds.height * 0.12, width: width, height: bounds.height * 0.24)
        context.fill(bar, radius: width / 2, color: Theme.current.palette.label.withAlpha(0.35 * hover.value))
    }
}
