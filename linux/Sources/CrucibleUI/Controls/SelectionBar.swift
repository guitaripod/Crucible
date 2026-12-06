import Foundation
import Kiln

/// The bar that floats over a grid while titles are picked (the toolbar of `UICollectionView` editing): how many are picked,
/// Select All, what can be done to them, and Done. The actions keep their names; those the bar has no width for move, in
/// order, into a More menu at its end.
@MainActor
public final class SelectionBarView: View {
    public struct Action: Hashable, Sendable {
        public var id: String
        public var title: String
        public var symbol: Symbol
        public var isDestructive: Bool

        public init(id: String, title: String, symbol: Symbol, isDestructive: Bool = false) {
            self.id = id
            self.title = title
            self.symbol = symbol
            self.isDestructive = isDestructive
        }
    }

    /// An action chosen, with where its button sits in the window for a menu or question to open from.
    public var onAction: ((String, Rect) -> Void)?
    public var onSelectAll: (() -> Void)?
    public var onDone: (() -> Void)?

    private var countText = ""
    private let selectAll = ButtonView(style: .plain, title: "")
    private let done = ButtonView(style: .primary, title: "")
    private let more = ButtonView(style: .glass, title: nil, symbol: Symbol("ellipsis"))
    private var actions: [Action] = []
    private var buttons: [String: ButtonView] = [:]
    private var overflow: [Action] = []

    public init() {
        super.init()
        selectAll.onPress = { [weak self] in self?.onSelectAll?() }
        done.onPress = { [weak self] in self?.onDone?() }
        more.spokenTitle = Strings.lookup("More")
        more.isHidden = true
        more.onPress = { [weak self] in self?.presentOverflow() }
        addSubview(selectAll)
        addSubview(more)
        addSubview(done)
    }

    public override var preferredFocusView: View? { actions.first.flatMap { buttons[$0.id] } ?? done }

    /// Shows `count` ("12 Selected"), the Select All button's title, the actions, and Done's title.
    public func update(count: String, selectAllTitle: String, doneTitle: String, actions newActions: [Action]) {
        countText = count
        selectAll.title = selectAllTitle
        done.title = doneTitle
        actions = newActions
        var next: [String: ButtonView] = [:]
        for action in newActions {
            let button = buttons[action.id] ?? ButtonView(style: .glass, title: action.title, symbol: action.symbol)
            button.symbol = action.symbol
            button.spokenTitle = action.title
            button.isDestructive = action.isDestructive
            button.onPress = { [weak self, weak button] in
                guard let self, let button else { return }
                self.onAction?(action.id, button.frameInWindow)
            }
            if button.superview == nil { addSubview(button) }
            next[action.id] = button
        }
        for (id, button) in buttons where next[id] == nil { button.removeFromSuperview() }
        buttons = next
        setNeedsLayout()
        setNeedsDisplay()
    }

    private var padding: Float { Theme.current.metrics.tv(20) }
    private var spacing: Float { Theme.current.metrics.tv(16) }
    private var countInset: Float { padding + Theme.current.metrics.tv(12) }

    private var countLayout: TextLayout? {
        guard !countText.isEmpty, let scale = window?.scale else { return nil }
        return TextLayout(countText, font: Theme.current.type.control, scale: scale)
    }

    private static let unbounded = Size(width: 10_000, height: 10_000)

    /// The bar's height, and the width it takes with every action named, or `size`'s width when that is less.
    public override func sizeThatFits(_ size: Size) -> Size {
        let height = Theme.current.metrics.primaryControlHeight + padding * 2
        let named = actions.reduce(Float(0)) { $0 + actionWidth($1) + spacing }
        return Size(width: min(size.width, leadingWidth + named + trailingWidth), height: height)
    }

    /// The count and Select All, up to where the actions begin.
    private var leadingWidth: Float {
        countInset + (countLayout?.size.width ?? 0) + spacing + selectAll.sizeThatFits(Self.unbounded).width + spacing * 2
    }

    /// Done and the room before it.
    private var trailingWidth: Float {
        spacing + done.sizeThatFits(Self.unbounded).width + padding
    }

    private func actionWidth(_ action: Action) -> Float {
        (buttons[action.id] ?? ButtonView(style: .glass, title: action.title, symbol: action.symbol)).sizeThatFits(Self.unbounded).width
    }

    public override func layoutSubviews() {
        let side = Theme.current.metrics.primaryControlHeight
        let y = padding
        var x = countInset + (countLayout?.size.width ?? 0) + spacing
        let selectAllWidth = selectAll.sizeThatFits(Self.unbounded).width
        selectAll.frame = Rect(x: x, y: y, width: selectAllWidth, height: side)
        x += selectAllWidth + spacing * 2
        let shown = fitting(in: frame.width - leadingWidth - trailingWidth, moreWidth: side + spacing)
        overflow = Array(actions.dropFirst(shown))
        for (index, action) in actions.enumerated() {
            guard let button = buttons[action.id] else { continue }
            button.isHidden = index >= shown
            guard index < shown else { continue }
            let width = button.sizeThatFits(Self.unbounded).width
            button.frame = Rect(x: x, y: y, width: width, height: side)
            x += width + spacing
        }
        more.isHidden = overflow.isEmpty
        more.frame = Rect(x: x, y: y, width: side, height: side)
        let doneWidth = done.sizeThatFits(Self.unbounded).width
        done.frame = Rect(x: frame.width - padding - doneWidth, y: y, width: doneWidth, height: side)
    }

    /// How many actions, in order, keep a named button in `room`; when not all of them do, More takes `moreWidth` of it.
    private func fitting(in room: Float, moreWidth: Float) -> Int {
        let widths = actions.map { actionWidth($0) + spacing }
        if widths.reduce(0, +) <= room { return actions.count }
        var used = moreWidth
        var count = 0
        for width in widths {
            guard used + width <= room else { break }
            used += width
            count += 1
        }
        return count
    }

    /// Opens the actions the bar had no room for, under More.
    private func presentOverflow() {
        guard let window, !overflow.isEmpty else { return }
        let anchor = more.frameInWindow
        let items = overflow.map { MenuView.Item(id: $0.id, title: $0.title, symbol: $0.symbol, isDestructive: $0.isDestructive) }
        let menu = MenuView(items: items, anchor: anchor)
        menu.onSelect = { [weak self] item in self?.onAction?(item.id, anchor) }
        menu.present(in: window)
    }

    public override func draw(_ context: inout DrawContext) {
        let theme = Theme.current
        let scale = window?.scale ?? 1
        GlassStyle.frostedSheet(in: bounds, radius: bounds.height / 2, scale: scale, dark: theme.palette.appearance == .dark, veil: 0.86,
                                context: &context)
        if let layout = countLayout {
            let y = ((bounds.height - layout.size.height) / 2 * scale).rounded() / scale
            context.text(layout, at: Point(x: countInset, y: y), color: theme.palette.label)
        }
    }
}
