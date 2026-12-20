import Foundation
import Kiln

/// The Desktop layout's navigation (the tab bar's place on a desk): a column down one side edge of the window with Back
/// and Forward at its head, sections of destinations (Home and Search, the libraries, the viewer's own pages) and a
/// footer (Settings, the app's menu). One row is selected; the pointer lights the row under it; rows name their key in a
/// tooltip. A titled section folds away under its heading and stays folded (`collapsedSections`). Collapsed, the
/// column is a rail of symbols whose names show in tooltips, every row in it.
@MainActor
public final class SidebarView: View {
    public struct Item: Equatable {
        public var id: String
        public var title: String
        public var symbol: Symbol
        public var shortcut: String?
        /// How far down a tree the row sits: 0 for a destination, 1 for one that belongs to the destination above it,
        /// drawn indented under a line that joins them.
        public var level: Int
        /// The row's real picture in place of its symbol, as the library's own art: the symbol stands in until it
        /// arrives, and stays where the server has no picture.
        public var art: ArtworkSource?
        /// The colour of the row's mark, for a destination that stands for a service (a library's gold, YouTube's red);
        /// nil keeps the label colour.
        public var tint: Color?

        public init(id: String, title: String, symbol: Symbol, shortcut: String? = nil, level: Int = 0, art: ArtworkSource? = nil, tint: Color? = nil) {
            self.id = id
            self.title = title
            self.symbol = symbol
            self.shortcut = shortcut
            self.level = level
            self.art = art
            self.tint = tint
        }
    }

    /// How a destination that stands for something running is doing, as the dot on its mark shows it.
    public enum Health: Equatable, Sendable {
        case asking, good, trouble
    }

    /// A line under a destination's title and a dot on its mark, for one that stands for something running: the Plex
    /// server answering, scanning or waiting on an update.
    public struct Status: Equatable, Sendable {
        public var line: String
        public var health: Health

        public init(line: String, health: Health) {
            self.line = line
            self.health = health
        }
    }

    public struct Section: Equatable {
        public var title: String?
        public var items: [Item]
        /// What the section's folding is kept under: its own id, or its title.
        public var id: String?

        public init(title: String? = nil, items: [Item], id: String? = nil) {
            self.title = title
            self.items = items
            self.id = id ?? title
        }

        /// Whether the section folds away under its heading: any titled one.
        public var isFoldable: Bool { title != nil && id != nil }
    }

    public var sections: [Section] = [] { didSet { if sections != oldValue { rebuild() } } }
    public var footer: [Item] = [] { didSet { if footer != oldValue { rebuild() } } }
    /// The sections folded under their headings, by id.
    public var collapsedSections: Set<String> = [] {
        didSet {
            guard collapsedSections != oldValue else { return }
            headingViews.forEach { $0.isFolded = $0.sectionID.map(collapsedSections.contains) ?? false }
            setNeedsLayout()
            setNeedsDisplay()
        }
    }
    /// A section was folded or unfolded, with every folded section, for the app to keep.
    public var onCollapseChange: ((Set<String>) -> Void)?
    public private(set) var selectedID: String?
    public var onSelect: ((Item, Rect) -> Void)?
    public var onBack: (() -> Void)?
    public var onForward: (() -> Void)?
    public var canGoBack = false { didSet { if canGoBack != oldValue { back.isEnabled = canGoBack } } }
    public var canGoForward = false { didSet { if canGoForward != oldValue { forward.isEnabled = canGoForward } } }
    /// Whether Back and Forward head the column (the window's sidebar) or not (a list of categories beside a page).
    public var showsNavigation = true {
        didSet {
            back.isHidden = !showsNavigation
            forward.isHidden = !showsNavigation
            setNeedsLayout()
        }
    }
    /// A width of its own in place of the window sidebar's.
    public var preferredWidth: Float?
    /// The edge of the window the column stands against; the divider faces the page either way.
    public var side: SidebarSide = .left {
        didSet { if side != oldValue { setNeedsDisplay() } }
    }
    /// A rail of symbols instead of the full column.
    public var isCollapsed = false {
        didSet {
            guard isCollapsed != oldValue else { return }
            rows.forEach { $0.isCollapsed = isCollapsed }
            headingViews.forEach { $0.isHidden = isCollapsed }
            superview?.setNeedsLayout()
            setNeedsLayout()
            setNeedsDisplay()
        }
    }

