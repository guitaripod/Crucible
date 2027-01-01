import Foundation
import Kiln

/// What a channel without a logo wears in its place.
public enum GuideMark: Equatable, Sendable {
    case symbol(Symbol)
    case text(String)

    /// Draws the mark in the middle of a logo's tile.
    @MainActor
    func draw(in tile: Rect, scale: Float, context: inout DrawContext) {
        let accent = Theme.current.palette.accent
        switch self {
        case .symbol(let symbol):
            let side = tile.height * 0.5
            context.symbol(symbol, in: Rect(x: tile.midX - side / 2, y: tile.midY - side / 2, width: side, height: side), color: accent)
        case .text(let text):
            let layout = Self.lettering(text, within: tile.width * 0.88, scale: scale)
            context.text(layout, at: Point(x: tile.midX - layout.size.width / 2, y: tile.midY - layout.size.height / 2), color: accent)
        }
    }

    /// The words at headline size, or smaller in the languages that write a decade too long for the tile.
    @MainActor
    private static func lettering(_ text: String, within width: Float, scale: Float) -> TextLayout {
        var font = Theme.current.type.headline
        let layout = TextLayout(text, font: font, scale: scale)
        guard layout.size.width > width else { return layout }
        font.size *= width / layout.size.width
        return TextLayout(text, font: font, scale: scale)
    }
}

/// A channel's row in the TV guide.
public struct GuideRow: Equatable, Sendable {
    public var id: String
    public var number: String?
    public var title: String
    public var logo: ArtworkSource?
    /// Shown until the logo is there, and where there is none.
    public var mark: GuideMark?
    public var isFavorite: Bool
    /// The airings on the row, in time order; nil while they load.
    public var cells: [GuideCell]?
    /// Small tags beside the number: the channel's region and picture quality.
    public var tags: [String]
    /// The channel's whole name as its source writes it, shown when the pointer rests on the channel.
    public var fullTitle: String?

    public init(id: String, number: String?, title: String, logo: ArtworkSource?, isFavorite: Bool, cells: [GuideCell]?, tags: [String] = [],
                fullTitle: String? = nil, mark: GuideMark? = nil) {
        self.mark = mark
        self.id = id
        self.number = number
        self.title = title
        self.logo = logo
        self.isFavorite = isFavorite
        self.cells = cells
        self.tags = tags
        self.fullTitle = fullTitle
    }
}

/// One airing in a guide row.
public struct GuideCell: Equatable, Sendable {
    public var id: String
    public var title: String
    public var detail: String?
    public var start: Date
    public var end: Date
    public var isNew: Bool
    public var isRecording: Bool

    public init(id: String, title: String, detail: String?, start: Date, end: Date, isNew: Bool = false, isRecording: Bool = false) {
        self.id = id
        self.title = title
        self.detail = detail
        self.start = start
        self.end = end
        self.isNew = isNew
        self.isRecording = isRecording
    }
}

/// The TV guide: channels down the leading edge, their airings across a timeline that starts at `origin`, a line at the
/// present moment, and one focus that moves airing by airing with the arrows or the d-pad (Up and Down keep the time),
/// Page Up and Page Down by a screenful, Home back to now. Only the rows on screen are drawn, so a guide of hundreds of
/// channels scrolls as lightly as a short one. Select opens the focused airing, Play plays its channel, the Menu key or a
/// right click opens its menu; the wheel scrolls (with Shift, through time), and on a desk the channels have a scrollbar
/// down the guide's trailing edge that shows while they scroll or the pointer is on it, widens under the pointer, drags
/// and pages on a click.
@MainActor
public final class GuideGridView: View {
    public var rows: [GuideRow] = [] {
        didSet {
            layoutCache.removeAll()
            if rows.map(\.id) != oldValue.map(\.id) {
                logos = logos.filter { id, _ in rows.contains { $0.id == id } }
                cursorRow = min(cursorRow, max(rows.count - 1, 0))
            }
            clampScroll(animated: false)
            reportVisibleRows()
            setNeedsDisplay()
        }
    }

    /// Where the timeline begins: nothing before it is shown.
    public var origin = Date() {
        didSet {
            layoutCache.removeAll()
            if cursorTime < origin { cursorTime = origin }
            setNeedsDisplay()
        }
    }

    /// The present moment, where the line is drawn and airings count as on.
    public var now = Date() { didSet { setNeedsDisplay() } }

