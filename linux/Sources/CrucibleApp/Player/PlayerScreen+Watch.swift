import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// The watch room of one web player: the panels beside the picture, the title and actions under it, and the handle that
/// widens or narrows the rail.
@MainActor
final class WebWatchRoom {
    var layout: WebWatchLayout
    let rail: WebWatchRail
    let head = WebWatchHead()
    let edge = WebWatchEdge()
    /// The button over the picture that brings the rail back once it is hidden.
    let reveal = WebWatchHeadButton(symbol: "sidebar.left", name: WebWatchCopy.show)
    var customize: WebWatchCustomizeSheet?

    init(layout: WebWatchLayout) {
        self.layout = layout
        rail = WebWatchRail(layout: layout)
    }
}

/// The grip between the picture and the rail: a drag widens or narrows the rail, and the width is kept.
@MainActor
final class WebWatchEdge: View {
    var onDrag: ((Point) -> Void)?
    var onRelease: (() -> Void)?
    private var dragging = false
    private var hover = Animated(0)

    override var isPointerInteractive: Bool { true }
    override var cursor: Cursor { .default }

    override func pointerEntered() {
        hover.set(1, animation: .fade)
        startAnimating()
    }

    override func pointerExited() {
        hover.set(0, animation: .fade)
        startAnimating()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary else { return false }
        dragging = true
        return true
    }

    override func pointerDragged(to point: Point) {
        guard dragging else { return }
        onDrag?(transformToWindow.apply(point))
    }

    override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        guard dragging else { return }
        dragging = false
        onRelease?()
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = hover.advance(dt)
        setNeedsDisplay()
        return moving
    }

    override func draw(_ context: inout DrawContext) {
        guard hover.value > 0.01 else { return }
        let width: Float = 2
        let bar = Rect(x: (bounds.width - width) / 2, y: bounds.height * 0.5 - bounds.height * 0.12, width: width, height: bounds.height * 0.24)
        context.fill(bar, radius: width / 2, color: Theme.current.palette.label.withAlpha(0.35 * hover.value))
    }
}

/// The player's watch room for a web video: setting it up, keeping it in step with what plays, and the menus that arrange
/// its panels.
extension PlayerScreen {
    /// Gives a web player its watch room, once it knows it is playing from the web.
    func setUpWatchRoom() {
        guard web != nil, watchRoom == nil else { return }
        let room = WebWatchRoom(layout: WebSettings.watchLayout)
        watchRoom = room
        room.rail.onSeek = { [weak self] seconds in self?.watchSeek(seconds) }
        room.rail.onPlay = { [weak self] entry in self?.playWatchEntry(entry) }
        room.rail.onTogglePanel = { [weak self] panel in self?.toggleWatchPanel(panel) }
        room.rail.onPanelMenu = { [weak self] panel, anchor in self?.presentWatchPanelMenu(panel, at: anchor) }
        room.rail.onFollow = { [weak self] in self?.toggleWatchFollow() }
        room.rail.onOpenChannel = { [weak self] in self?.openWatchChannel() }
        room.rail.onCustomize = { [weak self] in self?.presentWatchCustomize() }
        room.rail.onEscape = { [weak self] in
            guard let self else { return }
            self.window?.focus.focus(self, animated: true)
        }
        room.head.onFollow = { [weak self] in self?.toggleWatchFollow() }
        room.head.onSave = { [weak self] in self?.toggleWatchSaved() }
        room.head.onMore = { [weak self] anchor in self?.presentWatchMenu(at: anchor) }
        room.head.onHidePanels = { [weak self] in self?.setWatchShown(false) }
        room.edge.onDrag = { [weak self] point in self?.resizeWatchRail(to: point.x) }
        room.edge.onRelease = { [weak self] in self?.saveWatchLayout() }
        room.reveal.onPress = { [weak self] in self?.setWatchShown(true) }
        room.rail.isHidden = true
        room.head.isHidden = true
        room.edge.isHidden = true
        room.reveal.isHidden = true
        addSubview(room.rail)
        addSubview(room.head)
        addSubview(room.edge)
        addSubview(room.reveal)
        updateWatchRoom()
    }

    /// Keeps the room showing what plays now: the video, its channel, whether it is followed or saved, and the queue.
    func updateWatchRoom() {
        guard let room = watchRoom, let web else { return }
        let entry = web.video.map(WebEntry.init) ?? web.playback.entry
        let library = WebService.shared.library
        let following = entry.channelID.map { library.isSubscribed(to: $0) } ?? false
        let avatar = entry.channelID.flatMap { id in library.subscriptions.first { $0.id == id }?.avatar }
        room.rail.show(entry, video: web.video, queue: web.playback.queue, isFollowing: following, avatar: avatar)
        room.head.entry = entry
        room.head.video = web.video
        room.head.isFollowing = following
        room.head.isSaved = library.isSavedForLater(entry.id)
        setNeedsLayout()
    }