    private let back = SidebarNavButton(symbol: "chevron.left")
    private let forward = SidebarNavButton(symbol: "chevron.right")
    private let scroller = ScrollView(axis: .vertical)
    private var rows: [SidebarRow] = []
    private var headingViews: [SidebarHeading] = []
    private var branches: [(top: Float, bottom: Float)] = []
    /// Whether the selected row is to be scrolled into view once the rows have their places.
    private var revealsSelection = false
    private var badges: [String: Int] = [:]
    private var statuses: [String: Status] = [:]

    public override init(frame: Rect = .zero) {
        super.init(frame: frame)
        back.spokenTitle = Strings.text("Back")
        back.shortcut = "Alt+←"
        forward.spokenTitle = Strings.text("Forward")
        forward.shortcut = "Alt+→"
        back.isEnabled = false
        forward.isEnabled = false
        back.onPress = { [weak self] in self?.onBack?() }
        forward.onPress = { [weak self] in self?.onForward?() }
        scroller.showsIndicator = false
        addSubview(scroller)
        addSubview(back)
        addSubview(forward)
    }

    /// How wide the column is: full, or the rail.
    public var width: Float { isCollapsed ? Theme.current.metrics.tv(128) : preferredWidth ?? Theme.current.metrics.tv(430) }

    public override var isPointerInteractive: Bool { true }
    public override var cursor: Cursor { .default }
    public override var remembersFocus: Bool { true }
    public override var preferredFocusView: View? { rows.first { $0.item.id == selectedID && !$0.isHidden } ?? rows.first { !$0.isHidden } }
    public override var accessibilityRole: AccessibilityRole { .tabList }

    /// Marks `id`'s row selected (nil for none).
    public func select(_ id: String?) {
        selectedID = id
        rows.forEach { $0.isSelected = $0.item.id == id }
        revealsSelection = id != nil
        setNeedsLayout()
    }

    /// Where `id`'s row sits in window points, for a menu it opens.
    public func frameOfRow(_ id: String) -> Rect? {
        rows.first { $0.item.id == id }?.frameInWindow
    }

    /// Puts a count of new things on a destination, or takes it away with nil or zero.
    public func setBadge(_ count: Int?, for id: String) {
        let value = count.flatMap { $0 > 0 ? $0 : nil }
        guard badges[id] != value else { return }
        if let value { badges[id] = value } else { badges.removeValue(forKey: id) }
        rows.first { $0.item.id == id }?.badge = value
        updateHeadingBadges()
    }

    /// Puts a status under a destination's title, or takes it away with nil; a row grows to hold its line.
    public func setStatus(_ status: Status?, for id: String) {
        guard statuses[id] != status else { return }
        let grows = (statuses[id] == nil) != (status == nil)
        if let status { statuses[id] = status } else { statuses.removeValue(forKey: id) }
        rows.first { $0.item.id == id }?.status = status
        if grows { setNeedsLayout() }
    }

    /// Folds or unfolds the section `id` and tells the app.
    public func toggleSection(_ id: String) {
        if collapsedSections.contains(id) { collapsedSections.remove(id) } else { collapsedSections.insert(id) }
        onCollapseChange?(collapsedSections)
    }

    private func isFolded(_ section: Section) -> Bool {
        !isCollapsed && section.isFoldable && section.id.map(collapsedSections.contains) == true
    }

    /// A folded heading shows a dot while a row folded under it has news.
    private func updateHeadingBadges() {
        for heading in headingViews {
            let section = sections.first { $0.id == heading.sectionID }
            heading.hasNews = section?.items.contains { badges[$0.id] != nil } ?? false
        }
    }

