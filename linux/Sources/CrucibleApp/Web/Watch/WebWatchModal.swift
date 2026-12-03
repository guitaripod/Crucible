import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln

/// A panel's sheet over a web video: a frosted page on the picture's side, opened from the watch bar, with the panel's
/// name, what it holds, a close button and a grip that widens or narrows it. The picture behind keeps the whole window;
/// only the chrome around the sheet gives way.
@MainActor
final class WebWatchModal: View {
    var side: WebWatchLayout.Side = .right { didSet { setNeedsLayout() } }
    var width: Float = WebWatchLayout.defaultWidth { didSet { setNeedsLayout() } }
    /// Where the sheet starts, below the watch bar.
    var topInset: Float = 0 { didSet { setNeedsLayout() } }
    private(set) var panel: WebWatchLayout.Panel?
    var onClose: (() -> Void)?
    var onResize: ((Point) -> Void)?
    var onResizeEnd: (() -> Void)?

    private let page = PageView()
    private let titleLabel = Label("", font: Theme.current.type.headline, color: Theme.current.palette.label, maxLines: 1)
    private let detailLabel = Label("", font: Theme.current.type.footnote, color: Theme.current.palette.labelSecondary, maxLines: 1)
    private let closeButton = ButtonView(style: .plain, title: nil, symbol: "xmark")
    private let edge = WebWatchEdge()
    private var content: View?
    private var appear = Animated(0)
    private var hiding = false

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        closeButton.spokenTitle = String(localized: "Close", comment: "Button that closes a panel")
        closeButton.onPress = { [weak self] in self?.onClose?() }
        edge.onDrag = { [weak self] point in self?.onResize?(point) }
        edge.onRelease = { [weak self] in self?.onResizeEnd?() }
        page.showsIndicator = true
        page.bottomInset = Theme.current.metrics.tv(24)
        [page, titleLabel, detailLabel, closeButton, edge].forEach(addSubview)
        isHidden = true
    }

    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .default }
    override var accessibilityRole: AccessibilityRole { .dialog }
    override var accessibilityLabel: String? { titleLabel.text }
    override var isFocusScope: Bool { true }
    override var canBecomeFocused: Bool { true }

    /// The sheet's place: the configured side, below the bar, never covering the whole picture.
    var sheet: Rect {
        let margin = Theme.current.metrics.tv(40)
        let room = max(bounds.width - margin * 2 - WebWatchLayout.leastPictureWidth, Theme.current.metrics.tv(560))
        let width = min(self.width, room)
        let x = side == .right ? bounds.maxX - margin - width : margin
        let height = max(bounds.height - margin - topInset, 1)
        return Rect(x: x, y: topInset, width: width, height: height)
    }

    private var headerHeight: Float { Theme.current.metrics.tv(92) }
    private var inset: Float { Theme.current.metrics.tv(40) }
    private var closeSide: Float { Theme.current.metrics.tv(64) }

    /// The hit test reaches only the sheet and its grip: the picture and the transport around it keep their own clicks.
    override func hitTest(_ point: Point) -> View? {
        guard !isHidden, alpha > 0.01 else { return nil }
        let area = sheet.insetBy(-Theme.current.metrics.tv(24), 0)
        guard area.contains(point) else { return nil }
        return super.hitTest(point)
    }

    func show(_ panel: WebWatchLayout.Panel, title: String, detail: String?, content: View) {
        let switched = self.panel != panel || self.content !== content
        self.panel = panel
        titleLabel.text = title
        detailLabel.text = detail ?? ""
        if self.content !== content {
            self.content?.removeFromSuperview()
            self.content = content
            page.setSections([content])
        }
        if let transcript = content as? WebWatchTranscriptView {
            transcript.onReveal = { [weak self, weak content] rect in
                guard let self, let content else { return }
                self.page.reveal(rect, of: content, animated: true)
            }
        }
        if switched { page.setOffset(0, animated: false) }
        page.setNeedsLayout()
        hiding = false
        isHidden = false
        appear.set(1, animation: .timed(duration: 0.18, curve: .easeOut))
        startAnimating()
        setNeedsLayout()
        setNeedsDisplay()
    }

    func update(detail: String?) {
        detailLabel.text = detail ?? ""
        setNeedsLayout()
    }

    /// A panel changed what it holds, so its page takes the new size.
    func relayout() {
        page.setNeedsLayout()
        setNeedsLayout()
    }

    func hide(animated: Bool = true) {
        guard !isHidden else { return }
        guard animated else {
            isHidden = true
            hiding = false
            appear.reset(0)
            panel = nil
            return
        }
        hiding = true
        appear.set(0, animation: .timed(duration: 0.16, curve: .easeIn))
        startAnimating()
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
        let step = Theme.current.metrics.tv(220)
        switch event.key {
        case .escape, .back:
            onClose?()
        case .up:
            page.setOffset(page.offset - step, animated: true)
        case .down:
            page.setOffset(page.offset + step, animated: true)
        case .pageUp:
            page.setOffset(page.offset - page.frame.height * 0.85, animated: true)
        case .pageDown:
            page.setOffset(page.offset + page.frame.height * 0.85, animated: true)
        case .home:
            page.setOffset(0, animated: true)
        case .end:
            page.setOffset(page.maximumOffset, animated: true)
        default:
            return false
        }
        return true
    }

    override func layoutSubviews() {
        let sheet = sheet
        titleLabel.frame = Rect(x: sheet.minX + inset, y: sheet.minY + Theme.current.metrics.tv(28),
                                width: max(sheet.width - inset * 2 - closeSide - Theme.current.metrics.tv(16), 1),
                                height: Theme.current.metrics.tv(34))
        detailLabel.isHidden = detailLabel.text.isEmpty
        detailLabel.frame = Rect(x: sheet.minX + inset, y: sheet.minY + Theme.current.metrics.tv(62),
                                 width: max(sheet.width - inset * 2 - closeSide - Theme.current.metrics.tv(16), 1),
                                 height: Theme.current.metrics.tv(24))
        closeButton.frame = Rect(x: sheet.maxX - inset - closeSide + Theme.current.metrics.tv(10), y: sheet.minY + Theme.current.metrics.tv(20),
                                 width: closeSide, height: closeSide)
        page.frame = Rect(x: sheet.minX, y: sheet.minY + headerHeight, width: sheet.width, height: max(sheet.height - headerHeight, 1))
        let edgeWidth = Theme.current.metrics.tv(24)
        edge.frame = Rect(x: side == .right ? sheet.minX - edgeWidth : sheet.maxX, y: sheet.minY, width: edgeWidth, height: sheet.height)
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        let sheet = sheet
        context.shadow(sheet, radius: metrics.radiusL, blur: metrics.tv(80), offsetY: metrics.tv(24), opacity: 0.4)
        GlassStyle.frostedSheet(in: sheet, radius: metrics.radiusL, scale: scale, dark: true, veil: 0.82, context: &context)
        context.fill(Rect(x: sheet.minX + inset, y: sheet.minY + headerHeight - 1, width: sheet.width - inset * 2, height: 1),
                     color: theme.palette.separator)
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
