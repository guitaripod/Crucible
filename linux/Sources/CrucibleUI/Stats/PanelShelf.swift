import Foundation
import Kiln

/// A shelf of panels each as wide as it asks to be (`TVStatsSection.binges` and `.superlatives`): a headline over a
/// sideways row that scrolls like a card shelf, with the edge arrows on hover, and keeps the focused panel in view.
@MainActor
public final class PanelShelfView: View {
    /// The headline over the row.
    public var title: String {
        didSet {
            headerLabel.text = title
            setNeedsLayout()
        }
    }
    private let height: Float
    private let scroller = ScrollView(axis: .horizontal)
    private let headerLabel = Label(font: Theme.current.type.headline, color: Theme.current.palette.label)
    private let leadingArrow = ShelfArrow(direction: .left)
    private let trailingArrow = ShelfArrow(direction: .right)
    private var panels: [View] = []
    private var hovering = false
    /// Lays the panels out in lines down the page, sharing each line's width, instead of one row that scrolls sideways: a
    /// narrow column of a title page's board, where a sideways row would show one panel and cut the next.
    public var wraps = false {
        didSet {
            guard wraps != oldValue else { return }
            superview?.setNeedsLayout()
            setNeedsLayout()
        }
    }

    /// `height` is the panels' height; each panel's width is what it asks for at that height.
    public init(title: String, height: Float) {
        self.title = title
        self.height = height
        super.init()
        scroller.showsIndicator = false
        headerLabel.isHeading = true
        headerLabel.text = title
        [scroller, headerLabel, leadingArrow, trailingArrow].forEach(addSubview)
        leadingArrow.onPress = { [weak self] in self?.page(-1) }
        trailingArrow.onPress = { [weak self] in self?.page(1) }
        scroller.onScroll = { [weak self] _ in self?.updateArrows() }
    }

    public override var remembersFocus: Bool { true }
    public override var preferredFocusView: View? { panels.first }

    /// Shows `views` in order; the same panels again change nothing, so a refresh that keeps the cards keeps their focus.
    public func setPanels(_ views: [View]) {
        guard views.count != panels.count || zip(views, panels).contains(where: { $0 !== $1 }) else { return }
        panels.forEach { $0.removeFromSuperview() }
        panels = views
        views.forEach(scroller.addSubview)
        setNeedsLayout()
    }

    public override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        return Size(width: size.width, height: metrics.shelfHeaderHeight + metrics.shelfTopInset + rowsHeight(width: size.width) + metrics.shelfBottomInset)
    }

    /// How many panels share a line when the shelf wraps at `width`: as many as fit at the first panel's own width.
    private func perLine(width: Float) -> Int {
        let metrics = Theme.current.metrics
        let available = width - pageSideMargin * 2
        let natural = panels.first.map { $0.sizeThatFits(Size(width: available, height: height)).width } ?? available
        return max(Int(((available + metrics.gutter) / (natural + metrics.gutter)).rounded(.down)), 1)
    }

    /// The height of the panels' row, or of all their lines when the shelf wraps.
    private func rowsHeight(width: Float) -> Float {
        guard wraps, !panels.isEmpty else { return height }
        let lines = Float((panels.count + perLine(width: width) - 1) / perLine(width: width))
        return lines * height + (lines - 1) * Theme.current.metrics.gutter
    }

    public override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let margin = pageSideMargin
        let titleSize = headerLabel.sizeThatFits(Size(width: frame.width - margin * 2, height: 100))
        headerLabel.frame = Rect(x: margin, y: metrics.shelfHeaderHeight - metrics.sectionSpacing - titleSize.height, width: titleSize.width, height: titleSize.height)
        scroller.frame = Rect(x: 0, y: metrics.shelfHeaderHeight, width: frame.width,
                              height: metrics.shelfTopInset + rowsHeight(width: frame.width) + metrics.shelfBottomInset)
        scroller.revealInsets = EdgeInsets(leading: margin, trailing: margin)
        if wraps {
            layoutLines(margin: margin)
            return
        }
        var x = margin
        for panel in panels {
            let width = panel.sizeThatFits(Size(width: frame.width, height: height)).width
            panel.frame = Rect(x: x, y: metrics.shelfTopInset, width: width, height: height)
            x += width + metrics.gutter
        }
        scroller.contentLength = x - metrics.gutter + margin
        let arrow = metrics.tv(72)
        let arrowY = metrics.shelfHeaderHeight + metrics.shelfTopInset + (height - arrow) / 2
        leadingArrow.frame = Rect(x: margin * 0.25, y: arrowY, width: arrow, height: arrow)
        trailingArrow.frame = Rect(x: frame.width - margin * 0.25 - arrow, y: arrowY, width: arrow, height: arrow)
        updateArrows()
    }

    /// The panels in lines that share the width between the margins, none scrolled out of sight and no arrows.
    private func layoutLines(margin: Float) {
        let metrics = Theme.current.metrics
        let count = perLine(width: frame.width)
        let width = ((frame.width - margin * 2 - Float(count - 1) * metrics.gutter) / Float(count)).rounded(.down)
        for (index, panel) in panels.enumerated() {
            let column = Float(index % count)
            let line = Float(index / count)
            panel.frame = Rect(x: margin + column * (width + metrics.gutter), y: metrics.shelfTopInset + line * (height + metrics.gutter),
                               width: width, height: height)
        }
        scroller.setOffset(0, animated: false)
        scroller.contentLength = frame.width
        leadingArrow.setShown(false)
        trailingArrow.setShown(false)
    }

    /// Scrolls about a screen's width sideways (the edge arrows).
    private func page(_ direction: Float) {
        let visible = frame.width - pageSideMargin * 2
        scroller.setOffset(scroller.offset + direction * visible * 0.8, animated: true)
    }

    private func updateArrows() {
        guard !wraps else { return }
        leadingArrow.setShown(hovering && scroller.offset > 1)
        trailingArrow.setShown(hovering && scroller.offset < scroller.maximumOffset - 1)
    }

    public override var isPointerInteractive: Bool { true }
    public override var cursor: Cursor { .default }

    public override func hitTest(_ point: Point) -> View? {
        let hit = super.hitTest(point)
        let inside = bounds.contains(point)
        if inside != hovering {
            hovering = inside
            updateArrows()
        }
        return hit
    }

    public override func pointerExited() {
        hovering = false
        updateArrows()
    }
}