    /// The playhead reaching the room, four times a second, for the transcript to follow.
    func updateWatchPlayhead() {
        guard let room = watchRoom, showsWatchRoom else { return }
        room.rail.update(position: playhead)
    }

    // MARK: What the panels do

    func watchSeek(_ seconds: Double) {
        viewerActed()
        seek(to: seconds)
        showChrome(autoHide: true)
    }

    /// Plays a video the Up Next panel offers, carrying the rest of the queue when it is one of the queue's.
    func playWatchEntry(_ entry: WebEntry) {
        guard let web else { return }
        let queue = web.playback.queue
        let rest = queue.firstIndex(where: { $0.id == entry.id }).map { Array(queue.dropFirst($0 + 1)) } ?? []
        playWatch(WebPlayback(entry: entry, queue: rest, localPath: WebService.shared.library.download(of: entry.id)?.path))
    }

    private func playWatch(_ playback: WebPlayback) {
        guard let hand = onPlayWeb else { return }
        let next = run.advancing(byViewer: true, languages: nil, sleepTimer: sleepTimer)
        onClose = nil
        close()
        hand(playback, next)
    }

    func toggleWatchPanel(_ panel: WebWatchLayout.Panel) {
        guard let room = watchRoom else { return }
        let keepsFocus = room.rail.containsFocus
        room.layout.toggleExpanded(panel)
        applyWatchLayout(room.layout, focus: keepsFocus ? panel : nil)
    }

    func toggleWatchFollow() {
        guard let web else { return }
        let entry = web.video.map(WebEntry.init) ?? web.playback.entry
        guard let channelID = entry.channelID else { return }
        let library = WebService.shared.library
        if library.isSubscribed(to: channelID) {
            library.unsubscribe(from: channelID)
        } else {
            library.subscribe(to: WebChannel(id: channelID, title: entry.channel ?? channelID, url: entry.channelURL))
        }
        updateWatchRoom()
    }

    func toggleWatchSaved() {
        guard let web else { return }
        let entry = web.video.map(WebEntry.init) ?? web.playback.entry
        let library = WebService.shared.library
        if library.isSavedForLater(entry.id) {
            library.removeFromWatchLater(entry.id)
        } else {
            library.saveForLater(entry)
        }
        updateWatchRoom()
    }

    func openWatchChannel() {
        guard let web else { return }
        let entry = web.video.map(WebEntry.init) ?? web.playback.entry
        guard let address = entry.channelURL ?? entry.channelID.map({ "https://www.youtube.com/channel/\($0)" }) else { return }
        let root = rootView
        close()
        root?.push(WebChannelScreen(address: address, title: entry.channel ?? ""))
    }

    func openWatchDetails() {
        guard let web else { return }
        let entry = web.video.map(WebEntry.init) ?? web.playback.entry
        let root = rootView
        close()
        root?.push(WebVideoScreen(entry: entry))
    }

    // MARK: The room's own layout

    func setWatchShown(_ shown: Bool) {
        guard let room = watchRoom else { return }
        if shown, !watchRoomFits {
            say(WebWatchCopy.tooNarrow, symbol: "sidebar.left")
            return
        }
        room.layout.isShown = shown
        applyWatchLayout(room.layout)
        window?.focus.focus(shown ? room.rail : self, animated: shown)
    }

    /// Whether the keyboard is somewhere in the watch room, which the player takes back when the room goes away.
    var watchRoomContainsFocus: Bool {
        guard let room = watchRoom, let focused = window?.focusedView else { return false }
        return focused === room.rail || focused.isDescendant(of: room.rail) || focused === room.head || focused.isDescendant(of: room.head)
            || focused === room.edge
    }

    func toggleWatchShown() {
        guard let room = watchRoom else { return }
        setWatchShown(!room.layout.isShown)
    }

    func applyWatchLayout(_ layout: WebWatchLayout, focus: WebWatchLayout.Panel? = nil) {
        guard let room = watchRoom else { return }
        room.layout = layout
        room.rail.setLayout(layout)
        WebSettings.watchLayout = layout
        setNeedsLayout()
        if let focus, let header = room.rail.header(for: focus) {
            window?.focus.focus(header, animated: false)
        }
    }

    func saveWatchLayout() {
        guard let room = watchRoom else { return }
        WebSettings.watchLayout = room.layout
    }

    /// Widens or narrows the rail to where the pointer dragged its edge.
    func resizeWatchRail(to x: Float) {
        guard let room = watchRoom else { return }
        let gap = Theme.current.metrics.tv(40)
        let width = room.layout.side == .right ? bounds.maxX - gap - x : x - gap
        room.layout.setWidth(width)
        room.rail.setLayout(room.layout)
        setNeedsLayout()
    }