    public var onActivate: ((GuideRow, GuideCell?) -> Void)?
    public var onPlay: ((GuideRow) -> Void)?
    public var onContextMenu: ((GuideRow, GuideCell?, Point?) -> Void)?
    /// The ids of the rows on screen, whenever they change, so their airings can load.
    public var onVisibleRows: (([String]) -> Void)?
    /// The ids of the rows on screen, when a manual refresh asks for their airings again.
    public var onRefreshVisibleRows: (([String]) -> Void)?
    public var onFocusMove: ((GuideRow, GuideCell?) -> Void)?
    /// The pointer came to rest over an airing (with its rectangle in window points), or left the airings (nil).
    public var onHover: ((GuideRow, GuideCell, Rect)?) -> Void = { _ in }
    /// The labels the guide draws: the time format, and the words for a row still loading and one without listings.
    public var timeLabel: (Date) -> String = { date in
        let formatter = DateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter.string(from: date)
    }

    public var loadingText = "…"
    public var emptyText = ""

    private var cursorRow = 0
    private var cursorTime = Date()
    private var scrollY = Animated(0)
    private var scrollX = Animated(0)
    private var lift = Animated(0)
    /// How far the desktop scrollbar has widened under the pointer, 0 to 1.
    private var widen = Animated(0)
    private var reveal = ScrollbarReveal()
    /// Where on the bar's thumb a drag took hold, in points from its start, while it is being dragged.
    private var thumbGrab: Float?
    private var hovered: (row: Int, cell: Int?)?
    private var logos: [String: ArtworkSlot] = [:]
    private var lastVisible: [String] = []
    private var layoutCache: [String: TextLayout] = [:]

    public override init(frame: Rect = .zero) {
        super.init(frame: frame)
        clipsToBounds = true
    }

    public override var canBecomeFocused: Bool { !rows.isEmpty }
    public override var accessibilityRole: AccessibilityRole { .list }
    public override var accessibilityLabel: String? {
        guard rows.indices.contains(cursorRow) else { return nil }
        let row = rows[cursorRow]
        let cell = focusedCell.map { row.cells?[$0] } ?? nil
        return [row.number, row.title, cell?.title, cell.map { "\(timeLabel($0.start)) – \(timeLabel($0.end))" }].compactMap { $0 }.joined(separator: ", ")
    }

    // MARK: Geometry

    private var metrics: Metrics { Theme.current.metrics }
    private var channelWidth: Float { metrics.tv(Theme.current.density == .desk ? 380 : 430) }
    private var headerHeight: Float { metrics.tv(64) }
    private var rowHeight: Float { metrics.tv(Theme.current.density == .desk ? 96 : 116) }
    private var rowGap: Float { metrics.tv(8) }
    private var pointsPerHour: Float { metrics.tv(Theme.current.density == .desk ? 640 : 760) }
    private var gridLeft: Float { channelWidth + metrics.tv(12) }
    private var gridWidth: Float { max(bounds.width - gridLeft, 1) }
    private var rowPitch: Float { rowHeight + rowGap }

    private func x(of date: Date) -> Float {
        gridLeft + Float(date.timeIntervalSince(origin) / 3600) * pointsPerHour - scrollX.value
    }

    private func date(atX x: Float) -> Date {
        origin.addingTimeInterval(TimeInterval((x - gridLeft + scrollX.value) / pointsPerHour * 3600))
    }

    private func y(ofRow index: Int) -> Float {
        headerHeight + Float(index) * rowPitch - scrollY.value
    }

    private var visibleRange: Range<Int> {
        guard !rows.isEmpty else { return 0..<0 }
        let first = max(Int((scrollY.value / rowPitch).rounded(.down)) - 1, 0)
        let count = Int(((bounds.height - headerHeight) / rowPitch).rounded(.up)) + 3
        return first..<min(first + count, rows.count)
    }

    // MARK: Scrollbar

    /// The rows' height, which is the part of the guide the channel scroll moves.
    private var rowsHeight: Float { max(bounds.height - headerHeight, 0) }

    /// How far the channel scroll can go, as `clampY` leaves it.
    private var maximumOffset: Float { max(Float(rows.count) * rowPitch - rowsHeight + rowGap, 0) }

    /// Whether the channels have a desktop scrollbar to show.
    private var hasScrollbar: Bool { ScrollView.desktopScrollbars && maximumOffset > 0 }

