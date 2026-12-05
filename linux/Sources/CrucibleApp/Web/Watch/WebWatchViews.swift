import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln

/// The Up Next panel: the queue the viewer lined up, which a right click or a row's close button rearranges or empties,
/// then what the channel offers after it, which Autoplay plays when the queue runs out.
@MainActor
final class WebWatchUpNextView: View {
    var onPlay: ((WebEntry) -> Void)?
    /// A right click on a row: its video, whether it is queued, and where to open the menu.
    var onMenu: ((WebEntry, Bool, Rect) -> Void)?
    var onRemove: ((WebEntry) -> Void)?
    var onClear: (() -> Void)?
    var onToggleAutoplay: (() -> Void)?
    var onSizeChange: (() -> Void)?

    private(set) var queued: [WebEntry] = []
    private(set) var suggested: [WebEntry] = []
    private var autoplay = true
    private var suggestionsTitle = ""
    private var rows: [WebWatchVideoRow] = []
    private let queueHeading = WebWatchSectionHeading()
    private let suggestionsHeading = WebWatchSectionHeading()
    private let clearButton = WebWatchLinkButton(title: WebWatchCopy.clearQueue, symbol: "xmark")
    private let autoplayButton = WebWatchLinkButton(title: WebWatchCopy.autoplayOn, symbol: "play.fill")
    private let status = StatusLineView()

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        clearButton.onPress = { [weak self] in self?.onClear?() }
        autoplayButton.onPress = { [weak self] in self?.onToggleAutoplay?() }
        [status, queueHeading, suggestionsHeading, clearButton, autoplayButton].forEach(addSubview)
        rebuild()
    }

    func show(_ message: String?, busy: Bool = false) {
        status.show(message, busy: busy)
        onSizeChange?()
    }

    func set(queued: [WebEntry], suggested: [WebEntry], suggestionsTitle: String, autoplay: Bool) {
        guard queued != self.queued || suggested != self.suggested || suggestionsTitle != self.suggestionsTitle || autoplay != self.autoplay else { return }
        self.queued = queued
        self.suggested = suggested
        self.suggestionsTitle = suggestionsTitle
        self.autoplay = autoplay
        rebuild()
    }

    private func rebuild() {
        rows.forEach { $0.removeFromSuperview() }
        queueHeading.text = WebWatchCopy.queueTitle(queued.count)
        suggestionsHeading.text = suggestionsTitle
        autoplayButton.title = autoplay ? WebWatchCopy.autoplayOn : WebWatchCopy.autoplayOff
        autoplayButton.symbol = autoplay ? "play.fill" : "pause"
        autoplayButton.isSelected = autoplay
        queueHeading.isHidden = queued.isEmpty
        clearButton.isHidden = queued.isEmpty
        suggestionsHeading.isHidden = suggested.isEmpty
        autoplayButton.isHidden = suggested.isEmpty
        rows = queued.map { makeRow($0, isQueued: true) } + suggested.map { makeRow($0, isQueued: false) }
        setNeedsLayout()
        onSizeChange?()
    }

    private func makeRow(_ entry: WebEntry, isQueued: Bool) -> WebWatchVideoRow {
        let row = WebWatchVideoRow(entry, removable: isQueued)
        row.onPress = { [weak self] in self?.onPlay?(entry) }
        row.onMenu = { [weak self] anchor in self?.onMenu?(entry, isQueued, anchor) }
        row.onRemove = { [weak self] in self?.onRemove?(entry) }
        addSubview(row)
        return row
    }

    private var inset: Float { Theme.current.metrics.tv(36) }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: place(width: size.width, apply: false))
    }

    override func layoutSubviews() {
        _ = place(width: bounds.width, apply: true)
    }

    /// Lays the panel out top to bottom and gives its height: the status, the queue under its heading, then the
    /// suggestions under theirs.
    private func place(width: Float, apply: Bool) -> Float {
        let metrics = Theme.current.metrics
        let column = max(width - inset * 2, 1)
        var y: Float = 0
        let statusHeight = status.sizeThatFits(Size(width: column, height: 0)).height
        if apply { status.frame = Rect(x: inset, y: y, width: column, height: statusHeight) }
        y += statusHeight
        func heading(_ title: WebWatchSectionHeading, _ button: WebWatchLinkButton) {
            guard !title.isHidden else { return }
            let buttonSize = button.sizeThatFits(Size(width: column, height: 0))
            let height = max(title.sizeThatFits(Size(width: column, height: 0)).height, buttonSize.height)
            if apply {
                title.frame = Rect(x: inset, y: y + metrics.tv(8), width: max(column - buttonSize.width, 1), height: height)
                button.frame = Rect(x: width - inset - buttonSize.width + metrics.tv(10), y: y + metrics.tv(8) + (height - buttonSize.height) / 2,
                                    width: buttonSize.width, height: buttonSize.height)
            }
            y += height + metrics.tv(12)
        }
        func place(_ placed: ArraySlice<WebWatchVideoRow>) {
            for row in placed {
                let height = row.sizeThatFits(Size(width: width, height: 0)).height
                if apply { row.frame = Rect(x: 0, y: y, width: width, height: height) }
                y += height
            }
        }
        heading(queueHeading, clearButton)
        place(rows.prefix(queued.count))
        heading(suggestionsHeading, autoplayButton)
        place(rows.dropFirst(queued.count))
        return y
    }
}

