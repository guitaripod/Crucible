import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// Change Artwork: a title's posters and backgrounds in a grid over the dimmed screen, the one in use first. A click or
/// Return opens one large (`ArtworkViewer`), where it can be made the title's, saved or copied; a card's menu does the same
/// from the grid, and Select, a Ctrl-click or Ctrl+A picks several to save at once. Escape or a click outside leaves
/// everything as it was.
@MainActor
final class ArtworkPanel: View, SideMarginProviding {
    static let menuItem = MenuView.Item(id: "artwork", title: ArtworkCopy.menuTitle, symbol: Symbol(ArtworkCopy.symbol))

    private let chooser: ArtworkChooser
    private let heading: String
    private let files: ArtworkFiles
    private let onApplied: () -> Void
    private let chips = ChipRowView()
    private let select = ButtonView(style: .glass, title: SelectionCopy.select)
    private let close = ButtonView(style: .glass, title: nil, symbol: "xmark")
    private let page = PageView()
    private let grid = CardGridView()
    private let bar = SelectionBarView()
    private let state = StateView()
    private var viewer: ArtworkViewer?
    private var appear = Animated(0)
    private var tone = GlassTone()
    private weak var returnFocus: View?
    private var shownPlace: ArtworkPlace?
    private var isApplying = false
    /// Whether the focus has gone to the grid, as it does when the first pictures come and after a step to another place.
    private var hasLanded = false
    /// The pictures picked to be saved together; nil while none are being picked.
    private var picked: Set<String>?
    private var anchor: String?
    private var progress: String?

    static func offers(_ item: PlexMetadata) -> Bool { !ArtworkPlace.places(of: item).isEmpty }

    static func present(for item: PlexMetadata, asPoster: Bool = false, api: APIClient, in window: Window, onChange: @escaping () -> Void) {
        guard let chooser = ArtworkChooser(item: item, asPoster: asPoster, api: api) else { return }
        ArtworkPanel(chooser: chooser, heading: item.visibleTitle, onApplied: onChange).present(in: window)
    }

    private init(chooser: ArtworkChooser, heading: String, onApplied: @escaping () -> Void) {
        self.chooser = chooser
        self.heading = heading
        self.onApplied = onApplied
        files = ArtworkFiles(chooser: chooser, heading: heading)
        super.init()
        page.setSections([grid])
        grid.titleLines = 1
        close.spokenTitle = ArtworkCopy.close
        bar.isHidden = true
        [chips, select, close, page, state, bar].forEach(addSubview)
        chips.onSelect = { [weak self] chip in
            guard let self, let place = self.chooser.places.first(where: { $0.id == chip.id }) else { return }
            self.show(place)
        }
        select.onPress = { [weak self] in self?.beginPicking() }
        close.onPress = { [weak self] in self?.dismiss() }
        grid.onFocus = { [weak self] card in self?.chooser.look(at: card.id) }
        grid.onHover = { [weak self] card in self?.chooser.look(at: card.id) }
        grid.onActivate = { [weak self] card in self?.activate(card.id) }
        grid.onContextMenu = { [weak self] card, point in self?.presentMenu(for: card.id, at: point) }
        bar.onDone = { [weak self] in self?.endPicking() }
        bar.onSelectAll = { [weak self] in self?.pickAll() }
        bar.onAction = { [weak self] _, _ in self?.savePicked() }
        chooser.onChange = { [weak self] in self?.refresh() }
    }

    private func present(in window: Window) {
        returnFocus = window.focusedView
        window.contentView.addSubview(self)
        frame = window.contentView.bounds
        appear.set(1, animation: .spring(response: 0.3, dampingFraction: 0.9))
        startAnimating()
        chooser.load()
        refresh()
        if let target = preferredFocusView { window.focus.focus(target, animated: false) }
    }

    private func dismiss() {
        guard superview != nil else { return }
        chooser.stop()
        if let focus = returnFocus, focus.window != nil { window?.focus.focus(focus, animated: false) }
        removeFromSuperview()
    }

    // MARK: The grid

    private func show(_ place: ArtworkPlace) {
        guard place != chooser.place, !files.isBusy else { return }
        endPicking()
        chooser.show(place)
    }