    /// The strip along the trailing edge the bar takes, below the time ruler.
    private var scrollbarLane: Rect {
        Rect(x: bounds.width - DesktopScrollbar.laneWidth, y: headerHeight, width: DesktopScrollbar.laneWidth, height: rowsHeight)
    }

    /// Where the bar's thumb starts in its lane and how long it is.
    private var thumbSpan: (start: Float, length: Float) {
        DesktopScrollbar.thumb(viewport: rowsHeight, content: Float(rows.count) * rowPitch,
                               progress: maximumOffset > 0 ? scrollY.value / maximumOffset : 0)
    }

    /// The index of the focused row's airing at the cursor's time.
    private var focusedCell: Int? {
        guard rows.indices.contains(cursorRow), let cells = rows[cursorRow].cells else { return nil }
        return cells.firstIndex { $0.start <= cursorTime && cursorTime < $0.end }
    }

    // MARK: Public moves

    /// Scrolls back to the present and puts the focus on what is on now in the focused row.
    public func jumpToNow(animated: Bool = true) {
        cursorTime = max(now, origin)
        scrollX.set(0, animation: animated ? .scroll : nil)
        reveal(animated: animated)
        focusMoved()
    }

    /// Asks for the airings of the rows on screen again, even ones read within the last fifteen minutes.
    public func refreshVisibleRows() {
        onRefreshVisibleRows?(visibleRange.map { rows[$0].id })
    }

