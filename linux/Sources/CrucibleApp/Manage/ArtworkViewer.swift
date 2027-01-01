import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// One picture of Change Artwork over the whole window, with what can be done to it beside it. Left and right (the arrows at
/// its sides, the wheel, a gamepad's shoulders) go through the rest while up and down move between the buttons; Escape, Back
/// or a click beside the picture goes back to the grid.
@MainActor
final class ArtworkViewer: View {
    enum Action {
        case use, save, copy
    }

    private let chooser: ArtworkChooser
    private let choices: [PlexArtworkChoice]
    private let isWide: Bool
    private let stage = ArtworkStage()
    private let previous = ButtonView(style: .glass, title: nil, symbol: "chevron.left")
    private let next = ButtonView(style: .glass, title: nil, symbol: "chevron.right")
    private let close = ButtonView(style: .glass, title: nil, symbol: "xmark")
    private let use = ButtonView(style: .primary, title: ArtworkCopy.use)
    private let save = ButtonView(style: .glass, title: String(localized: "Save to Pictures"), symbol: "square.and.arrow.down")
    private let copy = ButtonView(style: .glass, title: String(localized: "Copy Picture", comment: "Player menu: screenshot to the clipboard"), symbol: "doc.on.doc")
    private var appear = Animated(0)
    private var wheel: Float = 0
    private(set) var index: Int

    /// Asked to act on the picture shown.
    var onAction: (Action) -> Void = { _ in }
    var onClose: () -> Void = {}

    init(chooser: ArtworkChooser) {
        self.chooser = chooser
        choices = chooser.choices
        isWide = chooser.place.isWide
        index = choices.firstIndex { $0.id == chooser.looked?.id } ?? 0
        super.init()
        previous.spokenTitle = String(localized: "Previous")
        next.spokenTitle = String(localized: "Next")
        close.spokenTitle = ArtworkCopy.close
        [stage, previous, next, use, save, copy, close].forEach(addSubview)
        previous.onPress = { [weak self] in self?.step(-1) }
        next.onPress = { [weak self] in self?.step(1) }
        close.onPress = { [weak self] in self?.onClose() }
        use.onPress = { [weak self] in self?.onAction(.use) }
        save.onPress = { [weak self] in self?.onAction(.save) }
        copy.onPress = { [weak self] in self?.onAction(.copy) }
        appear.set(1, animation: .fade)
        stage.show(choices[index], isWide: isWide, from: nil)
        update()
    }

    override func didMoveToWindow() {
        alpha = appear.value
        startAnimating()
    }

    private var choice: PlexArtworkChoice { choices[index] }

    /// Goes `distance` pictures on, and brings the next one that way here ahead of time.
    private func step(_ distance: Int) {
        guard distance != 0, choices.indices.contains(index + distance) else { return }
        index += distance
        chooser.look(at: choice.id)
        stage.show(choice, isWide: isWide, from: distance)
        if choices.indices.contains(index + distance) { stage.prepare(choices[index + distance], isWide: isWide) }
        update()
    }

    private func update() {
        let isInUse = choice.selected == true
        use.title = isInUse ? ArtworkCopy.inUse : ArtworkCopy.use
        use.symbol = isInUse ? "checkmark" : nil
        use.style = isInUse ? .glass : .primary
        previous.isEnabled = index > 0
        next.isEnabled = index < choices.count - 1
        previous.isHidden = !previous.isEnabled
        next.isHidden = !next.isEnabled
        setNeedsLayout()
        setNeedsDisplay()
    }

    override var preferredFocusView: View? { use }
    override var isFocusScope: Bool { true }
    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .default }
    override var accessibilityLabel: String? { [chooser.place.title, position, choice.source].compactMap { $0 }.joined(separator: ", ") }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        switch event.key {
        case .escape, .back: onClose()
        case .left, .pageUp, .tabPrevious: step(-1)
        case .right, .pageDown, .tabNext: step(1)
        case .home: step(-index)
        case .end: step(choices.count - 1 - index)
        default:
            guard let action = Self.shortcut(event) else { return false }
            onAction(action)
        }
        return true
    }

    /// Ctrl+S saves and Ctrl+C copies, here and in the grid.
    static func shortcut(_ event: KeyEvent) -> Action? {
        if event.clipboardCommand == .copy { return .copy }
        guard event.modifiers == .control, Unicode.Scalar(event.key.rawValue).map({ Character($0).lowercased() }) == "s" else { return nil }
        return .save
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        if button == .primary, !stage.picture.contains(point) { onClose() }
        return true
    }

    override func scrolled(_ event: ScrollEvent) -> Bool {
        wheel += event.dy
        guard abs(wheel) >= Self.wheelStep else { return true }
        step(wheel > 0 ? 1 : -1)
        wheel = 0
        return true
    }

    /// One notch of a mouse wheel.
    private static let wheelStep: Float = 15

    // MARK: Layout

    private var margin: Float { Theme.current.metrics.tv(64) }
    private var gap: Float { Theme.current.metrics.tv(20) }

    private var column: Rect {
        let asked = [use, save, copy].map { $0.sizeThatFits(Size(width: 10_000, height: 10_000)).width }.max() ?? 0
        let width = min(max(asked, Theme.current.metrics.tv(440)), frame.width * 0.32).rounded()
        return Rect(x: frame.width - margin - width, y: margin, width: width, height: frame.height - margin * 2)
    }

    private var position: String { "\(index + 1) / \(choices.count)" }

    private func words(scale: Float) -> [(layout: TextLayout, opacity: Float)] {
        let type = Theme.current.type
        let width = column.width
        return [(TextLayout(chooser.place.title, font: type.headline, maxWidth: width, maxLines: 1, scale: scale), 1),
                (TextLayout([position, choice.source].compactMap { $0 }.joined(separator: " · "), font: type.control, maxWidth: width, maxLines: 1, scale: scale), 0.7)]
    }

    private var buttonsTop: Float {
        let height = Theme.current.metrics.primaryControlHeight
        return column.maxY - height * 3 - gap * 2
    }

    override func layoutSubviews() {
        let side = Theme.current.metrics.primaryControlHeight
        let column = column
        close.frame = Rect(x: column.maxX - side, y: column.y, width: side, height: side)
        for (row, button) in [use, save, copy].enumerated() {
            button.frame = Rect(x: column.x, y: buttonsTop + Float(row) * (side + gap), width: column.width, height: side)
        }
        stage.frame = Rect(x: 0, y: 0, width: column.x - gap, height: frame.height)
        stage.room = Rect(x: margin, y: margin, width: column.x - margin * 2, height: frame.height - margin * 2)
        let middle = (stage.room.midY - side / 2).rounded()
        previous.frame = Rect(x: stage.room.x + gap, y: middle, width: side, height: side)
        next.frame = Rect(x: stage.room.maxX - gap - side, y: middle, width: side, height: side)
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = appear.advance(dt)
        alpha = appear.value
        return moving
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        context.fill(bounds, color: Color.black.withSRGBAlpha(0.95))
        let words = words(scale: scale)
        var y = buttonsTop - gap * 2 - words.reduce(0) { $0 + $1.layout.size.height } - gap / 2
        for (layout, opacity) in words {
            context.text(layout, at: Point(x: column.x, y: y), color: Color.white.withSRGBAlpha(opacity))
            y += layout.size.height + gap / 2
        }
    }
}

