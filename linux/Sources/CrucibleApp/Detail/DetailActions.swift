import CrucibleUI
import Foundation
import Kiln

/// One button of a title page's action row (`TVDetailAction`): it runs something, or opens a menu of choices.
struct DetailAction {
    enum Behaviour {
        case run(() -> Void)
        case menu(title: String?, items: [MenuView.Item], choose: (MenuView.Item) -> Void)
    }

    /// Stable across rebuilds, so the focus stays on the same button when the page refreshes.
    var id: String
    var title: String
    var symbol: Symbol?
    var isPrimary = false
    var isEnabled = true
    var behaviour: Behaviour
}

/// A title page's actions: Play first in the accent, the rest glass, wrapping onto further lines where the window ends so
/// every one is in reach of a mouse, or kept to one line that ends in More where the page asks for it. A rebuild keeps
/// each button (and the focus on it) by its id, so a refresh after playback never moves the focus.
@MainActor
final class DetailActionRow: View {
    private var actions: [DetailAction] = []
    private var buttons: [String: ButtonView] = [:]
    /// Keeps the row to one line, the buttons that do not fit folded into a More menu at its end: a board's header, where a
    /// second line of buttons pushes every column down.
    var foldsToOneLine = false {
        didSet {
            guard foldsToOneLine != oldValue else { return }
            superview?.setNeedsLayout()
            setNeedsLayout()
        }
    }
    private lazy var more: ButtonView = {
        let button = ButtonView(style: .glass, title: String(localized: "More"), symbol: "ellipsis")
        button.onPress = { [weak self] in self?.presentFolded() }
        button.isHidden = true
        addSubview(button)
        return button
    }()
    private var folded: [DetailAction] = []
    /// The colour the primary button is filled with (Discover's Trakt purple); nil keeps the app's accent.
    var tint: Color? {
        didSet { for button in buttons.values { button.tint = tint } }
    }

    override var remembersFocus: Bool { true }
    override var preferredFocusView: View? { actions.first.flatMap { buttons[$0.id] } }

    func setActions(_ newActions: [DetailAction]) {
        actions = newActions
        var next: [String: ButtonView] = [:]
        for action in newActions {
            let style: ButtonView.Style = action.isPrimary ? .primary : .glass
            let button = buttons[action.id] ?? ButtonView(style: style, title: action.title, symbol: action.symbol)
            button.style = style
            button.title = action.title
            if case .menu = action.behaviour {
                button.symbol = "chevron.down"
                button.symbolTrailing = true
            } else {
                button.symbol = action.symbol
                button.symbolTrailing = false
            }
            button.isEnabled = action.isEnabled
            button.tint = tint
            button.onPress = { [weak self, weak button] in
                guard let self, let button else { return }
                self.perform(action, from: button)
            }
            if button.superview == nil { addSubview(button) }
            next[action.id] = button
        }
        for (id, button) in buttons where next[id] == nil { button.removeFromSuperview() }
        buttons = next
        setNeedsLayout()
    }

    /// The folded actions as a menu under More; one that opens a menu of its own opens it from More.
    private func presentFolded() {
        guard let window, !folded.isEmpty else { return }
        let actions = folded
        let items = actions.map { MenuView.Item(id: $0.id, title: $0.title, symbol: $0.symbol) }
        let menu = MenuView(title: nil, items: items, anchor: more.frameInWindow)
        menu.onSelect = { [weak self] chosen in
            guard let self, let action = actions.first(where: { $0.id == chosen.id }) else { return }
            self.perform(action, from: self.more)
        }
        menu.present(in: window)
    }

    private func perform(_ action: DetailAction, from button: ButtonView) {
        switch action.behaviour {
        case .run(let run):
            run()
        case .menu(let title, let items, let choose):
            guard let window else { return }
            let menu = MenuView(title: title, items: items, anchor: button.frameInWindow)
            menu.onSelect = choose
            menu.present(in: window)
        }
    }

    private func flow(width: Float) -> FlowLayout {
        let metrics = Theme.current.metrics
        return FlowLayout(leading: pageSideMargin, width: width - pageSideMargin * 2, spacing: metrics.tv(28), lineSpacing: metrics.tv(24))
    }

    private var padding: Float { Theme.current.metrics.tv(48) }

    private var buttonsInOrder: [ButtonView] { actions.compactMap { buttons[$0.id] } }

    /// Each button's size, which is its own: a button is as wide as its title.
    private func buttonSizes() -> [Size] {
        let limit = Size(width: 1200, height: Theme.current.metrics.primaryControlHeight)
        return buttonsInOrder.map { $0.sizeThatFits(limit) }
    }

    override func sizeThatFits(_ size: Size) -> Size {
        if foldsToOneLine {
            let height = (buttonSizes() + [moreSize]).map(\.height).max() ?? 0
            return Size(width: size.width, height: height + padding)
        }
        let placed = flow(width: size.width).place(buttonSizes())
        return Size(width: size.width, height: placed.height + padding)
    }

    private var moreSize: Size {
        more.sizeThatFits(Size(width: 1200, height: Theme.current.metrics.primaryControlHeight))
    }

    /// How many buttons, from the first, stand on one line `width` wide; More takes room at the end when some do not.
    private func shownCount(sizes: [Size], width: Float) -> Int {
        let spacing = Theme.current.metrics.tv(28)
        let available = width - pageSideMargin * 2
        let total = sizes.map(\.width).reduce(0, +) + spacing * Float(max(sizes.count - 1, 0))
        guard total > available else { return sizes.count }
        var used = moreSize.width
        var count = 0
        for size in sizes {
            used += size.width + spacing
            guard used <= available else { break }
            count += 1
        }
        return max(count, 1)
    }

    override func layoutSubviews() {
        let sizes = buttonSizes()
        guard foldsToOneLine else {
            more.isHidden = true
            folded = []
            let placed = flow(width: frame.width).place(sizes)
            for (index, button) in buttonsInOrder.enumerated() {
                button.isHidden = false
                button.frame = Rect(x: placed.origins[index].x, y: padding / 2 + placed.origins[index].y, width: sizes[index].width, height: sizes[index].height)
            }
            return
        }
        layoutOneLine(sizes: sizes)
    }

    /// The buttons that fit on one line, then More holding the rest; the focus on a button that folded moves to More.
    private func layoutOneLine(sizes: [Size]) {
        let spacing = Theme.current.metrics.tv(28)
        let count = shownCount(sizes: sizes, width: frame.width)
        let ordered = buttonsInOrder
        folded = Array(actions.filter { buttons[$0.id] != nil }.dropFirst(count))
        var x = pageSideMargin
        var lostFocus = false
        for (index, button) in ordered.enumerated() {
            let shown = index < count
            if !shown, button.isFocused { lostFocus = true }
            button.isHidden = !shown
            guard shown else { continue }
            button.frame = Rect(x: x, y: padding / 2, width: sizes[index].width, height: sizes[index].height)
            x += sizes[index].width + spacing
        }
        more.isHidden = folded.isEmpty
        if !folded.isEmpty {
            let size = moreSize
            more.frame = Rect(x: x, y: padding / 2, width: size.width, height: size.height)
        }
        if lostFocus, !more.isHidden { window?.focus.focus(more, animated: false) }
    }
}