    private func rebuild() {
        rows.forEach { $0.removeFromSuperview() }
        rows = (sections.flatMap(\.items) + footer).map { item in
            let row = SidebarRow(item: item)
            row.isCollapsed = isCollapsed
            row.isSelected = item.id == selectedID
            row.badge = badges[item.id]
            row.status = statuses[item.id]
            row.onPress = { [weak self, weak row] in
                guard let self, let row else { return }
                self.onSelect?(row.item, row.frameInWindow)
            }
            return row
        }
        for row in rows {
            if footer.contains(where: { $0.id == row.item.id }) { addSubview(row) } else { scroller.addSubview(row) }
        }
        headingViews.forEach { $0.removeFromSuperview() }
        headingViews = sections.compactMap { section in
            guard let title = section.title else { return nil }
            let heading = SidebarHeading(title: title, sectionID: section.isFoldable ? section.id : nil, count: section.items.count,
                                         folded: section.isFoldable && section.id.map(collapsedSections.contains) == true)
            heading.isHidden = isCollapsed
            heading.onToggle = { [weak self] id in self?.toggleSection(id) }
            scroller.addSubview(heading)
            return heading
        }
        updateHeadingBadges()
        setNeedsLayout()
    }

    public override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let pad = metrics.tv(20)
        let rowHeight = metrics.tv(74)
        let navSide = metrics.tv(64)
        back.frame = Rect(x: pad, y: metrics.tv(28), width: navSide, height: navSide)
        forward.frame = isCollapsed
            ? Rect(x: pad, y: back.frame.maxY + metrics.tv(8), width: navSide, height: navSide)
            : Rect(x: back.frame.maxX + metrics.tv(10), y: back.frame.y, width: navSide, height: navSide)
        let top = showsNavigation ? forward.frame.maxY + metrics.tv(28) : metrics.tabBarClearance - metrics.tv(20)
        let footerHeight = Float(footer.count) * rowHeight + metrics.tv(24)
        scroller.frame = Rect(x: 0, y: top, width: bounds.width, height: max(bounds.height - top - footerHeight, 0))
        var y: Float = 0
        branches = []
        var rowIndex = 0
        var headingIndex = 0
        for (index, section) in sections.enumerated() {
            if index > 0 { y += metrics.tv(isCollapsed ? 20 : 26) }
            if section.title != nil {
                let heading = headingViews[headingIndex]
                headingIndex += 1
                if !isCollapsed {
                    heading.frame = Rect(x: pad, y: y, width: bounds.width - pad * 2, height: metrics.tv(52))
                    y += metrics.tv(52)
                }
            }
            let folded = isFolded(section)
            var branchTop: Float?
            for item in section.items {
                rows[rowIndex].isHidden = folded
                if folded {
                    rowIndex += 1
                    continue
                }
                let height = item.level > 0 ? metrics.tv(64) : (rows[rowIndex].status != nil && !isCollapsed ? metrics.tv(100) : rowHeight)
                rows[rowIndex].frame = Rect(x: pad, y: y, width: bounds.width - pad * 2, height: height)
                if item.level > 0, !isCollapsed {
                    branchTop = branchTop ?? y
                    if let top = branchTop { branches.append((top, y + height / 2)) }
                } else {
                    branchTop = nil
                }
                y += height
                rowIndex += 1
            }
        }
        branches = Self.joined(branches)
        scroller.contentLength = y + metrics.tv(12)
        if revealsSelection {
            revealsSelection = false
            if let row = rows.first(where: { row in row.isSelected && !row.isHidden && !footer.contains { $0.id == row.item.id } }) {
                scroller.reveal(row.frame, of: row, animated: false)
            }
        }
        var footerY = bounds.height - footerHeight + metrics.tv(12)
        while rowIndex < rows.count {
            rows[rowIndex].frame = Rect(x: pad, y: footerY, width: bounds.width - pad * 2, height: rowHeight)
            footerY += rowHeight
            rowIndex += 1
        }
    }

    /// The line down each run of rows that belong to the one above. Every row of a run comes in with the run's top, and the
    /// run's line ends at the middle of its last row.
    private static func joined(_ spans: [(top: Float, bottom: Float)]) -> [(top: Float, bottom: Float)] {
        var runs: [(top: Float, bottom: Float)] = []
        for span in spans {
            if let last = runs.last, last.top == span.top { runs[runs.count - 1].bottom = span.bottom } else { runs.append(span) }
        }
        return runs
    }

    /// Where the line between the column and the page is drawn: the page-facing edge.
    var separatorX: Float { side.isTrailing ? bounds.minX : bounds.maxX - 1 }

    public override func draw(_ context: inout DrawContext) {
        let theme = Theme.current
        let palette = theme.palette
        context.fill(bounds, color: palette.appearance == .dark ? Color(hex: 0x141210) : Color(hex: 0xECE7E1))
        context.fill(Rect(x: separatorX, y: bounds.minY, width: 1, height: bounds.height), color: palette.label.withAlpha(0.08))
        guard window != nil else { return }
        let offset = scroller.offset
        context.clipped(to: scroller.frame) { inner in
            let lineX = theme.metrics.tv(20 + 18 + 17)
            for branch in branches {
                inner.fill(Rect(x: lineX, y: scroller.frame.y + branch.top - offset, width: max(theme.metrics.tv(2), 1), height: branch.bottom - branch.top),
                           color: palette.label.withAlpha(0.14))
            }
        }
    }
}

