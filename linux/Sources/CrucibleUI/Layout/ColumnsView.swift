import Foundation
import Kiln

/// Sections standing side by side in one row of a page, so a wide window shows two or three short sections at once instead
/// of each alone on a line with the rest of the width empty: Home's Continue Watching beside Up Next, a title's cast beside
/// its community, statistics panels in columns. Each column stacks its sections top to bottom at its own width and keeps
/// the page's margins at its outer edges, with `gutter` between columns; the row is as tall as its tallest column. Up and
/// Down move within a column, Left and Right between them.
@MainActor
public final class ColumnsView: View {
    /// One column: its sections and how wide it stands, in points of content, or nil to share what the fixed ones leave.
    public struct Column {
        public var sections: [View]
        public var width: Float?

        public init(_ sections: [View], width: Float? = nil) {
            self.sections = sections
            self.width = width
        }
    }

    public var gutter: Float { didSet { if gutter != oldValue { setNeedsLayout() } } }
    private var stacks: [SectionStack] = []
    private var widths: [Float?] = []

    public init(gutter: Float = Theme.current.metrics.tv(64)) {
        self.gutter = gutter
        super.init()
    }

    public override var stacksFocusRows: Bool { true }

    /// Every section the columns hold, left column first.
    public var sections: [View] { stacks.flatMap(\.sections) }

    public func setColumns(_ columns: [Column]) {
        while stacks.count < columns.count {
            let stack = SectionStack()
            stacks.append(stack)
            addSubview(stack)
        }
        while stacks.count > columns.count {
            let stack = stacks.removeLast()
            stack.setSections([])
            stack.removeFromSuperview()
        }
        for (stack, column) in zip(stacks, columns) { stack.setSections(column.sections) }
        widths = columns.map(\.width)
        setNeedsLayout()
        superview?.setNeedsLayout()
    }

    /// The content width of each column across `width`: fixed columns keep theirs, shrunk alike when they overflow, and
    /// flexible ones share the rest.
    private func contentWidths(across width: Float) -> [Float] {
        let margin = pageSideMargin
        let available = max(width - margin * 2 - gutter * Float(max(stacks.count - 1, 0)), 0)
        let fixed = widths.compactMap { $0 }.reduce(0, +)
        let flexible = widths.filter { $0 == nil }.count
        let shrink = fixed > available && fixed > 0 ? available / fixed : 1
        let share = flexible > 0 ? max(available - fixed * shrink, 0) / Float(flexible) : 0
        return widths.map { ($0.map { $0 * shrink } ?? share).rounded(.down) }
    }

    public override func sizeThatFits(_ size: Size) -> Size {
        let inner = gutter / 2
        let heights = zip(stacks, contentWidths(across: size.width)).map { stack, width in
            stack.sideMargin = inner
            return stack.sizeThatFits(Size(width: width + inner * 2, height: size.height)).height
        }
        return Size(width: size.width, height: heights.max() ?? 0)
    }

    public override func layoutSubviews() {
        let inner = gutter / 2
        var x = pageSideMargin
        for (stack, width) in zip(stacks, contentWidths(across: frame.width)) {
            stack.sideMargin = inner
            let height = stack.sizeThatFits(Size(width: width + inner * 2, height: frame.height)).height
            stack.frame = Rect(x: x - inner, y: 0, width: width + inner * 2, height: height)
            x += width + gutter
        }
    }
}

/// One column of `ColumnsView`: its sections stacked at its width, with its own margins.
@MainActor
final class SectionStack: View, SideMarginProviding {
    private(set) var sections: [View] = []
    var sideMargin: Float = 0 { didSet { if sideMargin != oldValue { sections.forEach { $0.setNeedsLayout() }; setNeedsLayout() } } }
    var contentSideMargin: Float? { sideMargin }

    override var stacksFocusRows: Bool { true }
    override var remembersFocus: Bool { true }

    func setSections(_ views: [View]) {
        for section in sections where section.superview === self && !views.contains(where: { $0 === section }) { section.removeFromSuperview() }
        sections = views
        for view in views where view.superview !== self { addSubview(view) }
        setNeedsLayout()
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let height = sections.filter { !$0.isHidden }.reduce(Float(0)) { $0 + $1.sizeThatFits(Size(width: size.width, height: size.height)).height }
        return Size(width: size.width, height: height)
    }

    override func layoutSubviews() {
        var y: Float = 0
        for section in sections where !section.isHidden {
            let height = section.sizeThatFits(Size(width: frame.width, height: frame.height)).height
            section.frame = Rect(x: 0, y: y, width: frame.width, height: height)
            y += height
        }
    }
}

/// A section that knows how wide it needs to be to show all it holds without scrolling, so a wide page can stand it
/// beside others (`SectionPacker`); nil when it needs the whole line.
@MainActor
public protocol NaturalWidthProviding: AnyObject {
    func naturalWidth(margin: Float) -> Float?
}