/// A heading inside a panel, in small capitals and the secondary colour.
@MainActor
final class WebWatchSectionHeading: View {
    var text = "" { didSet { if text != oldValue { setNeedsDisplay() } } }

    override var accessibilityRole: AccessibilityRole { .heading }
    override var accessibilityLabel: String? { text }

    private func layout(width: Float, scale: Float) -> TextLayout {
        TextLayout(text.uppercased(), font: Theme.current.type.caption1, maxWidth: max(width, 1), maxLines: 1, scale: scale)
    }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: layout(width: size.width, scale: window?.scale ?? 1).size.height)
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let laidOut = layout(width: bounds.width, scale: scale)
        context.text(laidOut, at: Point(x: 0, y: (bounds.height - laidOut.size.height) / 2), color: Theme.current.palette.labelSecondary)
    }
}

/// A video of the Up Next panel: its picture beside its title, its channel and its facts.
@MainActor
final class WebWatchVideoRow: View {
    let entry: WebEntry
    var onPress: (() -> Void)?
    var onMenu: ((Rect) -> Void)?
    var onRemove: (() -> Void)?
    private let picture = ArtworkView()
    private let removeButton: ButtonView?
    private var hover = Animated(0)
    private var focus = Animated(0)

    init(_ entry: WebEntry, removable: Bool = false) {
        self.entry = entry
        removeButton = removable ? ButtonView(style: .plain, title: nil, symbol: "xmark") : nil
        super.init()
        picture.source = WebArtwork.source(for: entry)
        picture.cornerRadius = Theme.current.metrics.tv(12)
        addSubview(picture)
        if let removeButton {
            removeButton.spokenTitle = WebWatchCopy.removeFromQueue
            removeButton.onPress = { [weak self] in self?.onRemove?() }
            addSubview(removeButton)
        }
    }