/// A section's heading: its title in small capitals and, for a section that folds, a chevron that turns as it folds,
/// with how many rows wait under a folded one and a dot when one of them has news. Clicking or activating it folds the
/// section.
@MainActor
final class SidebarHeading: View {
    let title: String
    let sectionID: String?
    let count: Int
    var onToggle: ((String) -> Void)?
    var isFolded = false {
        didSet {
            guard isFolded != oldValue else { return }
            turn.set(isFolded ? 1 : 0, animation: .timed(duration: 0.18, curve: .easeOut))
            startAnimating()
        }
    }
    var hasNews = false { didSet { if hasNews != oldValue { setNeedsDisplay() } } }
    private var turn = Animated(0)
    private var hover = Animated(0)
    private var pressed = false

    init(title: String, sectionID: String?, count: Int, folded: Bool) {
        self.title = title
        self.sectionID = sectionID
        self.count = count
        isFolded = folded
        turn = Animated(folded ? 1 : 0)
        super.init()
    }

    override var canBecomeFocused: Bool { sectionID != nil }
    override var isPointerInteractive: Bool { sectionID != nil }
    override var cursor: Cursor { sectionID != nil ? .pointer : .default }
    override var accessibilityLabel: String? { title }
    override var accessibilityRole: AccessibilityRole { sectionID == nil ? .label : .button }
    override var accessibilityValue: String? {
        guard sectionID != nil else { return nil }
        return Strings.text(isFolded ? "Collapsed" : "Expanded")
    }

    override func tooltip(at point: Point) -> String? {
        guard sectionID != nil else { return nil }
        return Strings.text(isFolded ? "Show" : "Hide")
    }

    override func pointerEntered() { animateHover() }
    override func pointerExited() {
        pressed = false
        animateHover()
    }

    private func animateHover() {
        hover.set(isHovered ? 1 : 0, animation: .timed(duration: 0.1, curve: .easeOut))
        startAnimating()
    }