    /// Moves the focus to the row with `id`, at the present.
    public func focusRow(_ id: String, animated: Bool = false) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        cursorRow = index
        cursorTime = max(now, origin)
        reveal(animated: animated)
        focusMoved()
    }

    /// The focused row and airing.
    public var focused: (row: GuideRow, cell: GuideCell?)? {
        guard rows.indices.contains(cursorRow) else { return nil }
        let row = rows[cursorRow]
        return (row, focusedCell.flatMap { row.cells?[$0] })
    }

    // MARK: Input

    public override func keyPressed(_ event: KeyEvent) -> Bool {
        guard !rows.isEmpty, event.modifiers.subtracting(.shift).isEmpty else { return false }
        switch event.key {
        case .up:
            guard cursorRow > 0 else { return false }
            moveRow(by: -1)
        case .down:
            guard cursorRow < rows.count - 1 else { return false }
            moveRow(by: 1)
        case .left:
            return moveAcross(forward: false)
        case .right:
            return moveAcross(forward: true)
        case .pageUp:
            moveRow(by: -max(visibleRange.count - 3, 1))
        case .pageDown:
            moveRow(by: max(visibleRange.count - 3, 1))
        case .home:
            jumpToNow()
        case .end:
            cursorRow = rows.count - 1
            reveal(animated: true)
            focusMoved()
        case .mediaPlay, Key.character("p"):
            onPlay?(rows[cursorRow])
        default:
            return false
        }
        return true
    }

    public override func activate() {
        guard let focused else { return }
        onActivate?(focused.row, focused.cell)
    }

    public override func showContextMenu(at point: Point?) -> Bool {
        guard let focused else { return false }
        let anchor = point ?? transformToWindow.apply(focusedRect ?? bounds).origin
        onContextMenu?(focused.row, focused.cell, anchor)
        return true
    }

    private func moveRow(by delta: Int) {
        let target = min(max(cursorRow + delta, 0), rows.count - 1)
        guard target != cursorRow else { return }
        cursorRow = target
        reveal(animated: true)
        focusMoved()
    }

    /// Moves to the airing before or after the focused one; past the listings, half an hour at a time. Left from the
    /// first half hour leaves the guide, as a list's leading edge does.
    private func moveAcross(forward: Bool) -> Bool {
        let cells = rows[cursorRow].cells ?? []
        if let index = focusedCell {
            let next = index + (forward ? 1 : -1)
            if cells.indices.contains(next) {
                cursorTime = max(cells[next].start, origin).addingTimeInterval(1)
            } else {
                let edge = forward ? cells[index].end : cells[index].start.addingTimeInterval(-1)
                guard edge > origin else { return false }
                cursorTime = forward ? edge.addingTimeInterval(1) : max(edge.addingTimeInterval(-1799), origin)
            }
        } else {
            let step: TimeInterval = forward ? 1800 : -1800
            let moved = cursorTime.addingTimeInterval(step)
            guard moved >= origin else { return false }
            if forward, let following = cells.first(where: { $0.start > cursorTime }), following.start < moved {
                cursorTime = following.start.addingTimeInterval(1)
            } else if !forward, let before = cells.last(where: { $0.end <= cursorTime }), before.end > moved {
                cursorTime = max(before.start, origin).addingTimeInterval(1)
            } else {
                cursorTime = moved
            }
        }
        reveal(animated: true)
        focusMoved()
        return true
    }

    private func focusMoved() {
        lift.reset(0.6)
        lift.set(1, animation: .focus)
        startAnimating()
        setNeedsDisplay()
        if let focused { onFocusMove?(focused.row, focused.cell) }
    }

    /// Scrolls so the focused row and the start of its airing are on screen.
    private func reveal(animated: Bool) {
        let top = Float(cursorRow) * rowPitch
        let visibleHeight = bounds.height - headerHeight
        var targetY = scrollY.target
        if top < targetY + rowPitch * 0.5 { targetY = top - rowPitch * 0.5 }
        if top + rowPitch > targetY + visibleHeight - rowPitch * 0.5 { targetY = top + rowPitch * 1.5 - visibleHeight }
        let cellStart: Date = focusedCell.flatMap { rows[cursorRow].cells?[$0].start } ?? cursorTime
        let startX = Float(max(cellStart, origin).timeIntervalSince(origin) / 3600) * pointsPerHour
        let cursorX = Float(cursorTime.timeIntervalSince(origin) / 3600) * pointsPerHour
        var targetX = scrollX.target
        if cursorX < targetX + metrics.tv(40) { targetX = max(startX - metrics.tv(40), 0) }
        if cursorX > targetX + gridWidth - metrics.tv(200) { targetX = max(cursorX - gridWidth * 0.4, 0) }
        scrollY.set(clampY(targetY), animation: animated ? .scroll : nil)
        scrollX.set(max(targetX, 0), animation: animated ? .scroll : nil)
        startAnimating()
        reportVisibleRows()
    }

    private func clampY(_ value: Float) -> Float {
        let content = Float(rows.count) * rowPitch
        let room = bounds.height - headerHeight
        return min(max(value, 0), max(content - room + rowGap, 0))
    }

    private func clampScroll(animated: Bool) {
        scrollY.set(clampY(scrollY.target), animation: animated ? .scroll : nil)
    }

    public override func cursor(at point: Point) -> Cursor {
        hasScrollbar && scrollbarLane.contains(point) ? .default : super.cursor(at: point)
    }

    public override func scrolled(_ event: ScrollEvent) -> Bool {
        let horizontal = event.modifiers.contains(.shift) || abs(event.dx) > abs(event.dy)
        let amount = horizontal ? (event.modifiers.contains(.shift) ? event.dy : event.dx) : event.dy
        let step = event.source == .wheel ? (event.notchesY != 0 || event.notchesX != 0 ? (horizontal ? (event.notchesX != 0 ? event.notchesX : event.notchesY) : event.notchesY) * rowPitch : amount) : amount
        if horizontal {
            scrollX.reset(max(scrollX.value + step, 0))
        } else {
            scrollY.reset(clampY(scrollY.value + step))
            showScrollbar()
        }
        hovered = nil
        reportHover()
        reportVisibleRows()
        setNeedsDisplay()
        return true
    }

    public override func pointerMoved(to point: Point) {
        if hasScrollbar, scrollbarLane.contains(point) {
            setWidened(true)
            showScrollbar()
            guard hovered != nil else { return }
            hovered = nil
            setNeedsDisplay()
            reportHover()
            return
        }
        setWidened(thumbGrab != nil)
        let hit = self.hit(point)
        if hit?.row != hovered?.row || hit?.cell != hovered?.cell {
            hovered = hit
            setNeedsDisplay()
            reportHover()
        }
    }

    public override func pointerExited() {
        hovered = nil
        setWidened(thumbGrab != nil)
        setNeedsDisplay()
        reportHover()
    }

    /// The channel's whole name over the channel column, which may have shortened it.
    public override func tooltip(at point: Point) -> String? {
        guard point.x < gridLeft, let hit = hit(point) else { return nil }
        let row = rows[hit.row]
        return [row.number, row.fullTitle ?? row.title].compactMap { $0 }.joined(separator: "  ")
    }

    private func reportHover() {
        guard let hovered, let index = hovered.cell, let cell = rows[hovered.row].cells?[index] else {
            onHover(nil)
            return
        }
        let y = y(ofRow: hovered.row)
        let left = max(x(of: cell.start), gridLeft)
        let rect = Rect(x: left, y: y, width: max(min(x(of: cell.end), bounds.width) - left, metrics.tv(40)), height: rowHeight)
        onHover((rows[hovered.row], cell, transformToWindow.apply(rect)))
    }

    public override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        if hasScrollbar, scrollbarLane.contains(point) {
            if button == .primary { pressScrollbar(at: point) }
            return true
        }
        guard let hit = hit(point) else { return false }
        let wasFocused = isFocused && hit.row == cursorRow && (hit.cell == focusedCell || hit.cell == nil && point.x < gridLeft)
        cursorRow = hit.row
        if point.x >= gridLeft {
            let time = date(atX: point.x)
            if let index = hit.cell, let cell = rows[hit.row].cells?[index] {
                cursorTime = max(cell.start, origin).addingTimeInterval(1)
            } else {
                cursorTime = max(time, origin)
            }
        } else {
            cursorTime = max(now, origin)
        }
        window?.focus.focus(self, animated: true, reveal: false)
        focusMoved()
        switch button {
        case .primary:
            if point.x < gridLeft {
                onPlay?(rows[hit.row])
            } else if wasFocused {
                activate()
            }
        case .secondary:
            onContextMenu?(rows[hit.row], focused?.cell, transformToWindow.apply(point))
        case .middle:
            onPlay?(rows[hit.row])
        default:
            return false
        }
        return true
    }

    public override func pointerDragged(to point: Point) {
        guard let grab = thumbGrab else { return }
        let thumb = thumbSpan
        let travel = max(rowsHeight - thumb.length - 8, 1)
        scrollY.reset(clampY((point.y - headerHeight - grab - 4) / travel * maximumOffset))
        showScrollbar()
        hovered = nil
        reportHover()
        reportVisibleRows()
        setNeedsDisplay()
    }

    public override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard thumbGrab != nil else { return }
        thumbGrab = nil
        setWidened(inside && scrollbarLane.contains(point))
    }

    /// A press on the bar's thumb, or beside it: takes hold of the thumb, or pages by a screenful towards the click.
    private func pressScrollbar(at point: Point) {
        let thumb = thumbSpan
        let top = headerHeight + thumb.start
        if point.y >= top, point.y <= top + thumb.length {
            thumbGrab = point.y - top
        } else {
            let page = rowsHeight * 0.9
            scrollY.set(clampY(scrollY.target + (point.y < top ? -page : page)), animation: .scroll)
            showScrollbar()
            startAnimating()
            reportVisibleRows()
        }
        setWidened(true)
    }

    private func setWidened(_ on: Bool) {
        guard widen.target != (on ? 1 : 0) else { return }
        widen.set(on ? 1 : 0, animation: .timed(duration: 0.12, curve: .easeOut))
        startAnimating()
    }

    /// The channels scrolled or the pointer is on the bar's lane: the bar shows until a moment after both stop.
    private func showScrollbar() {
        guard hasScrollbar else { return }
        reveal.show()
        startAnimating()
    }

    /// The row and airing under `point`.
    private func hit(_ point: Point) -> (row: Int, cell: Int?)? {
        guard point.y >= headerHeight else { return nil }
        let index = Int(((point.y - headerHeight + scrollY.value) / rowPitch).rounded(.down))
        guard rows.indices.contains(index) else { return nil }
        guard point.x >= gridLeft else { return (index, nil) }
        let time = date(atX: point.x)
        let cell = rows[index].cells?.firstIndex { $0.start <= time && time < $0.end }
        return (index, cell)
    }

    public override func focusDidChange(focused: Bool, animated: Bool) {
        if focused { focusMoved() } else { setNeedsDisplay() }
    }

    public override func advanceAnimations(_ dt: Float) -> Bool {
        var moving = scrollY.advance(dt)
        moving = scrollX.advance(dt) || moving
        moving = lift.advance(dt) || moving
        moving = widen.advance(dt) || moving
        moving = reveal.advance(dt, held: widen.target > 0 || scrollY.isAnimating) || moving
        for slot in logos.values { moving = slot.advance(dt) || moving }
        if moving { reportVisibleRows() }
        setNeedsDisplay()
        return moving
    }

    public override func layoutSubviews() {
        layoutCache.removeAll()
        clampScroll(animated: false)
        reportVisibleRows()
    }

    private func reportVisibleRows() {
        let ids = visibleRange.map { rows[$0].id }
        guard ids != lastVisible else { return }
        lastVisible = ids
        onVisibleRows?(ids)
    }

    // MARK: Drawing

    private var focusedRect: Rect? {
        guard rows.indices.contains(cursorRow) else { return nil }
        let y = y(ofRow: cursorRow)
        if let index = focusedCell, let cell = rows[cursorRow].cells?[index] {
            let left = max(x(of: cell.start), gridLeft)
            return Rect(x: left, y: y, width: max(x(of: cell.end) - left - metrics.tv(6), metrics.tv(40)), height: rowHeight)
        }
        return Rect(x: gridLeft, y: y, width: gridWidth, height: rowHeight)
    }

    private func layout(_ key: String, _ text: String, font: Font, width: Float, maxLines: Int = 1) -> TextLayout? {
        guard width > metrics.tv(24), let scale = window?.scale else { return nil }
        let cacheKey = "\(key)|\(Int(width))|\(font.size)|\(font.weight.rawValue)|\(maxLines)"
        if let cached = layoutCache[cacheKey] { return cached }
        let made = TextLayout(text, font: font, maxWidth: width, maxLines: maxLines, scale: scale)
        layoutCache[cacheKey] = made
        return made
    }

    public override func draw(_ context: inout DrawContext) {
        let theme = Theme.current
        let palette = theme.palette
        let range = visibleRange
        let showsFocus = isFocused
        context.clipped(to: Rect(x: 0, y: headerHeight, width: bounds.width, height: bounds.height - headerHeight)) { inner in
            for index in range { drawRow(index, in: &inner, showsFocus: showsFocus) }
        }
        drawHeader(&context)
        let nowX = x(of: now)
        if nowX >= gridLeft, nowX <= bounds.width {
            let lineWidth = metrics.tv(3)
            context.fill(Rect(x: nowX - lineWidth / 2, y: headerHeight - metrics.tv(10), width: lineWidth, height: bounds.height - headerHeight + metrics.tv(10)),
                         radius: lineWidth / 2, color: palette.accent.withSRGBAlpha(0.85))
            let dot = metrics.tv(14)
            context.fill(Rect(x: nowX - dot / 2, y: headerHeight - metrics.tv(10) - dot / 2, width: dot, height: dot), radius: dot / 2, color: palette.accent)
        }
    }

    public override func drawOverlay(_ context: inout DrawContext) {
        guard hasScrollbar, reveal.value > 0.01 else { return }
        DesktopScrollbar.draw(&context, lane: scrollbarLane, thumb: thumbSpan, widen: widen.value,
                              color: ScrollView.indicatorColor.withAlpha(reveal.value))
    }

    private func drawHeader(_ context: inout DrawContext) {
        let theme = Theme.current
        let palette = theme.palette
        let slot: TimeInterval = 1800
        let first = Date(timeIntervalSince1970: (date(atX: gridLeft).timeIntervalSince1970 / slot).rounded(.down) * slot)
        var mark = first
        context.clipped(to: Rect(x: gridLeft, y: 0, width: gridWidth, height: headerHeight)) { inner in
            while x(of: mark) < bounds.width {
                let left = x(of: mark)
                let text = timeLabel(mark)
                if let label = layout("t\(mark.timeIntervalSince1970)", text, font: theme.type.caption1, width: metrics.tv(240)) {
                    inner.text(label, at: Point(x: (left + metrics.tv(12)).rounded(), y: ((headerHeight - label.size.height) / 2).rounded()),
                               color: palette.labelSecondary)
                }
                inner.fill(Rect(x: left, y: headerHeight * 0.3, width: metrics.tv(2), height: headerHeight * 0.4), color: palette.separator)
                mark = mark.addingTimeInterval(slot)
            }
        }
    }

    private func drawRow(_ index: Int, in context: inout DrawContext, showsFocus: Bool) {
        let theme = Theme.current
        let palette = theme.palette
        let row = rows[index]
        let y = y(ofRow: index)
        let isCursorRow = index == cursorRow
        let radius = metrics.radiusS
        let channelRect = Rect(x: 0, y: y, width: channelWidth, height: rowHeight)
        let rowFocused = showsFocus && isCursorRow
        context.fill(channelRect, radius: radius, color: rowFocused ? palette.surfaceHigh : palette.surface)
        let well = rowHeight - metrics.tv(24)
        let logoRect = Rect(x: metrics.tv(14), y: y + (rowHeight - well) / 2, width: well * 1.5, height: well)
        context.fill(logoRect, radius: metrics.radiusXS, color: palette.surfaceRaised)
        if let logo = row.logo, let scale = window?.scale {
            let slot = logos[row.id] ?? ArtworkSlot(owner: self)
            logos[row.id] = slot
            slot.show(logo, pixelWidth: Int(logoRect.width * scale), pixelHeight: Int(logoRect.height * scale), redraw: false)
            if let texture = slot.texture {
                context.image(texture, in: logoRect.insetBy(metrics.tv(6), metrics.tv(6)), radius: 0, opacity: slot.opacity, fit: true)
            }
        }
        if let mark = row.mark, logos[row.id]?.texture == nil, let scale = window?.scale { mark.draw(in: logoRect, scale: scale, context: &context) }
        drawChannelText(row, left: logoRect.maxX + metrics.tv(16), y: y, in: &context)
        context.clipped(to: Rect(x: gridLeft, y: y - metrics.tv(8), width: gridWidth, height: rowHeight + metrics.tv(16))) { inner in
            guard let cells = row.cells else {
                drawPlaceholder(loadingText, y: y, in: &inner, focused: rowFocused)
                return
            }
            let firstVisible = date(atX: gridLeft)
            let lastVisible = date(atX: bounds.width)
            var drewAny = false
            for (cellIndex, cell) in cells.enumerated() where cell.end > firstVisible && cell.start < lastVisible {
                drewAny = true
                let focusedHere = rowFocused && focusedCell == cellIndex
                let hoveredHere = hovered?.row == index && hovered?.cell == cellIndex
                drawCell(cell, rowID: row.id, y: y, in: &inner, focused: focusedHere, hovered: hoveredHere)
            }
            if !drewAny { drawPlaceholder(emptyText, y: y, in: &inner, focused: rowFocused) }
            if rowFocused, focusedCell == nil, drewAny {
                let rect = Rect(x: max(x(of: cursorTime) - metrics.tv(4), gridLeft), y: y, width: metrics.tv(8), height: rowHeight)
                inner.fill(rect, radius: metrics.tv(4), color: palette.focusFill)
            }
        }
    }

    /// The channel's number with its tags and favourite star on one line, and its name below on up to two lines, in a
    /// smaller size when one line cannot hold it, the whole block centred in the row.
    private func drawChannelText(_ row: GuideRow, left: Float, y: Float, in context: inout DrawContext) {
        let theme = Theme.current
        let palette = theme.palette
        let width = channelWidth - left - metrics.tv(14)
        let hasTopLine = row.number != nil || !row.tags.isEmpty || row.isFavorite
        var name = layout("c\(row.id)", row.title, font: theme.type.cardTitle, width: width)
        if let single = name, single.isTruncated {
            name = layout("c2\(row.id)", row.title, font: Font(size: theme.type.cardSubtitle.size, weight: .semibold), width: width, maxLines: 2)
        }
        let number = row.number.flatMap { layout("n\(row.id)", $0, font: Font(size: theme.type.caption1.size, weight: .semibold), width: width) }
        let topHeight = hasTopLine ? max(number?.size.height ?? 0, metrics.tv(26)) + metrics.tv(4) : 0
        let block = topHeight + (name?.size.height ?? 0)
        var top = (y + (rowHeight - block) / 2).rounded()
        if hasTopLine {
            var x = left
            let mid = top + (topHeight - metrics.tv(4)) / 2
            if let number {
                context.text(number, at: Point(x: x, y: (mid - number.size.height / 2).rounded()), color: palette.accentText)
                x += number.size.width + metrics.tv(10)
            }
            for tag in row.tags {
                guard let label = layout("g\(tag)", tag, font: Font(size: theme.type.caption2.size, weight: .semibold), width: metrics.tv(120)) else { continue }
                let rect = Rect(x: x, y: (mid - label.size.height / 2 - metrics.tv(3)).rounded(), width: label.size.width + metrics.tv(14), height: label.size.height + metrics.tv(6))
                guard rect.maxX <= left + width else { break }
                context.stroke(rect, radius: metrics.tv(5), width: metrics.tv(2), color: palette.labelTertiary)
                context.text(label, at: Point(x: rect.x + metrics.tv(7), y: rect.y + metrics.tv(3)), color: palette.labelSecondary)
                x = rect.maxX + metrics.tv(6)
            }
            if row.isFavorite {
                let side = metrics.tv(22)
                context.symbol("star.fill", in: Rect(x: x + metrics.tv(2), y: mid - side / 2, width: side, height: side), color: palette.accent)
            }
            top += topHeight
        }
        if let name { context.text(name, at: Point(x: left, y: top), color: palette.label) }
    }

    private func drawPlaceholder(_ text: String, y: Float, in context: inout DrawContext, focused: Bool) {
        let palette = Theme.current.palette
        let rect = Rect(x: gridLeft, y: y, width: gridWidth - metrics.tv(6), height: rowHeight)
        context.fill(rect, radius: metrics.radiusS, color: focused ? palette.focusFill : palette.surface.withSRGBAlpha(0.6))
        if let label = layout("p\(text)", text, font: Theme.current.type.cardSubtitle, width: rect.width - metrics.tv(40)) {
            context.text(label, at: Point(x: rect.minX + metrics.tv(20), y: (y + (rowHeight - label.size.height) / 2).rounded()),
                         color: focused ? palette.onFocusFillSecondary : palette.labelTertiary)
        }
    }

    private func drawCell(_ cell: GuideCell, rowID: String, y: Float, in context: inout DrawContext, focused: Bool, hovered: Bool) {
        let theme = Theme.current
        let palette = theme.palette
        let left = x(of: cell.start)
        let right = x(of: cell.end) - metrics.tv(6)
        guard right > left + metrics.tv(4) else { return }
        var rect = Rect(x: left, y: y, width: right - left, height: rowHeight)
        let isOn = cell.start <= now && now < cell.end
        let isPast = cell.end <= now
        if focused {
            let grow = metrics.tv(6) * lift.value
            rect = rect.insetBy(-grow, -grow)
            context.shadow(rect, radius: metrics.radiusS, blur: metrics.tv(18), offsetY: metrics.tv(8), opacity: 0.4 * lift.value)
        }
        let fill: Color = focused ? palette.focusFill : (hovered ? palette.surfaceHigh : (isOn ? palette.surfaceRaised : palette.surface))
        context.fill(rect, radius: metrics.radiusS, color: isPast && !focused ? fill.withSRGBAlpha(0.55) : fill)
        if isOn {
            let progress = Float(now.timeIntervalSince(cell.start) / cell.end.timeIntervalSince(cell.start))
            let bar = Rect(x: rect.minX + metrics.tv(12), y: rect.maxY - metrics.tv(12), width: max((rect.width - metrics.tv(24)) * progress, 0), height: metrics.tv(5))
            context.fill(Rect(x: bar.minX, y: bar.minY, width: rect.width - metrics.tv(24), height: bar.height), radius: bar.height / 2,
                         color: (focused ? palette.onFocusFill : palette.label).withSRGBAlpha(0.18))
            context.fill(bar, radius: bar.height / 2, color: focused ? palette.onFocusFill : palette.accent)
        }
        let textLeft = max(rect.minX, gridLeft) + metrics.tv(16)
        let textWidth = rect.maxX - textLeft - metrics.tv(12)
        var badges: [String] = []
        if cell.isRecording { badges.append("●") }
        let title = badges.isEmpty ? cell.title : "\(badges.joined()) \(cell.title)"
        let ink = focused ? palette.onFocusFill : palette.label
        let inkSecondary = focused ? palette.onFocusFillSecondary : palette.labelSecondary
        if let label = layout("a\(rowID)\(cell.id)\(cell.isRecording)", title, font: theme.type.cardTitle, width: textWidth) {
            context.text(label, at: Point(x: textLeft.rounded(), y: (y + metrics.tv(14)).rounded()), color: cell.isRecording && !focused ? palette.destructive : ink)
        }
        let detail = cell.detail ?? "\(timeLabel(cell.start)) – \(timeLabel(cell.end))"
        if let label = layout("d\(rowID)\(cell.id)", detail, font: theme.type.cardSubtitle, width: textWidth) {
            context.text(label, at: Point(x: textLeft.rounded(), y: (y + rowHeight - metrics.tv(22) - label.size.height).rounded()), color: inkSecondary)
        }
    }
}