    override var canBecomeFocused: Bool { true }
    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .pointer }
    override var accessibilityRole: AccessibilityRole { .button }
    override var accessibilityLabel: String? { [entry.title, WebFormatting.byline(entry)].compactMap { $0 }.joined(separator: ", ") }

    private var inset: Float { Theme.current.metrics.tv(36) }
    private var artSize: Size {
        let height = Theme.current.metrics.tv(104)
        return Size(width: (height * 16 / 9).rounded(), height: height)
    }
    private var textX: Float { inset + artSize.width + Theme.current.metrics.tv(16) }
    private var removeSide: Float { removeButton == nil ? 0 : Theme.current.metrics.tv(56) }

    private var cachedLayouts: (width: Float, scale: Float, title: TextLayout, byline: TextLayout?)?

    private func layouts(width: Float, scale: Float) -> (title: TextLayout, byline: TextLayout?) {
        if let cachedLayouts, cachedLayouts.width == width, cachedLayouts.scale == scale { return (cachedLayouts.title, cachedLayouts.byline) }
        let type = Theme.current.type
        let column = max(width - textX - inset - removeSide, 1)
        let title = TextLayout(entry.title, font: type.callout, maxWidth: column, maxLines: 2, scale: scale)
        let byline = WebFormatting.byline(entry).map { TextLayout($0, font: type.footnote, maxWidth: column, maxLines: 1, scale: scale) }
        cachedLayouts = (width, scale, title, byline)
        return (title, byline)
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        let laidOut = layouts(width: size.width, scale: window?.scale ?? 1)
        let text = laidOut.title.size.height + (laidOut.byline.map { metrics.tv(4) + $0.size.height } ?? 0)
        return Size(width: size.width, height: max(artSize.height, text) + metrics.tv(24))
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        picture.frame = Rect(x: inset, y: metrics.tv(12), width: artSize.width, height: artSize.height)
        removeButton?.frame = Rect(x: bounds.width - inset - removeSide + metrics.tv(12), y: (bounds.height - removeSide) / 2,
                                   width: removeSide, height: removeSide)
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        let laidOut = layouts(width: bounds.width, scale: scale)
        if hover.value > 0.01 || focus.value > 0.01 {
            let plate = bounds.insetBy(metrics.tv(8), metrics.tv(4))
            context.fill(plate, radius: metrics.tv(14), color: theme.palette.label.withAlpha(0.06 * hover.value))
            if focus.value > 0.01 {
                context.stroke(plate, radius: metrics.tv(14), width: max(1.5, 2 / scale), color: theme.palette.accent.withAlpha(focus.value))
            }
        }
        var y = metrics.tv(12) + max((artSize.height - laidOut.title.size.height - (laidOut.byline?.size.height ?? 0)) / 2, 0)
        context.text(laidOut.title, at: Point(x: textX, y: y), color: theme.palette.label)
        y += laidOut.title.size.height
        if let byline = laidOut.byline {
            y += metrics.tv(4)
            context.text(byline, at: Point(x: textX, y: y), color: theme.palette.labelSecondary)
        }
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [hover.advance(dt), focus.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    override func pointerEntered() {
        hover.set(1, animation: .fade)
        startAnimating()
    }

    override func pointerExited() {
        hover.set(0, animation: .fade)
        startAnimating()
    }

    override func focusDidChange(focused: Bool, animated: Bool) {
        focus.set(focused ? 1 : 0, animation: .fade)
        startAnimating()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        if button == .secondary, let onMenu {
            onMenu(transformToWindow.apply(Rect(x: point.x, y: point.y, width: 1, height: 1)))
            return true
        }
        guard button == .primary else { return false }
        onPress?()
        return true
    }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        switch event.key {
        case .return, .keypadEnter, .space: onPress?()
        case .menu: onMenu?(transformToWindow.apply(bounds))
        case .delete, .backspace:
            guard removeButton != nil else { return false }
            onRemove?()
        default: return false
        }
        return true
    }
}

/// What the publisher wrote under the video: the facts, the description itself, the chapters it names as buttons that
/// jump there, and the addresses it gives.
@MainActor
final class WebWatchDescriptionView: View {
    var summary = "" { didSet { rebuild() } }
    var facts: String? { didSet { rebuild() } }
    var chapters: [WebChapter] = [] { didSet { rebuild() } }
    var links: [URL] = [] { didSet { rebuild() } }
    var onSeek: ((Double) -> Void)?
    var onLink: ((URL) -> Void)?
    var onSizeChange: (() -> Void)?