    override func focusDidChange(focused: Bool, animated: Bool) { setNeedsDisplay() }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary, sectionID != nil else { return false }
        pressed = true
        setNeedsDisplay()
        return true
    }

    override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard pressed else { return }
        pressed = false
        setNeedsDisplay()
        if inside { activate() }
    }

    override func activate() {
        guard let sectionID else { return }
        onToggle?(sectionID)
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [turn.advance(dt), hover.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        let palette = theme.palette
        if isFocused && (window?.isFocusVisible ?? false) {
            context.stroke(bounds, radius: metrics.radiusS, width: max(metrics.tv(3), 1.5), color: palette.accent)
        }
        let chevron = metrics.tv(22)
        let trailing = sectionID == nil ? 0 : chevron + metrics.tv(14)
        var countLayout: TextLayout?
        if isFolded, count > 0 {
            countLayout = TextLayout(count.formatted(), font: theme.type.caption2, maxLines: 1, scale: scale)
        }
        let countRoom = countLayout.map { $0.size.width + metrics.tv(12) } ?? 0
        let layout = TextLayout(title.uppercased(), font: theme.type.caption2, maxWidth: bounds.width - metrics.tv(16) - trailing - countRoom - metrics.tv(8),
                                maxLines: 1, scale: scale)
        let textY = ((bounds.height - layout.size.height) / 2 * scale).rounded() / scale + metrics.tv(4)
        let emphasis = max(hover.value, pressed ? 1 : 0)
        let titleColor = palette.labelSecondary.mixed(with: palette.label, amount: emphasis * 0.6)
        context.text(layout, at: Point(x: metrics.tv(16), y: textY), color: titleColor)
        guard sectionID != nil else { return }
        let chevronRect = Rect(x: bounds.width - metrics.tv(10) - chevron, y: textY + layout.size.height / 2 - chevron / 2, width: chevron, height: chevron)
        let chevronColor = palette.labelTertiary.mixed(with: palette.label, amount: emphasis * 0.7)
        if turn.value < 0.99 { context.symbol("chevron.down", in: chevronRect, color: chevronColor.multipliedAlpha(1 - turn.value)) }
        if turn.value > 0.01 { context.symbol("chevron.right", in: chevronRect, color: chevronColor.multipliedAlpha(turn.value)) }
        if let countLayout {
            let x = chevronRect.x - metrics.tv(12) - countLayout.size.width
            context.text(countLayout, at: Point(x: x, y: textY), color: palette.labelTertiary)
            if hasNews {
                let dot = metrics.tv(12)
                context.fill(Rect(x: x - dot - metrics.tv(8), y: textY + countLayout.size.height / 2 - dot / 2, width: dot, height: dot), radius: dot / 2,
                             color: palette.accent)
            }
        }
    }
}

/// One destination of the sidebar: its picture or symbol and title, a filled pill when selected, a lighter one under the
/// pointer.
@MainActor
final class SidebarRow: View {
    let item: SidebarView.Item
    var onPress: (() -> Void)?
    var isSelected = false { didSet { if isSelected != oldValue { setNeedsDisplay() } } }
    var isCollapsed = false { didSet { if isCollapsed != oldValue { setNeedsDisplay() } } }
    var badge: Int? { didSet { if badge != oldValue { setNeedsDisplay() } } }
    var status: SidebarView.Status? { didSet { if status != oldValue { setNeedsDisplay() } } }
    private var hover = Animated(0)
    private var pressed = false
    private lazy var art = ArtworkSlot(owner: self)

    init(item: SidebarView.Item) {
        self.item = item
        super.init()
    }

    /// The side of the row's symbol, which sets where its title starts.
    private var markSide: Float { Theme.current.metrics.tv(item.level > 0 ? 30 : 34) }

    /// The side of the row's picture: a little larger than the symbol it stands in for, as a system sidebar draws an
    /// app's own icon, and set on the symbol's centre so the title does not move when the picture arrives.
    private var artSide: Float { (markSide * 1.2).rounded() }

    override func didMoveToWindow() { loadArt() }

    override func layoutSubviews() { loadArt() }

    /// Asks the server for the row's picture once the row has a place, at the size it is drawn.
    private func loadArt() {
        guard let source = item.art, let window, frame.width > 0 else { return }
        let pixels = Int((artSide * window.scale).rounded(.up))
        art.show(source, pixelWidth: pixels, pixelHeight: pixels)
    }

    override var canBecomeFocused: Bool { true }
    override var accessibilityLabel: String? { item.title }
    override var accessibilityValue: String? { status?.line ?? badge.map { String($0) } }
    override var accessibilityRole: AccessibilityRole { .tab }
    override var accessibilityIsSelected: Bool? { isSelected }

