import Foundation
import Kiln

/// Five stars in ten half steps. They show the title's rating until the keyboard or the pointer is on them; then they fill up to
/// the step that would be given, with a bar under it, and Return or a click gives it.
@MainActor
public final class StarRowView: View {
    public var onCommit: ((Int) -> Void)?
    /// The step the pointer or the keyboard is on, or nil once neither is on the stars.
    public var onPreview: ((Int?) -> Void)?
    private let side: Float
    private let start: Int
    private var rating: Int
    private var cursorValue: Int
    private var hoverValue: Int?

    /// `starSide` is a star's width in the Apple TV's points, and `start` the step the keyboard begins on while there is no rating.
    public init(halfStars: Int, starSide: Float = 92, start: Int = 1) {
        rating = halfStars
        side = starSide
        self.start = start
        cursorValue = halfStars > 0 ? halfStars : start
        super.init()
    }

    /// Shows another rating, or none for nil; the keyboard goes on from it.
    public func show(_ halfStars: Int?) {
        rating = halfStars ?? 0
        cursorValue = rating > 0 ? rating : start
        setNeedsDisplay()
    }

    private var starSide: Float { Theme.current.metrics.tv(side) }
    private var gap: Float { Theme.current.metrics.tv(side * 0.15) }
    public var preferredWidth: Float { starSide * 5 + gap * 4 }
    public var preferredHeight: Float { starSide + Theme.current.metrics.tv(24) }

    public override var canBecomeFocused: Bool { true }
    public override var isPointerInteractive: Bool { true }

    public override func focusDidChange(focused: Bool, animated: Bool) { previewChanged() }
    public override func focusVisibilityDidChange(_ visible: Bool) { if isFocused { previewChanged() } }

    /// The step under the pointer, else the keyboard's while its focus shows here.
    private var preview: Int? {
        hoverValue ?? (isFocused && (window?.isFocusVisible ?? false) ? cursorValue : nil)
    }

    private var shown: Int { preview ?? rating }

    private func previewChanged() {
        onPreview?(preview)
        setNeedsDisplay()
    }

    public override func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.key == .left || event.key == .right, event.modifiers.isEmpty else { return false }
        guard window?.isFocusVisible == true else { return false }
        cursorValue = min(max(cursorValue + (event.key == .left ? -1 : 1), 1), 10)
        previewChanged()
        return true
    }

    public override func activate() {
        onCommit?(cursorValue)
    }

    /// The half step under `point`: the left half of a star is its odd step.
    private func step(at point: Point) -> Int {
        let pitch = starSide + gap
        let star = min(max(Int(point.x / pitch), 0), 4)
        let within = point.x - Float(star) * pitch
        return star * 2 + (within < starSide / 2 ? 1 : 2)
    }

    public override func pointerMoved(to point: Point) {
        let next = step(at: point)
        guard next != hoverValue else { return }
        hoverValue = next
        previewChanged()
    }

    public override func pointerExited() {
        hoverValue = nil
        previewChanged()
    }

    public override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary else { return false }
        cursorValue = step(at: point)
        onCommit?(cursorValue)
        return true
    }

    public override func draw(_ context: inout DrawContext) {
        let palette = Theme.current.palette
        for star in 0..<5 {
            let rect = Rect(x: Float(star) * (starSide + gap), y: 0, width: starSide, height: starSide)
            let filled = shown - star * 2
            context.symbol("star", in: rect, color: palette.labelTertiary)
            if filled >= 2 {
                context.symbol("star.fill", in: rect, color: palette.accent)
            } else if filled == 1 {
                context.clipped(to: Rect(x: rect.x, y: rect.y, width: rect.width / 2, height: rect.height)) { half in
                    half.symbol("star.fill", in: rect, color: palette.accent)
                }
            }
        }
        guard let preview else { return }
        let half = starSide / 2
        let x = Float((preview - 1) / 2) * (starSide + gap) + Float((preview - 1) % 2) * half
        let bar = Theme.current.metrics.tv(6)
        context.fill(Rect(x: x + 3, y: preferredHeight - bar, width: half - 6, height: bar), radius: 3, color: palette.accent)
    }
}