    func presentWatchCustomize() {
        guard let room = watchRoom, room.customize == nil, window != nil else { return }
        let sheet = WebWatchCustomizeSheet(layout: room.layout)
        sheet.onChange = { [weak self] layout in self?.applyWatchLayout(layout) }
        sheet.onDismiss = { [weak self] in self?.watchRoom?.customize = nil }
        room.customize = sheet
        DispatchQueue.main.async { [weak self, weak sheet] in
            guard let self, let sheet, let window = self.window else { return }
            sheet.present(in: window)
        }
    }

    // MARK: Keys and menus

    /// The watch room's keys: R shows or hides the panels, Tab reaches them from the picture, and Escape on them comes
    /// back to the picture.
    func watchKey(_ event: KeyEvent) -> Bool {
        guard let room = watchRoom, !isMini else { return false }
        let plain = event.modifiers.subtracting(.shift).isEmpty
        if event.key == Key.character("R") || (event.modifiers == .shift && event.key == Key.character("r")) {
            presentWatchCustomize()
            return true
        }
        if plain, event.key == Key.character("r") {
            toggleWatchShown()
            return true
        }
        if event.key == .tab, window?.focusedView === self, showsWatchRoom {
            window?.focus.focus(room.rail, animated: true)
            return true
        }
        return false
    }

    /// The head's More menu: what can be done with the video without leaving it, and the way to arrange the room.
    func presentWatchMenu(at anchor: Rect) {
        guard let window, let web else { return }
        let entry = web.video.map(WebEntry.init) ?? web.playback.entry
        let library = WebService.shared.library
        let saved = library.isSavedForLater(entry.id)
        var entries: [ContextMenuView.Entry] = []
        entries.append(.action(ContextMenuView.Action(saved ? String(localized: "Remove from Watch Later", comment: "Web video menu") : WebCopy.watchLater,
                                                      symbol: saved ? "minus.circle" : "clock", keepsOpen: true) { [weak self] in self?.toggleWatchSaved() }))
        if WebDownloads.shared.isRunning(entry.id) {
            entries.append(.action(ContextMenuView.Action(WebDownloads.cancelTitle, symbol: "xmark.circle") { WebDownloads.shared.cancel(entry.id) }))
        } else if library.download(of: entry.id) != nil {
            entries.append(.action(ContextMenuView.Action(WebDownloads.deleteTitle, symbol: "trash") { [weak self] in
                WebDownloads.shared.delete(entry.id)
                self?.updateWatchRoom()
            }))
        } else if !entry.isLive, !entry.isUpcoming {
            entries.append(.action(ContextMenuView.Action(WebDownloads.downloadTitle, symbol: "arrow.down.circle") { [weak self] in
                guard let self, let window = self.window else { return }
                WebDownloads.shared.start(entry, in: window)
            }))
        }
        if let channelID = entry.channelID {
            let follows = library.isSubscribed(to: channelID)
            entries.append(.action(ContextMenuView.Action(follows ? String(localized: "Unfollow \(entry.channel ?? "")", comment: "Web video menu: stop following the video's channel")
                                                                   : String(localized: "Follow \(entry.channel ?? "")", comment: "Web video menu: follow the video's channel"),
                                                          symbol: follows ? "xmark.circle" : "person.badge.plus") { [weak self] in self?.toggleWatchFollow() }))
        }
        if entry.channelURL != nil || entry.channelID != nil {
            entries.append(.action(ContextMenuView.Action(String(localized: "Go to Channel", comment: "Web video menu"), symbol: "person.crop.circle") { [weak self] in
                self?.openWatchChannel()
            }))
        }
        entries.append(.action(ContextMenuView.Action(String(localized: "View Details", comment: "Web video menu"), symbol: "info.circle") { [weak self] in
            self?.openWatchDetails()
        }))
        entries.append(.separator)
        entries.append(.action(ContextMenuView.Action(String(localized: "Copy Link", comment: "Web video menu"), symbol: "link") {
            window.copy(entry.url)
        }))
        entries.append(.action(ContextMenuView.Action(String(localized: "Open in Browser", comment: "Web video menu"), symbol: "globe") {
            if let url = URL(string: entry.url) { Browser.open(url) }
        }))
        entries.append(.separator)
        entries.append(.submenu(WebWatchCopy.title, symbol: "sidebar.left") { [weak self] in self?.watchRoomEntries() ?? [] })
        let menu = ContextMenuView(anchor: anchor, highlightingFirstRow: false) { entries }
        menu.onDismiss = { [weak self] in self?.showChrome(autoHide: true) }
        menu.present(in: window)
        showChrome(autoHide: false)
        holdChrome()
    }