    private let factsLabel = Label("", font: Theme.current.type.footnote, color: Theme.current.palette.labelSecondary, maxLines: 2)
    private var more: WebWatchLinkButton?
    private var needsMore = false
    private var showsAll = false
    private var chapterViews: [WebWatchTextRow] = []
    private var linkViews: [WebWatchTextRow] = []
    private let chaptersTitle = Label("", font: Theme.current.type.eyebrow, color: Theme.current.palette.labelSecondary, maxLines: 1)
    private let linksTitle = Label("", font: Theme.current.type.eyebrow, color: Theme.current.palette.labelSecondary, maxLines: 1)

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        chaptersTitle.text = ChapterList.title.uppercased()
        linksTitle.text = WebWatchCopy.links.uppercased()
        [factsLabel, chaptersTitle, linksTitle].forEach(addSubview)
    }

    private var inset: Float { Theme.current.metrics.tv(36) }

    private func rebuild() {
        chapterViews.forEach { $0.removeFromSuperview() }
        chapterViews = chapters.map { chapter in
            let row = WebWatchTextRow(title: chapter.title, detail: TransportView.clock(chapter.start), symbol: "play")
            row.onPress = { [weak self] in self?.onSeek?(chapter.start) }
            addSubview(row)
            return row
        }
        linkViews.forEach { $0.removeFromSuperview() }
        linkViews = links.map { url in
            let row = WebWatchTextRow(title: url.host ?? url.absoluteString, detail: Self.shortPath(url), symbol: "link")
            row.onPress = { [weak self] in self?.onLink?(url) }
            addSubview(row)
            return row
        }
        factsLabel.text = facts ?? ""
        onSizeChange?()
    }

    private var cachedLayouts: (width: Float, scale: Float, showsAll: Bool, facts: TextLayout?, summary: TextLayout)?

    private func layouts(width: Float, scale: Float) -> (facts: TextLayout?, summary: TextLayout) {
        if let cachedLayouts, cachedLayouts.width == width, cachedLayouts.scale == scale, cachedLayouts.showsAll == showsAll {
            return (cachedLayouts.facts, cachedLayouts.summary)
        }
        let type = Theme.current.type
        let column = max(width - inset * 2, 1)
        let facts = (facts?.isEmpty == false) ? TextLayout(facts ?? "", font: type.footnote, maxWidth: column, maxLines: 2, scale: scale) : nil
        let summary = TextLayout(summary, font: type.body, maxWidth: column, maxLines: showsAll ? 0 : 10, scale: scale)
        cachedLayouts = (width, scale, showsAll, facts, summary)
        return (facts, summary)
    }

    private var headingHeight: Float { Theme.current.metrics.tv(46) }
    private var moreHeight: Float { Theme.current.metrics.tv(44) }

    override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        let laidOut = layouts(width: size.width, scale: window?.scale ?? 1)
        needsMore = laidOut.summary.isTruncated && !showsAll
        var height = (laidOut.facts.map { $0.size.height + metrics.tv(10) } ?? 0) + laidOut.summary.size.height + (needsMore ? moreHeight : 0)
        if !chapterViews.isEmpty {
            height += headingHeight + chapterViews.reduce(Float(0)) { $0 + $1.sizeThatFits(Size(width: size.width, height: size.height)).height }
        }
        if !linkViews.isEmpty {
            height += headingHeight + linkViews.reduce(Float(0)) { $0 + $1.sizeThatFits(Size(width: size.width, height: size.height)).height }
        }
        return Size(width: size.width, height: height)
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let width = max(bounds.width - inset * 2, 1)
        let laidOut = layouts(width: bounds.width, scale: window?.scale ?? 1)
        if needsMore, more == nil {
            let button = WebWatchLinkButton(title: WebWatchCopy.showMore)
            button.onPress = { [weak self] in
                self?.showsAll = true
                self?.rebuild()
                self?.onSizeChange?()
            }
            addSubview(button)
            more = button
        } else if !needsMore, let button = more {
            button.removeFromSuperview()
            more = nil
        }
        var y: Float = 0
        if let facts = laidOut.facts {
            factsLabel.frame = Rect(x: inset, y: 0, width: width, height: facts.size.height)
            y = facts.size.height + metrics.tv(10)
        } else {
            factsLabel.frame = .zero
        }
        if let more {
            more.frame = Rect(x: inset - metrics.tv(10), y: y + laidOut.summary.size.height - metrics.tv(6),
                              width: min(more.sizeThatFits(Size(width: width, height: 0)).width, width), height: moreHeight)
            y += moreHeight
        }
        y += laidOut.summary.size.height
        chaptersTitle.isHidden = chapterViews.isEmpty
        if !chapterViews.isEmpty {
            y += metrics.tv(10)
            chaptersTitle.frame = Rect(x: inset, y: y, width: width, height: headingHeight - metrics.tv(10))
            y += headingHeight - metrics.tv(10)
            for row in chapterViews {
                let height = row.sizeThatFits(Size(width: bounds.width, height: bounds.height)).height
                row.frame = Rect(x: 0, y: y, width: bounds.width, height: height)
                y += height
            }
        }
        linksTitle.isHidden = linkViews.isEmpty
        if !linkViews.isEmpty {
            y += metrics.tv(10)
            linksTitle.frame = Rect(x: inset, y: y, width: width, height: headingHeight - metrics.tv(10))
            y += headingHeight - metrics.tv(10)
            for row in linkViews {
                let height = row.sizeThatFits(Size(width: bounds.width, height: bounds.height)).height
                row.frame = Rect(x: 0, y: y, width: bounds.width, height: height)
                y += height
            }
        }
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        let laidOut = layouts(width: bounds.width, scale: scale)
        var y: Float = 0
        if let facts = laidOut.facts {
            context.text(facts, at: Point(x: inset, y: 0), color: theme.palette.labelSecondary)
            y = facts.size.height + metrics.tv(10)
        }
        context.text(laidOut.summary, at: Point(x: inset, y: y), color: theme.palette.label)
    }

    /// The end of an address that says what it is: its path and query without the site, kept short.
    private static func shortPath(_ url: URL) -> String? {
        var text = url.path
        if text.isEmpty || text == "/" { return nil }
        if let query = url.query { text += "?" + query }
        return text.count > 42 ? String(text.prefix(41)) + "…" : text
    }
}

/// One line of a panel that does something: a chapter with its time, an address with its site.
@MainActor
final class WebWatchTextRow: View {
    var title: String
    var detail: String?
    var symbol: Symbol?
    var onPress: (() -> Void)?
    private var hover = Animated(0)
    private var focus = Animated(0)