/// Where the viewer's picture stands, fitted into `room`: the next one slides in from the side it was asked for from while
/// the last slides out by the other.
@MainActor
private final class ArtworkStage: View {
    var room = Rect.zero { didSet { if room != oldValue { setNeedsLayout() } } }
    private var shown: Layers?
    private var leaving: Layers?
    private var turn = Animated(1)
    private var direction: Float = 0

    init() {
        super.init()
        clipsToBounds = true
    }

    /// A picture's small copy, at hand from the grid, and the large one that covers it when it arrives.
    private struct Layers {
        let small: ArtworkView
        let large: ArtworkView
        let isWide: Bool
        var views: [ArtworkView] { [small, large] }
    }

    override var isPointerInteractive: Bool { false }
    override func hitTest(_ point: Point) -> View? { nil }

    /// Where the picture shown stands.
    var picture: Rect { shown.map { fitted(isWide: $0.isWide) } ?? .zero }

    func show(_ choice: PlexArtworkChoice, isWide: Bool, from distance: Int?) {
        leaving?.views.forEach { $0.removeFromSuperview() }
        leaving = shown
        let layers = Layers(small: ArtworkView(source: Self.source(choice.imagePath, isWide: isWide)),
                            large: ArtworkView(source: Self.source(choice.fullPath, isWide: isWide)), isWide: isWide)
        layers.large.fillsUntilLoaded = false
        layers.views.forEach {
            $0.cornerRadius = Theme.current.metrics.radiusM
            addSubview($0)
        }
        shown = layers
        direction = distance.map { $0 > 0 ? 1 : -1 } ?? 0
        turn.reset(distance == nil ? 1 : 0)
        turn.set(1, animation: .spring(response: 0.34, dampingFraction: 1))
        settle()
        setNeedsLayout()
        startAnimating()
    }

    /// Brings `choice` into the image store at the size it will be shown.
    func prepare(_ choice: PlexArtworkChoice, isWide: Bool) {
        guard let window, let store = window.images, let source = Self.source(choice.fullPath, isWide: isWide) else { return }
        let size = fitted(isWide: isWide)
        guard size.width > 0, let request = source.request(pixelWidth: Int((size.width * window.scale).rounded(.up)),
                                                           pixelHeight: Int((size.height * window.scale).rounded(.up))) else { return }
        Task { _ = await store.load(request) }
    }

    private static func source(_ path: String?, isWide: Bool) -> ArtworkSource? {
        path.map { .path($0, isWide ? .backdrop : .poster) }
    }

    private func fitted(isWide: Bool) -> Rect {
        let aspect: Float = isWide ? 16 / 9 : 2 / 3
        let width = min(room.width, room.height * aspect).rounded()
        let height = (width / aspect).rounded()
        return Rect(x: (room.midX - width / 2).rounded(), y: (room.midY - height / 2).rounded(), width: width, height: height)
    }

    override func layoutSubviews() {
        for layers in [shown, leaving].compactMap({ $0 }) { layers.views.forEach { $0.frame = fitted(isWide: layers.isWide) } }
    }

    /// Places both pictures where the turn has got to, and lets the last one go when it is over.
    private func settle() {
        let travel = room.width * 0.35
        let value = turn.value
        shown?.views.forEach {
            $0.translation = Point(x: direction * travel * (1 - value), y: 0)
            $0.alpha = value
        }
        leaving?.views.forEach {
            $0.translation = Point(x: -direction * travel * value, y: 0)
            $0.alpha = max(0, 1 - value * 2)
        }
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = turn.advance(dt)
        settle()
        if !moving {
            leaving?.views.forEach { $0.removeFromSuperview() }
            leaving = nil
        }
        return moving
    }
}
