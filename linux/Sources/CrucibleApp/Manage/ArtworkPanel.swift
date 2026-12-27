import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// Change Artwork: a title's posters and backgrounds over the dimmed screen. The one under the pointer or the focus shows
/// large, a click or Return makes it the title's, and Escape or a click outside leaves everything as it was.
@MainActor
final class ArtworkPanel: View {
    static let menuItem = MenuView.Item(id: "artwork", title: ArtworkCopy.menuTitle, symbol: Symbol(ArtworkCopy.symbol))

    private let chooser: ArtworkChooser
    private let heading: String
    private let onApplied: () -> Void
    private let chips = ChipRowView()
    private let thumbnail = ArtworkView()
    private let preview = ArtworkView()
    private let shelf = ShelfView(header: nil, style: .landscape)
    private let state = StateView()
    private var appear = Animated(0)
    private var tone = GlassTone()
    private weak var returnFocus: View?
    private var shownPlace: ArtworkPlace?
    private var isApplying = false

    static func offers(_ item: PlexMetadata) -> Bool { !ArtworkPlace.places(of: item).isEmpty }

    static func present(for item: PlexMetadata, asPoster: Bool = false, api: APIClient, in window: Window, onChange: @escaping () -> Void) {
        guard let chooser = ArtworkChooser(item: item, asPoster: asPoster, api: api) else { return }
        ArtworkPanel(chooser: chooser, heading: item.visibleTitle, onApplied: onChange).present(in: window)
    }

    private init(chooser: ArtworkChooser, heading: String, onApplied: @escaping () -> Void) {
        self.chooser = chooser
        self.heading = heading
        self.onApplied = onApplied
        super.init()
        preview.fillsUntilLoaded = false
        [chips, thumbnail, preview, shelf, state].forEach(addSubview)
        chips.onSelect = { [weak self] chip in
            guard let self, let place = self.chooser.places.first(where: { $0.id == chip.id }) else { return }
            self.chooser.show(place)
        }
        shelf.onFocus = { [weak self] card in self?.chooser.look(at: card.id) }
        shelf.onHover = { [weak self] card in self?.chooser.look(at: card.id) }
        shelf.onActivate = { [weak self] card in self?.use(card.id) }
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

    private func refresh() {
        let place = chooser.place
        chips.setChips(chooser.places.map { ChipRowView.Chip(id: $0.id, title: $0.title, isSelected: $0 == place) })
        switch chooser.phase {
        case .loading:
            state.show(.loading(title: nil))
        case .failed(let message):
            state.show(.error(title: ManageCopy.failed, message: message, retryTitle: String(localized: "Try Again"), retry: { [weak self] in
                self?.chooser.load()
                self?.refresh()
            }))
        case .ready(let choices) where choices.isEmpty:
            state.show(.empty(title: ArtworkCopy.empty, message: nil, symbol: "photo", action: nil))
        case .ready(let choices):
            state.isHidden = true
            if shownPlace != place { fill(choices, of: place) }
        }
        let isReady = !chooser.choices.isEmpty
        if !isReady {
            state.isHidden = false
            shownPlace = nil
        }
        [thumbnail, preview, shelf].forEach { $0.isHidden = !isReady }
        let kind: CrucibleUI.ArtworkKind = place.isWide ? .backdrop : .poster
        thumbnail.source = chooser.looked?.imagePath.map { .path($0, kind) }
        preview.source = chooser.looked?.fullPath.map { .path($0, kind) }
        setNeedsLayout()
        setNeedsDisplay()
    }

    private func fill(_ choices: [PlexArtworkChoice], of place: ArtworkPlace) {
        let hadFocus = shownPlace == nil && !chips.containsFocus || shelf.containsFocus
        shownPlace = place
        shelf.style = CardStyle.grid(aspect: place.isWide ? 9 / 16 : 1.5, width: choiceWidth(isWide: place.isWide))
        shelf.setItems(choices.map { choice in
            CardItem(id: choice.id, artwork: choice.imagePath.map { .path($0, place.isWide ? .backdrop : .poster) },
                     title: choice.selected == true ? ArtworkCopy.inUse : choice.source ?? "", placeholderSymbol: "photo")
        })
        if hadFocus, let first = shelf.preferredFocusView {
            layoutIfNeeded()
            window?.focus.focus(first, animated: false)
        }
    }

    /// Smaller on a short window, such as Steam Deck's, so most of its height is the preview's.
    private func choiceWidth(isWide: Bool) -> Float {
        min(Theme.current.metrics.tv(isWide ? 300 : 170), (panel.height * (isWide ? 0.24 : 0.11)).rounded())
    }

    private func use(_ id: String) {
        chooser.look(at: id)
        guard !isApplying else { return }
        guard chooser.canUse else { return dismiss() }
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

    override var preferredFocusView: View? { shelf.isHidden ? chips : shelf.preferredFocusView }
    override var isFocusScope: Bool { true }
    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .default }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.key == .escape || event.key == .back else { return false }
        dismiss()
        return true
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        if !panel.contains(point) { dismiss() }
        return true
    }

    override func scrolled(_ event: ScrollEvent) -> Bool { true }

    private var inset: Float { Theme.current.metrics.tv(40) }
    private var gap: Float { Theme.current.metrics.tv(20) }

    private var panel: Rect {
        let margin = Theme.current.metrics.tv(48)
        let width = min(Theme.current.metrics.tv(2400), frame.width - margin * 2)
        let height = min(Theme.current.metrics.tv(1640), frame.height - margin * 2)
        return Rect(x: ((frame.width - width) / 2).rounded(), y: ((frame.height - height) / 2).rounded(), width: width, height: height)
    }

    private func headingLayout(scale: Float) -> TextLayout {
        TextLayout(heading, font: Theme.current.type.headline, maxWidth: panel.width - inset * 2, maxLines: 1, alignment: .center, scale: scale)
    }

    override func layoutSubviews() {
        let area = panel
        var y = area.y + inset + headingLayout(scale: window?.scale ?? 1).size.height + gap
        let chipHeight = chips.sizeThatFits(Size(width: area.width, height: area.height)).height
        chips.frame = Rect(x: area.x, y: y, width: area.width, height: chipHeight)
        y += chipHeight + gap
        state.frame = Rect(x: area.x, y: y, width: area.width, height: area.maxY - inset - y)
        let shelfHeight = shelf.height(for: area.width)
        shelf.frame = Rect(x: area.x, y: area.maxY - shelfHeight, width: area.width, height: shelfHeight)
        let room = Size(width: area.width - inset * 2, height: max(0, shelf.frame.minY - gap - y))
        let aspect: Float = chooser.place.isWide ? 16 / 9 : 2 / 3
        let width = min(room.width, room.height * aspect).rounded()
        let height = (width / aspect).rounded()
        let shown = Rect(x: (area.midX - width / 2).rounded(), y: (y + (room.height - height) / 2).rounded(), width: width, height: height)
        thumbnail.frame = shown
        preview.frame = shown
        [thumbnail, preview].forEach { $0.cornerRadius = Theme.current.metrics.radiusM }
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [appear.advance(dt), tone.advance(dt)].contains(true)
        subviews.forEach { $0.alpha = appear.value }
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
            faded.text(headingLayout(scale: scale), at: Point(x: area.x + inset, y: area.y + inset), color: GlassStyle.label(tone: tone.value))
        }
    }
}