    init(title: String, detail: String? = nil, symbol: Symbol? = nil) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        super.init()
    }

    override var canBecomeFocused: Bool { true }
    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .pointer }
    override var accessibilityRole: AccessibilityRole { .button }
    override var accessibilityLabel: String? { [title, detail].compactMap { $0 }.joined(separator: ", ") }

    private var inset: Float { Theme.current.metrics.tv(36) }
    private var symbolSide: Float { Theme.current.metrics.tv(26) }
    private var detailWidth: Float { detail.map { TextLayout($0, font: Theme.current.type.footnote, maxLines: 1, scale: window?.scale ?? 1).size.width } ?? 0 }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: Theme.current.metrics.tv(52))
    }

    override func layoutSubviews() {}

    private var cachedLayouts: (width: Float, scale: Float, title: TextLayout, detail: TextLayout?)?

    private func layouts(width: Float, scale: Float) -> (title: TextLayout, detail: TextLayout?) {
        if let cachedLayouts, cachedLayouts.width == width, cachedLayouts.scale == scale { return (cachedLayouts.title, cachedLayouts.detail) }
        let theme = Theme.current
        let metrics = theme.metrics
        let detail = detail.map { TextLayout($0, font: theme.type.footnote, maxWidth: width, maxLines: 1, scale: scale) }
        let symbolWidth = symbol == nil ? 0 : symbolSide + metrics.tv(10)
        let titleWidth = max(width - inset * 2 - symbolWidth - (detail.map { $0.size.width + metrics.tv(14) } ?? 0), 1)
        let title = TextLayout(title, font: theme.type.callout, maxWidth: titleWidth, maxLines: 1, scale: scale)
        cachedLayouts = (width, scale, title, detail)
        return (title, detail)
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        let plate = Rect(x: inset - metrics.tv(10), y: 0, width: bounds.width - inset * 2 + metrics.tv(20), height: bounds.height)
        if hover.value > 0.01 { context.fill(plate, radius: metrics.tv(10), color: theme.palette.label.withAlpha(0.07 * hover.value)) }
        if focus.value > 0.01 {
            context.stroke(plate, radius: metrics.tv(10), width: max(1.5, 2 / scale), color: theme.palette.accent.withAlpha(focus.value))
        }
        var x = inset
        if let symbol {
            context.symbol(symbol, in: Rect(x: x, y: (bounds.height - symbolSide) / 2, width: symbolSide, height: symbolSide), color: theme.palette.labelSecondary)
            x += symbolSide + metrics.tv(10)
        }
        let detail = layouts(width: bounds.width, scale: scale).detail
        let title = layouts(width: bounds.width, scale: scale).title
        context.text(title, at: Point(x: x, y: (bounds.height - title.size.height) / 2), color: theme.palette.label)
        if let detail {
            context.text(detail, at: Point(x: bounds.maxX - inset - detail.size.width, y: (bounds.height - detail.size.height) / 2),
                         color: theme.palette.labelSecondary)
        }
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [hover.advance(dt), focus.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    override func pointerEntered() {
        hover.set(1, animation: .fade)
        startAnimating()
    }

    override func pointerExited() {
        hover.set(0, animation: .fade)
        startAnimating()
    }

    override func focusDidChange(focused: Bool, animated: Bool) {
        focus.set(focused ? 1 : 0, animation: .fade)
        startAnimating()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary else { return false }
        onPress?()
        return true
    }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.key == .return || event.key == .keypadEnter || event.key == .space else { return false }
        onPress?()
        return true
    }
}

/// The video's captions as text: each line when it is spoken, the one being said lit, a click on any of them jumping
/// there, and Follow Playback keeping the line in view as the video plays.
@MainActor
final class WebWatchTranscriptView: View {
    var cues: [WebTranscript.Cue] = [] { didSet { rebuild() } }
    var position: Double = 0 { didSet { highlight() } }
    var follows = false {
        didSet {
            followButton.isSelected = follows
            followButton.title = follows ? String(localized: "Following", comment: "A channel or a transcript that is followed") : WebWatchCopy.followPlayback
            if follows { revealCurrent() }
        }
    }
    var onSeek: ((Double) -> Void)?
    var onToggleFollow: (() -> Void)?
    var onSizeChange: (() -> Void)?
    /// The line being said when Follow Playback is on, for the sheet holding the transcript to keep it in view.
    var onReveal: ((Rect) -> Void)?

