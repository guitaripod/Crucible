import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// The rating and the comments beside the picture (`AfterwordViewController` on iPhone and iPad): a column with the title's name,
/// a button to write and one with the choices that are kept, the comments with their threads and the composer in a stack of
/// their own, and the next episode along the bottom once the credits offer it. The keyboard stays in here while it is here;
/// Escape goes back a screen, then gives the picture its room back.
@MainActor
final class AfterwordDock: View {
    var onClose: (() -> Void)?
    var onPlayNext: (() -> Void)?
    var onTogglePause: (() -> Void)?
    /// The viewer did something here, so the episodes that follow are not a run nobody watches.
    var onViewerActed: (() -> Void)?
    /// The server refused a rating.
    var onRatingRefused: (() -> Void)?

    private let afterword: Afterword
    private let screen: AfterwordScreen
    private let navigation: NavigationView
    private let bar = AfterwordBar()
    private let next = AfterwordNextRow()
    private lazy var nextPanel = StatsPanelView(content: next, flush: true)

    init(afterword: Afterword) {
        self.afterword = afterword
        screen = AfterwordScreen(afterword: afterword)
        navigation = NavigationView(root: screen)
        super.init()
        clipsToBounds = true
        nextPanel.isHidden = true
        nextPanel.onSelect = { [weak self] in self?.onPlayNext?() }
        [navigation, nextPanel, bar].forEach(addSubview)
        bar.show(heading: afterword.heading, subheading: afterword.subheading)
        bar.onLeading = { [weak self] in self?.goBack() }
        bar.onWrite = { [weak self] in self?.screen.write() }
        bar.onOptions = { [weak self] anchor in self?.presentOptions(from: anchor) }
        navigation.onChange = { [weak self] in self?.showBar() }
        afterword.onChange = { [weak self] change in self?.changed(change) }
        showBar()
        afterword.load()
        MidgarSignals.noteScreen("player_afterword", feature: true)
    }

    override var isFocusScope: Bool { true }
    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .default }
    override var preferredFocusView: View? { navigation }
    override var remembersFocus: Bool { true }

    private func changed(_ change: Afterword.Change) {
        screen.changed(change)
        if change == .ratingRefused { onRatingRefused?() }
        showBar()
    }

    private var isAtRoot: Bool { navigation.screens.count == 1 }

    private func showBar() {
        bar.show(isAtRoot: isAtRoot, canWrite: isAtRoot && screen.canWrite)
    }

    /// The next episode along the bottom, or nothing for nil.
    func show(next offer: UpNextOffer?) {
        let hadFocus = nextPanel.containsFocus
        if let offer { next.show(offer) }
        guard nextPanel.isHidden != (offer == nil) else { return }
        nextPanel.isHidden = offer == nil
        if hadFocus { window?.focus.focus(navigation, animated: false) }
        setNeedsLayout()
        layoutIfNeeded()
        keepFocusInView()
    }

    /// The next episode's row takes the bottom of the comments, so the one the keyboard is on moves up out from under it.
    private func keepFocusInView() {
        guard navigation.containsFocus, let focused = window?.focusedView else { return }
        focused.superview?.reveal(focused.frame, of: focused, animated: true)
    }

    // MARK: - The keyboard and the pointer

    /// Back a screen, or out when this is the first one.
    private func goBack() {
        if navigation.top?.handleBack() == true { return }
        if !navigation.pop() { onClose?() }
    }

    /// Space plays and pauses unless it would press what the keyboard is on.
    private var spacePauses: Bool {
        screen.isOnStars || window?.isFocusVisible != true
    }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        onViewerActed?()
        guard event.modifiers.isEmpty else { return false }
        switch event.key {
        case .escape, .back:
            goBack()
        case .space where spacePauses:
            onTogglePause?()
        default:
            return false
        }
        return true
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        onViewerActed?()
        if button == .back { goBack() }
        return true
    }

    override func scrolled(_ event: ScrollEvent) -> Bool { true }
    override func showContextMenu(at point: Point?) -> Bool { true }

    /// What the viewer sets once and keeps: whether the credits uncover spoilers, and what happens when they start.
    private func presentOptions(from anchor: Rect) {
        guard let window else { return }
        typealias Action = ContextMenuView.Action
        let menu = ContextMenuView(anchor: anchor) { [weak self] in
            guard let self else { return [] }
            let spoilers = Action(AfterwordCopy.spoilers, symbol: "eye", isChecked: afterword.showsSpoilers, keepsOpen: true) { [weak self] in
                self?.afterword.showsSpoilers.toggle()
            }
            return [.action(spoilers), .separator, .section(AfterwordCopy.atCredits)] + CreditsAfterword.allCases.map { choice in
                .action(Action(choice.title, isChecked: Preferences.creditsAfterword == choice, keepsOpen: true) { Preferences.creditsAfterword = choice })
            }
        }
        menu.present(in: window)
    }

    // MARK: - Layout

    /// The stack starts as far above the bar's lower edge as every screen in it keeps free at its top for the app's tab bar, so a
    /// thread and the composer begin right under the bar, as the comments do.
    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let barHeight = bar.sizeThatFits(bounds.size).height
        bar.frame = Rect(x: 0, y: 0, width: bounds.width, height: barHeight)
        let margin = metrics.tv(32)
        let nextHeight = next.sizeThatFits(Size(width: bounds.width - margin * 2, height: 0)).height
        let floor = nextPanel.isHidden ? bounds.height : bounds.height - nextHeight - metrics.tv(24) * 2
        nextPanel.frame = Rect(x: margin, y: bounds.height - nextHeight - metrics.tv(24), width: bounds.width - margin * 2, height: nextHeight)
        let top = barHeight - metrics.tabBarClearance
        navigation.frame = Rect(x: 0, y: top, width: bounds.width, height: max(floor - top, 1))
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }

    override func drawOverlay(_ context: inout DrawContext) {
        let separator = Theme.current.palette.separator
        context.fill(Rect(x: 0, y: 0, width: 1, height: bounds.height), radius: 0, color: separator)
        guard !nextPanel.isHidden else { return }
        context.fill(Rect(x: 0, y: navigation.frame.maxY, width: bounds.width, height: 1), radius: 0, color: separator)
    }
}