    override func tooltip(at point: Point) -> String? {
        if isCollapsed {
            let named = [item.title, status?.line].compactMap { $0 }.joined(separator: " · ")
            return item.shortcut.map { "\(named) (\($0))" } ?? named
        }
        return item.shortcut.map { "\(item.title) (\($0))" }
    }

    override func pointerEntered() { animateHover() }
    override func pointerExited() {
        pressed = false
        animateHover()
    }

    private func animateHover() {
        hover.set(isHovered ? 1 : 0, animation: .timed(duration: 0.1, curve: .easeOut))
        startAnimating()
    }

    override func focusDidChange(focused: Bool, animated: Bool) { setNeedsDisplay() }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary else { return false }
        pressed = true
        setNeedsDisplay()
        return true
    }

    override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard pressed else { return }
        pressed = false
        setNeedsDisplay()
        if inside { onPress?() }
    }

    override func activate() { onPress?() }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let hovering = hover.advance(dt)
        let fading = art.advance(dt)
        setNeedsDisplay()
        return hovering || fading
    }

    override func draw(_ context: inout DrawContext) {
        let theme = Theme.current
        let metrics = theme.metrics
        let palette = theme.palette
        guard let scale = window?.scale else { return }
        let radius = metrics.radiusS
        let focusShown = isFocused && (window?.isFocusVisible ?? false)
        if isSelected {
            context.fill(bounds, radius: radius, color: palette.accent.withAlpha(0.22))
        } else if hover.value > 0.01 || pressed {
            context.fill(bounds, radius: radius, color: palette.label.withAlpha((pressed ? 0.14 : 0.08) * max(hover.value, pressed ? 1 : 0)))
        }
        if focusShown {
            context.stroke(bounds, radius: radius, width: max(metrics.tv(3), 1.5), color: palette.accent)
        }
        let isChild = item.level > 0
        let side = markSide
        let symbolX = isCollapsed ? (bounds.width - side) / 2 : metrics.tv(18) + metrics.tv(36) * Float(item.level) + (isChild ? metrics.tv(2) : 0)
        if let texture = art.texture {
            let picture = artSide
            let rect = Rect(x: symbolX - (picture - side) / 2, y: bounds.midY - picture / 2, width: picture, height: picture)
            context.image(texture, in: rect, radius: picture * 0.225, opacity: art.opacity)
        } else {
            context.symbol(item.symbol, in: Rect(x: symbolX, y: bounds.midY - side / 2, width: side, height: side),
                           color: item.tint ?? (isSelected ? palette.accentText : palette.label))
        }
        if let status { drawHealth(status.health, symbolX: symbolX, side: side, in: &context) }
        guard !isCollapsed else {
            if let badge, badge > 0 {
                let dot = metrics.tv(20)
                context.fill(Rect(x: symbolX + side - dot * 0.7, y: bounds.midY - side / 2 - dot * 0.3, width: dot, height: dot), radius: dot / 2,
                             color: palette.accent)
            }
            return
        }
        let badgeRoom = badgeWidth + (badge == nil ? 0 : metrics.tv(12))
        let x = symbolX + side + metrics.tv(20)
        let title = TextLayout(item.title, font: isSelected ? theme.type.cardTitle : (isChild ? theme.type.callout : theme.type.body), maxWidth: bounds.width - x - metrics.tv(12) - badgeRoom,
                               maxLines: 1, scale: scale)
        if let status {
            let line = TextLayout(status.line, font: theme.type.footnote, maxWidth: bounds.width - x - metrics.tv(12) - badgeRoom, maxLines: 1, scale: scale)
            let gap = metrics.tv(2)
            let top = ((bounds.height - title.size.height - gap - line.size.height) / 2 * scale).rounded() / scale
            context.text(title, at: Point(x: x, y: top), color: palette.label)
            context.text(line, at: Point(x: x, y: top + title.size.height + gap), color: status.health == .trouble ? palette.destructive : palette.labelSecondary)
        } else {
            context.text(title, at: Point(x: x, y: ((bounds.height - title.size.height) / 2 * scale).rounded() / scale), color: palette.label)
        }
        if let badge, badge > 0 {
            drawBadge(badge > 99 ? "99+" : String(badge), in: &context)
        }
    }

    /// The dot at the mark's lower corner, ringed in the canvas so it reads on the symbol: green while it answers, red while
    /// it does not, grey while it is being asked.
    private func drawHealth(_ health: SidebarView.Health, symbolX: Float, side: Float, in context: inout DrawContext) {
        let metrics = Theme.current.metrics
        let palette = Theme.current.palette
        let dot = metrics.tv(14)
        let ring = dot + metrics.tv(6)
        let center = Point(x: symbolX + side - dot * 0.3, y: bounds.midY + side / 2 - dot * 0.3)
        let color = switch health {
        case .asking: palette.labelTertiary
        case .good: palette.statusOK
        case .trouble: palette.destructive
        }
        context.fill(Rect(x: center.x - ring / 2, y: center.y - ring / 2, width: ring, height: ring), radius: ring / 2, color: palette.canvas)
        context.fill(Rect(x: center.x - dot / 2, y: center.y - dot / 2, width: dot, height: dot), radius: dot / 2, color: color)
    }

    private var badgeWidth: Float {
        guard let badge, badge > 0, let scale = window?.scale else { return 0 }
        let text = badge > 99 ? "99+" : String(badge)
        let layout = TextLayout(text, font: Theme.current.type.caption2, maxLines: 1, scale: scale)
        return max(Theme.current.metrics.tv(34), layout.size.width + Theme.current.metrics.tv(16))
    }

    private func drawBadge(_ text: String, in context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let metrics = Theme.current.metrics
        let palette = Theme.current.palette
        let layout = TextLayout(text, font: Theme.current.type.caption2, maxLines: 1, scale: scale)
        let height = metrics.tv(34)
        let width = max(height, layout.size.width + metrics.tv(16))
        let rect = Rect(x: bounds.maxX - width - metrics.tv(10), y: (bounds.height - height) / 2, width: width, height: height)
        context.fill(rect, radius: height / 2, color: palette.accent)
        context.text(layout, at: Point(x: rect.midX - layout.size.width / 2, y: rect.midY - layout.size.height / 2), color: palette.onAccent)
    }
}