    private var rows: [WebWatchCueView] = []
    private var current: Int?
    private let followButton = WebWatchLinkButton(title: WebWatchCopy.followPlayback, symbol: "arrow.down")
    private let status = StatusLineView()

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        followButton.onPress = { [weak self] in self?.onToggleFollow?() }
        addSubview(followButton)
        addSubview(status)
    }

    func show(_ message: String?, busy: Bool = false, tone: StatusLineView.Tone = .neutral) {
        status.show(message, busy: busy, tone: tone)
        onSizeChange?()
    }

    private var inset: Float { Theme.current.metrics.tv(36) }
    private var headerHeight: Float { Theme.current.metrics.tv(56) }

    private func rebuild() {
        rows.forEach { $0.removeFromSuperview() }
        rows = cues.map { cue in
            let row = WebWatchCueView(cue)
            row.onPress = { [weak self] in
                guard let self else { return }
                self.onSeek?(cue.start)
                if !self.follows { self.onToggleFollow?() }
            }
            addSubview(row)
            return row
        }
        current = nil
        highlight()
        onSizeChange?()
    }

    private func highlight() {
        let index = WebTranscript(cues: cues).index(at: position)
        guard index != current else { return }
        if let current, rows.indices.contains(current) { rows[current].isCurrent = false }
        current = index
        if let index, rows.indices.contains(index) { rows[index].isCurrent = true }
        revealCurrent()
    }

    /// Where the line being said stands while Follow Playback is on, once every couple of seconds at most.
    private func revealCurrent() {
        guard follows, let current, rows.indices.contains(current), let onReveal else { return }
        let now = ContinuousClock.now
        if let last = lastReveal, last.duration(to: now) < .seconds(2) { return }
        lastReveal = now
        onReveal(rows[current].frame)
    }

    private var lastReveal: ContinuousClock.Instant?

    override func sizeThatFits(_ size: Size) -> Size {
        var height = headerHeight
        height += status.sizeThatFits(Size(width: max(size.width - inset * 2, 1), height: size.height)).height
        height += rows.reduce(Float(0)) { $0 + $1.sizeThatFits(Size(width: size.width, height: size.height)).height }
        return Size(width: size.width, height: height)
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let width = max(bounds.width - inset * 2, 1)
        followButton.frame = Rect(x: inset - metrics.tv(10), y: metrics.tv(6), width: followButton.sizeThatFits(Size(width: width, height: 0)).width, height: metrics.tv(44))
        let statusHeight = status.sizeThatFits(Size(width: width, height: bounds.height)).height
        status.frame = Rect(x: inset, y: headerHeight, width: width, height: statusHeight)
        var y = headerHeight + statusHeight
        for row in rows {
            let height = row.sizeThatFits(Size(width: bounds.width, height: bounds.height)).height
            row.frame = Rect(x: 0, y: y, width: bounds.width, height: height)
            y += height
        }
    }
}

/// One line of the transcript: when it is said and what is said, lit while the video says it.
@MainActor
final class WebWatchCueView: View {
    let cue: WebTranscript.Cue
    var onPress: (() -> Void)?
    var isCurrent = false { didSet { if isCurrent != oldValue { setNeedsDisplay() } } }
    private var hover = Animated(0)
    private var focus = Animated(0)

    init(_ cue: WebTranscript.Cue) {
        self.cue = cue
        super.init()
    }