/// The dock's top: close, or back from a thread, then the title's name over which episode it is, and the two buttons.
@MainActor
private final class AfterwordBar: View {
    var onLeading: (() -> Void)?
    var onWrite: (() -> Void)?
    var onOptions: ((Rect) -> Void)?

    private let leading = ButtonView(style: .chip(selected: false), title: nil, symbol: "xmark")
    private let write = ButtonView(style: .chip(selected: false), title: nil, symbol: "square.and.pencil")
    private let options = ButtonView(style: .chip(selected: false), title: nil, symbol: "ellipsis")
    private let heading = Label(font: Theme.current.type.cardTitle, color: Theme.current.palette.label)
    private let subheading = Label(font: Theme.current.type.cardSubtitle, color: Theme.current.palette.labelSecondary)

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        [heading, subheading, leading, write, options].forEach(addSubview)
        heading.isHeading = true
        write.spokenTitle = TraktCommunityCopy.writeReview
        options.spokenTitle = String(localized: "Options")
        leading.onPress = { [weak self] in self?.onLeading?() }
        write.onPress = { [weak self] in self?.onWrite?() }
        options.onPress = { [weak self] in self.map { $0.onOptions?($0.options.frameInWindow) } }
    }

    func show(heading name: String, subheading line: String?) {
        heading.text = name
        subheading.text = line ?? ""
        setNeedsLayout()
    }

    func show(isAtRoot: Bool, canWrite: Bool) {
        leading.symbol = isAtRoot ? "xmark" : "chevron.left"
        leading.spokenTitle = isAtRoot ? AfterwordCopy.close : String(localized: "Back")
        write.isHidden = !canWrite
        options.isHidden = !isAtRoot
        setNeedsLayout()
    }

    private var margin: Float { Theme.current.metrics.tv(32) }
    private var side: Float { Theme.current.metrics.chipHeight }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: max(side + Theme.current.metrics.tv(28) * 2, Theme.current.metrics.tabBarClearance))
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let gap = metrics.tv(16)
        let y = ((bounds.height - side) / 2).rounded()
        leading.frame = Rect(x: margin, y: y, width: side, height: side)
        var right = bounds.width - margin
        for button in [options, write] where !button.isHidden {
            button.frame = Rect(x: right - side, y: y, width: side, height: side)
            right -= side + gap
        }
        let x = leading.frame.maxX + gap
        let room = Size(width: max(right - x, 1), height: 0)
        let name = heading.sizeThatFits(room)
        let line = subheading.sizeThatFits(room)
        let top = ((bounds.height - name.height - line.height) / 2).rounded()
        heading.frame = Rect(x: x, y: top, width: room.width, height: name.height)
        subheading.frame = Rect(x: x, y: top + name.height, width: room.width, height: line.height)
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
        context.fill(Rect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1), radius: 0, color: Theme.current.palette.separator)
    }
}

/// The next episode in one row: its still, Up Next over its code and title, and the sign that pressing it plays it.
@MainActor
private final class AfterwordNextRow: View {
    private let still = ArtworkView()
    private var episode: PlexMetadata?

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        addSubview(still)
    }

    override var isPointerInteractive: Bool { false }
    override var accessibilityLabel: String? { [UpNextText.eyebrow(asksStillWatching: false), line].joined(separator: ", ") }

    func show(_ offer: UpNextOffer) {
        episode = offer.episode
        still.source = (offer.episode.visibleThumb ?? offer.episode.art).map { .path($0, .backdrop) }
        setNeedsDisplay()
    }

    private var line: String {
        [DetailFormat.episodeCode(season: episode?.parentIndex, episode: episode?.index), episode?.visibleTitle].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    private var inset: Float { Theme.current.metrics.tv(16) }

    override func sizeThatFits(_ size: Size) -> Size { Size(width: size.width, height: Theme.current.metrics.tv(122)) }

    override func layoutSubviews() {
        let height = bounds.height - inset * 2
        still.cornerRadius = Theme.current.metrics.radiusXS
        still.frame = Rect(x: inset, y: inset, width: (height * 16 / 9).rounded(), height: height)
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let glyph = theme.metrics.tv(34)
        let x = still.frame.maxX + theme.metrics.tv(24)
        let playX = bounds.width - theme.metrics.tv(28) - glyph
        let width = max(playX - theme.metrics.tv(20) - x, 1)
        let eyebrow = TextLayout(UpNextText.eyebrow(asksStillWatching: false), font: theme.type.eyebrow, maxWidth: width, scale: scale)
        let title = TextLayout(line, font: theme.type.cardTitle, maxWidth: width, scale: scale)
        let top = ((bounds.height - eyebrow.size.height - title.size.height) / 2).rounded()
        context.text(eyebrow, at: Point(x: x, y: top), color: theme.palette.accentText)
        context.text(title, at: Point(x: x, y: top + eyebrow.size.height), color: theme.palette.label)
        context.symbol("play.fill", in: Rect(x: playX, y: ((bounds.height - glyph) / 2).rounded(), width: glyph, height: glyph), color: theme.palette.accentText)
    }
}