/// Back or Forward at the sidebar's head: a round symbol button, dimmed while there is nowhere to go.
@MainActor
final class SidebarNavButton: View {
    let symbol: Symbol
    var onPress: (() -> Void)?
    var spokenTitle: String?
    var shortcut: String?
    var isEnabled = true { didSet { if isEnabled != oldValue { setNeedsDisplay() } } }
    private var pressed = false

    init(symbol: Symbol) {
        self.symbol = symbol
        super.init()
    }

    override var canBecomeFocused: Bool { false }
    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { isEnabled ? .pointer : .default }
    override var accessibilityLabel: String? { spokenTitle }

    override func tooltip(at point: Point) -> String? {
        guard let spokenTitle else { return nil }
        return shortcut.map { "\(spokenTitle) (\($0))" } ?? spokenTitle
    }

    override func pointerEntered() { setNeedsDisplay() }
    override func pointerExited() {
        pressed = false
        setNeedsDisplay()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary, isEnabled else { return false }
        pressed = true
        setNeedsDisplay()
        return true
    }

    override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard pressed else { return }
        pressed = false
        setNeedsDisplay()
        if inside { onPress?() }
    }

    override func draw(_ context: inout DrawContext) {
        let palette = Theme.current.palette
        if isEnabled && (isHovered || pressed) {
            context.fill(bounds, radius: bounds.height / 2, color: palette.label.withAlpha(pressed ? 0.16 : 0.09))
        }
        let inset = bounds.width * 0.3
        context.symbol(symbol, in: bounds.insetBy(inset, inset), color: isEnabled ? palette.label : palette.label.withAlpha(0.28))
    }
}