    override var canBecomeFocused: Bool { true }
    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .pointer }
    override var accessibilityRole: AccessibilityRole { .button }
    override var accessibilityLabel: String? { "\(TransportView.clock(cue.start)), \(cue.text)" }

    private var inset: Float { Theme.current.metrics.tv(36) }
    private var timeWidth: Float { Theme.current.metrics.tv(84) }

    private var cached: (width: Float, scale: Float, time: TextLayout, text: TextLayout)?

    private func layouts(width: Float, scale: Float) -> (time: TextLayout, text: TextLayout) {
        if let cached, cached.width == width, cached.scale == scale { return (cached.time, cached.text) }
        let type = Theme.current.type
        let column = max(width - inset * 2 - timeWidth, 1)
        let time = TextLayout(TransportView.clock(cue.start), font: type.footnote, maxWidth: timeWidth, maxLines: 1, scale: scale)
        let text = TextLayout(cue.text, font: type.callout, maxWidth: column, maxLines: 4, scale: scale)
        cached = (width, scale, time, text)
        return (time, text)
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        let laidOut = layouts(width: size.width, scale: window?.scale ?? 1)
        return Size(width: size.width, height: max(laidOut.text.size.height, laidOut.time.size.height) + metrics.tv(18))
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        let laidOut = layouts(width: bounds.width, scale: scale)
        let plate = Rect(x: inset - metrics.tv(8), y: 0, width: bounds.width - inset * 2 + metrics.tv(16), height: bounds.height)
        if isCurrent { context.fill(plate, radius: metrics.tv(8), color: theme.palette.accent.withAlpha(0.14)) }
        if hover.value > 0.01, !isCurrent { context.fill(plate, radius: metrics.tv(8), color: theme.palette.label.withAlpha(0.06 * hover.value)) }
        if focus.value > 0.01 {
            context.stroke(plate, radius: metrics.tv(8), width: max(1.5, 2 / scale), color: theme.palette.accent.withAlpha(focus.value))
        }
        if isCurrent {
            context.fill(Rect(x: inset - metrics.tv(8), y: metrics.tv(6), width: max(2, 3 / scale), height: bounds.height - metrics.tv(12)),
                         radius: 1.5, color: theme.palette.accent)
        }
        let textColor = theme.palette.label
        let timeColor = isCurrent ? theme.palette.accentText : theme.palette.labelTertiary
        context.text(laidOut.time, at: Point(x: inset, y: (bounds.height - laidOut.time.size.height) / 2), color: timeColor)
        context.text(laidOut.text, at: Point(x: inset + timeWidth, y: (bounds.height - laidOut.text.size.height) / 2), color: textColor)
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [hover.advance(dt), focus.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    override func pointerEntered() {
        hover.set(1, animation: .fade)
        startAnimating()
    }

    override func pointerExited() {
        hover.set(0, animation: .fade)
        startAnimating()
    }

    override func focusDidChange(focused: Bool, animated: Bool) {
        focus.set(focused ? 1 : 0, animation: .fade)
        startAnimating()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary else { return false }
        onPress?()
        return true
    }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.key == .return || event.key == .keypadEnter || event.key == .space else { return false }
        onPress?()
        return true
    }
}

/// The channel that published the video: its name, its handle and how many follow it, a Follow button, and the way to
/// its page.
@MainActor
final class WebWatchChannelView: View {
    var entry: WebEntry?
    var video: WebVideo?
    var isFollowing = false { didSet { followButton.title = isFollowing ? String(localized: "Following", comment: "A channel that is followed")
                                                          : String(localized: "Follow", comment: "Button that follows a channel") } }
    var onFollow: (() -> Void)?
    var onOpen: (() -> Void)?
    var onPlay: ((WebEntry) -> Void)?
    var onSizeChange: (() -> Void)?