    /// The Panels submenu: the rail on or off, the sheet, every panel, and the rail's side and width.
    func watchRoomEntries() -> [ContextMenuView.Entry] {
        guard let room = watchRoom else { return [] }
        var entries: [ContextMenuView.Entry] = []
        entries.append(.action(ContextMenuView.Action(room.layout.isShown ? WebWatchCopy.hide : WebWatchCopy.show, symbol: "sidebar.left",
                                                      isChecked: room.layout.isShown, keepsOpen: true) { [weak self] in self?.toggleWatchShown() }))
        entries.append(.action(ContextMenuView.Action(WebWatchCopy.customizeRow, symbol: "slider.horizontal.3") { [weak self] in
            self?.presentWatchCustomize()
        }))
        entries.append(.separator)
        for placement in room.layout.panels {
            entries.append(.action(ContextMenuView.Action(WebWatchCopy.title(of: placement.panel), symbol: WebWatchCopy.symbol(of: placement.panel),
                                                          isChecked: placement.isShown, keepsOpen: true) { [weak self] in
                guard let self, let room = self.watchRoom else { return }
                room.layout.setShown(!placement.isShown, for: placement.panel)
                self.applyWatchLayout(room.layout)
            }))
        }
        entries.append(.separator)
        entries.append(.action(ContextMenuView.Action(WebWatchCopy.left, isChecked: room.layout.side == .left, keepsOpen: true) { [weak self] in
            guard let self, let room = self.watchRoom else { return }
            room.layout.side = .left
            self.applyWatchLayout(room.layout)
        }))
        entries.append(.action(ContextMenuView.Action(WebWatchCopy.right, isChecked: room.layout.side == .right, keepsOpen: true) { [weak self] in
            guard let self, let room = self.watchRoom else { return }
            room.layout.side = .right
            self.applyWatchLayout(room.layout)
        }))
        entries.append(.action(ContextMenuView.Action(String(localized: "Restore Defaults", comment: "Button that puts a setting back the way it started"),
                                                      symbol: "arrow.counterclockwise") { [weak self] in
            guard let self else { return }
            let standard = WebWatchLayout.standard(desk: Theme.current.density == .desk)
            self.applyWatchLayout(standard)
        }))
        return entries
    }

    /// One panel's own menu: open or close it, move it, hide it, or open the sheet.
    func presentWatchPanelMenu(_ panel: WebWatchLayout.Panel, at anchor: Rect) {
        guard let window, let room = watchRoom else { return }
        let index = room.layout.panels.firstIndex { $0.panel == panel } ?? 0
        var entries: [ContextMenuView.Entry] = []
        entries.append(.action(ContextMenuView.Action(room.layout.isExpanded(panel) ? String(localized: "Collapse", comment: "Menu row: close a panel to its header")
                                                                                    : String(localized: "Expand", comment: "Menu row: open a panel"),
                                                      symbol: room.layout.isExpanded(panel) ? "chevron.up" : "chevron.down", keepsOpen: true) { [weak self] in
            self?.toggleWatchPanel(panel)
        }))
        entries.append(.action(ContextMenuView.Action(String(localized: "Move Up", comment: "Button that moves a panel up in the rail"), symbol: "arrow.up",
                                                      isEnabled: index > 0) { [weak self] in
            guard let self, let room = self.watchRoom else { return }
            room.layout.move(panel, by: -1)
            self.applyWatchLayout(room.layout, focus: panel)
        }))
        entries.append(.action(ContextMenuView.Action(String(localized: "Move Down", comment: "Button that moves a panel down in the rail"), symbol: "arrow.down",
                                                      isEnabled: index < room.layout.panels.count - 1) { [weak self] in
            guard let self, let room = self.watchRoom else { return }
            room.layout.move(panel, by: 1)
            self.applyWatchLayout(room.layout, focus: panel)
        }))
        entries.append(.separator)
        entries.append(.action(ContextMenuView.Action(WebWatchCopy.hidePanel, symbol: "eye.slash", isDestructive: false) { [weak self] in
            guard let self, let room = self.watchRoom else { return }
            room.layout.setShown(false, for: panel)
            self.applyWatchLayout(room.layout)
        }))
        entries.append(.separator)
        entries.append(.action(ContextMenuView.Action(WebWatchCopy.customizeRow, symbol: "slider.horizontal.3") { [weak self] in
            self?.presentWatchCustomize()
        }))
        entries.append(.action(ContextMenuView.Action(WebWatchCopy.hide, symbol: "sidebar.left") { [weak self] in self?.setWatchShown(false) }))
        let menu = ContextMenuView(anchor: anchor, highlightingFirstRow: true) { entries }
        menu.onDismiss = { [weak self] in self?.showChrome(autoHide: true) }
        menu.present(in: window)
        showChrome(autoHide: false)
        holdChrome()
    }
}