    /// Goes to the place beside the one shown (a gamepad's shoulders, Ctrl with Page Up and Page Down), and to its pictures.
    private func stepPlace(_ distance: Int) {
        guard let index = chooser.places.firstIndex(of: chooser.place), chooser.places.indices.contains(index + distance) else { return }
        hasLanded = false
        show(chooser.places[index + distance])
    }

    private func refresh() {
        let place = chooser.place
        chips.setChips(chooser.places.map { ChipRowView.Chip(id: $0.id, title: $0.title, isSelected: $0 == place) })
        let isReady = !chooser.choices.isEmpty
        switch chooser.phase {
        case .loading:
            state.show(.loading(title: nil))
        case .failed(let message):
            state.show(.error(title: ManageCopy.failed, message: message, retryTitle: String(localized: "Try Again"), retry: { [weak self] in
                self?.chooser.load()
                self?.refresh()
            }))
        case .ready where !isReady:
            state.show(.empty(title: ArtworkCopy.empty, message: nil, symbol: "photo", action: nil))
        case .ready:
            if shownPlace != place { fill(place) }
        }
        if !isReady { shownPlace = nil }
        state.isHidden = isReady
        page.isHidden = !isReady
        select.isHidden = !isReady || picked != nil
        setNeedsLayout()
        setNeedsDisplay()
    }

    private func fill(_ place: ArtworkPlace) {
        let takesFocus = !hasLanded || !chips.containsFocus && !select.isFocused && !close.isFocused
        hasLanded = true
        shownPlace = place
        grid.aspect = place.isWide ? 9 / 16 : 1.5
        page.isHidden = false
        page.setOffset(0, animated: false)
        drawCards()
        guard takesFocus, viewer == nil, let first = grid.preferredFocusView else { return }
        layoutIfNeeded()
        window?.focus.focus(first, animated: false)
    }

    private func drawCards() {
        let isWide = chooser.place.isWide
        grid.setItems(chooser.choices.map { choice in
            var card = CardItem(id: choice.id, artwork: choice.imagePath.map { .path($0, isWide ? .backdrop : .poster) },
                                title: choice.selected == true ? ArtworkCopy.inUse : choice.source ?? "", placeholderSymbol: "photo")
            card.selection = picked.map { $0.contains(choice.id) }
            return card
        })
    }

    private func activate(_ id: String) {
        let modifiers = window?.modifiers ?? []
        guard picked != nil || !modifiers.isDisjoint(with: [.control, .shift]) else { return open(id) }
        pick(id, through: modifiers.contains(.shift))
    }

    private func presentMenu(for id: String, at point: Point?) {
        guard let window, let pick = pick(of: id) else { return }
        chooser.look(at: id)
        var items: [MenuView.Item] = []
        if pick.choice.selected != true { items.append(MenuView.Item(id: "use", title: ArtworkCopy.use, symbol: "checkmark")) }
        items.append(MenuView.Item(id: "save", title: String(localized: "Save to Pictures"), symbol: "square.and.arrow.down", shortcut: KeyName.chord(KeyName.ctrl, "S")))
        items.append(MenuView.Item(id: "copy", title: String(localized: "Copy Picture", comment: "Player menu: screenshot to the clipboard"),
                                   symbol: "doc.on.doc", shortcut: KeyName.chord(KeyName.ctrl, "C")))
        if picked == nil { items.append(MenuView.Item(id: "select", title: SelectionCopy.select, symbol: Symbol(SelectionCopy.symbol))) }
        let menu = MenuView(items: items, anchor: Rect(x: point?.x ?? frame.midX, y: point?.y ?? frame.midY, width: 1, height: 1))
        menu.onSelect = { [weak self] item in
            switch item.id {
            case "use": self?.act(.use, on: id)
            case "save": self?.act(.save, on: id)
            case "copy": self?.act(.copy, on: id)
            default: self?.beginPicking(with: id)
            }
        }
        menu.present(in: window)
    }

    // MARK: One picture

    private func open(_ id: String) {
        guard viewer == nil, !isApplying else { return }
        chooser.look(at: id)
        let viewer = ArtworkViewer(chooser: chooser)
        viewer.onAction = { [weak self] action in
            guard let self, let id = self.chooser.looked?.id else { return }
            self.act(action, on: id)
        }
        viewer.onClose = { [weak self] in self?.closeViewer() }
        self.viewer = viewer
        addSubview(viewer)
        viewer.frame = bounds
        layoutIfNeeded()
        if let target = viewer.preferredFocusView { window?.focus.focus(target, animated: false) }
    }