    private var videos: [WebEntry] = []
    private var videoRows: [WebWatchVideoRow] = []
    private let latestTitle = Label("", font: Theme.current.type.eyebrow, color: Theme.current.palette.labelSecondary, maxLines: 1)
    private let picture = ArtworkView()
    private let name = Label("", font: Theme.current.type.headline, color: Theme.current.palette.label, maxLines: 2)
    private let facts = Label("", font: Theme.current.type.footnote, color: Theme.current.palette.labelSecondary, maxLines: 2)
    private let followButton = ButtonView(style: .chip(selected: false), title: String(localized: "Follow", comment: "Button that follows a channel"),
                                          symbol: "person.badge.plus")
    private let openButton = WebWatchLinkButton(title: String(localized: "Go to Channel", comment: "Web video menu"), symbol: "chevron.right")

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        followButton.onPress = { [weak self] in self?.onFollow?() }
        openButton.onPress = { [weak self] in self?.onOpen?() }
        latestTitle.text = String(localized: "Latest Videos", comment: "A channel's newest videos, under its name").uppercased()
        [picture, name, facts, followButton, openButton, latestTitle].forEach(addSubview)
    }

    /// The channel's newest videos, offered under its name.
    func show(latest: [WebEntry]) {
        latestTitle.isHidden = latest.isEmpty
        guard latest.map(\.id) != videos.map(\.id) else { return }
        videos = latest
        videoRows.forEach { $0.removeFromSuperview() }
        videoRows = latest.map { entry in
            let row = WebWatchVideoRow(entry)
            row.onPress = { [weak self] in self?.onPlay?(entry) }
            addSubview(row)
            return row
        }
        onSizeChange?()
    }

    func show(_ entry: WebEntry, video: WebVideo?, avatar: String?) {
        self.entry = entry
        self.video = video
        picture.source = WebArtwork.source(avatar)
        picture.isHidden = avatar == nil
        name.text = entry.channel ?? video?.channel ?? ""
        var parts: [String] = []
        if let handle = video?.channelHandle { parts.append(handle.hasPrefix("@") ? handle : "@" + handle) }
        if let followers = video?.channelFollowers, followers > 0 {
            parts.append(String(localized: "\(Formatters.compactCount(followers)) subscribers", comment: "How many follow a channel on its site, as in \"25.8M subscribers\""))
        }
        facts.text = parts.joined(separator: " · ")
        followButton.isHidden = entry.channelID == nil
        latestTitle.isHidden = videos.isEmpty
        onSizeChange?()
    }

    private var inset: Float { Theme.current.metrics.tv(36) }
    private var avatar: Float { Theme.current.metrics.tv(96) }

    override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        let column = max(size.width - inset * 2, 1)
        let nameHeight = name.sizeThatFits(Size(width: column, height: size.height)).height
        let factsHeight = facts.sizeThatFits(Size(width: column, height: size.height)).height
        let button = followButton.sizeThatFits(Size(width: column, height: metrics.chipHeight)).height
        var height = metrics.tv(18) + avatar + metrics.tv(16) + nameHeight + metrics.tv(6) + factsHeight + metrics.tv(18) + button + metrics.tv(12)
        if !videos.isEmpty {
            height += metrics.tv(58) + latestTitle.sizeThatFits(Size(width: column, height: size.height)).height
            height += videoRows.reduce(Float(0)) { $0 + $1.sizeThatFits(Size(width: size.width, height: size.height)).height }
        }
        return Size(width: size.width, height: height)
    }

    /// The channel's initials, for a channel with no picture: the first letters of its first two words.
    private var initials: String {
        let words = (entry?.channel ?? video?.channel ?? "").split(separator: " ").prefix(2)
        return words.compactMap { $0.first.map(String.init) }.joined().uppercased()
    }

    override func draw(_ context: inout DrawContext) {
        guard picture.isHidden, let scale = window?.scale else { return }
        let theme = Theme.current
        let rect = picture.frame
        context.fill(rect, radius: rect.width / 2, color: theme.palette.accent.withAlpha(0.18))
        let layout = TextLayout(initials, font: theme.type.title3, maxLines: 1, scale: scale)
        context.text(layout, at: Point(x: rect.midX - layout.size.width / 2, y: rect.midY - layout.size.height / 2), color: theme.palette.accentText)
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let width = max(bounds.width - inset * 2, 1)
        picture.frame = Rect(x: inset, y: metrics.tv(18), width: avatar, height: avatar)
        picture.cornerRadius = avatar / 2
        var y = metrics.tv(18) + avatar + metrics.tv(16)
        let nameHeight = name.sizeThatFits(Size(width: width, height: bounds.height)).height
        name.frame = Rect(x: inset, y: y, width: width, height: nameHeight)
        y += nameHeight + metrics.tv(6)
        let factsHeight = facts.sizeThatFits(Size(width: width, height: bounds.height)).height
        facts.frame = Rect(x: inset, y: y, width: width, height: factsHeight)
        y += factsHeight + metrics.tv(18)
        let button = followButton.sizeThatFits(Size(width: width, height: metrics.chipHeight))
        followButton.frame = Rect(x: inset, y: y, width: button.width, height: metrics.chipHeight)
        y += metrics.chipHeight + metrics.tv(12)
        let open = openButton.sizeThatFits(Size(width: width, height: 0))
        openButton.frame = Rect(x: inset - metrics.tv(10), y: y, width: min(open.width, width), height: metrics.tv(44))
        y += metrics.tv(52)
        latestTitle.isHidden = videos.isEmpty
        guard !videos.isEmpty else { return }
        let heading = latestTitle.sizeThatFits(Size(width: width, height: bounds.height))
        latestTitle.frame = Rect(x: inset, y: y, width: width, height: heading.height)
        y += heading.height
        for row in videoRows {
            let height = row.sizeThatFits(Size(width: bounds.width, height: bounds.height)).height
            row.frame = Rect(x: 0, y: y, width: bounds.width, height: height)
            y += height
        }
    }
}

/// The addresses a description gives, without their trailing punctuation and once each, in the order it gives them.
enum WebWatchLinks {
    static func inText(_ text: String, limit: Int = 12) -> [URL] {
        var found: [URL] = []
        var seen: Set<String> = []
        for token in text.split(whereSeparator: { $0.isWhitespace || $0 == "\n" || $0 == "\"" || $0 == "<" || $0 == ">" }) {
            var text = String(token)
            while let last = text.last, ".,;:!?)]}'".contains(last) { text.removeLast() }
            guard text.lowercased().hasPrefix("http://") || text.lowercased().hasPrefix("https://"), let url = URL(string: text),
                  seen.insert(url.absoluteString).inserted else { continue }
            found.append(url)
            if found.count >= limit { break }
        }
        return found
    }
}