    /// Back to the grid, with the focus on the picture last seen.
    private func closeViewer() {
        guard let viewer else { return }
        self.viewer = nil
        if let index = chooser.looked.flatMap({ grid.index(of: $0.id) }), let card = grid.card(at: index) { window?.focus.focus(card, animated: false) }
        viewer.removeFromSuperview()
    }

    private func pick(of id: String) -> ArtworkFiles.Pick? {
        chooser.choices.firstIndex { $0.id == id }.map { ArtworkFiles.Pick(choice: chooser.choices[$0], number: $0 + 1) }
    }

    private func act(_ action: ArtworkViewer.Action, on id: String) {
        guard let window, let pick = pick(of: id) else { return }
        switch action {
        case .use: use(id)
        case .save: Task { [files] in await files.save([pick], in: window) }
        case .copy: Task { [files] in await files.copy(pick, in: window) }
        }
    }

    /// Makes the picture the title's and closes everything over the title; one already in use only closes the viewer.
    private func use(_ id: String) {
        chooser.look(at: id)
        guard !isApplying else { return }
        guard chooser.canUse else { return closeViewer() }
        isApplying = true
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.chooser.use()
                self.dismiss()
                self.onApplied()
            } catch {
                self.isApplying = false
                if let window = self.window { AlertView.notice(title: ManageCopy.failed, message: ConnectionError.message(for: error), in: window) }
            }
        }
    }

    // MARK: Several at once

    private func beginPicking(with id: String? = nil) {
        guard !chooser.choices.isEmpty else { return }
        picked = id.map { [$0] } ?? []
        anchor = id
        picksChanged()
        let card = (id ?? chooser.looked?.id).flatMap { grid.index(of: $0) }.flatMap { grid.card(at: $0) }
        if let card { window?.focus.focus(card, animated: false) }
    }

    private func endPicking() {
        guard picked != nil else { return }
        let hadFocus = bar.containsFocus
        picked = nil
        anchor = nil
        picksChanged()
        if hadFocus, let target = preferredFocusView { window?.focus.focus(target, animated: false) }
    }

    /// Picks or drops the picture, or with Shift takes everything from the last one clicked to it.
    private func pick(_ id: String, through: Bool) {
        guard !files.isBusy else { return }
        var current = picked ?? []
        let ids = chooser.choices.map(\.id)
        if through, let start = anchor.flatMap(ids.firstIndex(of:)), let end = ids.firstIndex(of: id) {
            current.formUnion(ids[min(start, end)...max(start, end)])
        } else if current.remove(id) == nil {
            current.insert(id)
        }
        picked = current
        anchor = id
        picksChanged()
    }

    private var hasPickedAll: Bool { picked?.count == chooser.choices.count }

    private func pickAll() {
        guard !files.isBusy, !chooser.choices.isEmpty else { return }
        picked = hasPickedAll ? [] : Set(chooser.choices.map(\.id))
        picksChanged()
    }

    private func picksChanged() {
        drawCards()
        select.isHidden = picked != nil || chooser.choices.isEmpty
        updateBar()
        setNeedsLayout()
    }

    private func updateBar() {
        bar.isHidden = picked == nil
        let count = picked?.count ?? 0
        let save = SelectionBarView.Action(id: "save", title: String(localized: "Save to Pictures"), symbol: "square.and.arrow.down")
        bar.update(count: progress ?? SelectionCopy.count(count), selectAllTitle: hasPickedAll ? SelectionCopy.selectNone : SelectionCopy.selectAll,
                   doneTitle: SelectionCopy.done, actions: count > 0 && progress == nil ? [save] : [])
        setNeedsLayout()
    }

    /// Saves the pictures picked in the grid's order, counting on the bar, and ends the picking.
    private func savePicked() {
        guard let window, let picked, !files.isBusy else { return }
        let picks = chooser.choices.map(\.id).filter(picked.contains).compactMap(pick(of:))
        guard !picks.isEmpty else { return }
        progress = SelectionCopy.working(0, of: picks.count)
        updateBar()
        Task { [weak self, files] in
            await files.save(picks, in: window) { done in
                self?.progress = SelectionCopy.working(done, of: picks.count)
                self?.updateBar()
            }
            self?.progress = nil
            self?.endPicking()
        }
    }

    // MARK: Input

    override var preferredFocusView: View? { page.isHidden ? chips : grid.preferredFocusView }
    override var isFocusScope: Bool { true }
    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .default }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        switch event.key {
        case .escape, .back:
            if picked != nil { endPicking() } else { dismiss() }
        case .down where picked != nil && isOnLastRow: window?.focus.focus(bar, animated: true)
        case .tabPrevious: stepPlace(-1)
        case .tabNext: stepPlace(1)
        case .pageUp where event.modifiers == .control: stepPlace(-1)
        case .pageDown where event.modifiers == .control: stepPlace(1)
        case .character("a") where event.modifiers == .control:
            if picked == nil { picked = [] }
            pickAll()
        default:
            guard let action = ArtworkViewer.shortcut(event), let id = chooser.looked?.id else { return false }
            if action == .save, picked?.isEmpty == false { savePicked() } else { act(action, on: id) }
        }
        return true
    }

    /// Whether the focus is on the last row of the grid, from where Down reaches the bar wherever it stands.
    private var isOnLastRow: Bool {
        guard let card = window?.focusedView as? CardView, let last = grid.card(at: grid.items.count - 1) else { return false }
        return card.isDescendant(of: grid) && card.frame.y == last.frame.y
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        if !panel.contains(point) { dismiss() }
        return true
    }

    override func scrolled(_ event: ScrollEvent) -> Bool { true }

    // MARK: Layout

    var contentSideMargin: Float? { inset }

    private var inset: Float { Theme.current.metrics.tv(64) }
    private var gap: Float { Theme.current.metrics.tv(20) }

    private var panel: Rect {
        let margin = Theme.current.metrics.tv(48)
        let width = min(Theme.current.metrics.tv(3400), frame.width - margin * 2)
        let height = min(Theme.current.metrics.tv(2300), frame.height - margin * 2)
        return Rect(x: ((frame.width - width) / 2).rounded(), y: ((frame.height - height) / 2).rounded(), width: width, height: height)
    }

    private var headingTop: Float { panel.y + Theme.current.metrics.tv(36) }

    private func headingLayout(scale: Float) -> TextLayout {
        let end = select.isHidden ? close.frame.minX : select.frame.minX
        return TextLayout(heading, font: Theme.current.type.headline, maxWidth: max(1, end - gap - panel.x - inset), maxLines: 1, scale: scale)
    }

    override func layoutSubviews() {
        let area = panel
        let side = Theme.current.metrics.primaryControlHeight
        close.frame = Rect(x: area.maxX - inset - side, y: headingTop, width: side, height: side)
        let selectWidth = select.sizeThatFits(area.size).width
        select.frame = Rect(x: close.frame.minX - gap - selectWidth, y: headingTop, width: selectWidth, height: side)
        var y = headingTop + side + gap
        let chipHeight = chips.sizeThatFits(area.size).height
        chips.frame = Rect(x: area.x, y: y, width: area.width, height: chipHeight)
        y += chipHeight
        let rest = Rect(x: area.x, y: y, width: area.width, height: area.maxY - y)
        state.frame = rest
        page.frame = rest
        let barSize = bar.sizeThatFits(Size(width: area.width - inset * 2, height: rest.height))
        bar.frame = Rect(x: (area.midX - barSize.width / 2).rounded(), y: area.maxY - barSize.height - gap * 2, width: barSize.width, height: barSize.height)
        page.bottomInset = picked == nil ? 0 : barSize.height + gap
        viewer?.frame = bounds
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [appear.advance(dt), tone.advance(dt)].contains(true)
        subviews.filter { $0 !== viewer }.forEach { $0.alpha = appear.value }
        setNeedsDisplay()
        return moving
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let area = panel
        context.fill(bounds, color: Color.black.withSRGBAlpha(0.6 * appear.value))
        if tone.update(context, rect: area) { startAnimating() }
        context.faded(appear.value) { faded in
            GlassStyle.capsule(in: area, radius: Theme.current.metrics.radiusL, light: Point(x: area.midX, y: area.minY - area.height), floating: true,
                               tone: tone.value, context: &faded)
            let layout = headingLayout(scale: scale)
            let y = headingTop + ((Theme.current.metrics.primaryControlHeight - layout.size.height) / 2).rounded()
            faded.text(layout, at: Point(x: area.x + inset, y: y), color: GlassStyle.label(tone: tone.value))
        }
    }
}
