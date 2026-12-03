import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// The watch room of one web player: the bar over the picture with the panels as tabs, the sheet one of them opens, and
/// what every panel reads. The picture keeps the whole window; only the chrome moves aside.
@MainActor
final class WebWatchRoom {
    var layout: WebWatchLayout
    let panels: WebWatchPanels
    let toolbar: WebWatchToolbar
    let modal = WebWatchModal()
    var openPanel: WebWatchLayout.Panel?
    var customize: WebWatchCustomizeSheet?

    init(layout: WebWatchLayout) {
        self.layout = layout
        panels = WebWatchPanels()
        toolbar = WebWatchToolbar(layout: layout)
    }
}

/// The player's watch room for a web video: setting it up, keeping it in step with what plays, opening and closing its
/// panel sheets, and the menus that arrange the bar.
extension PlayerScreen {
    /// Gives a web player its watch bar and panel sheet.
    func setUpWatchRoom() {
        guard web != nil, watchRoom == nil else { return }
        let room = WebWatchRoom(layout: WebSettings.watchLayout)
        watchRoom = room
        room.panels.onSeek = { [weak self] seconds in self?.watchSeek(seconds) }
        room.panels.onPlay = { [weak self] entry in self?.playWatchEntry(entry) }
        room.panels.onFollow = { [weak self] in self?.toggleWatchFollow() }
        room.panels.onOpenChannel = { [weak self] in self?.openWatchChannel() }
        room.panels.onSizeChange = { [weak self] in self?.watchRoom?.modal.relayout() }
        room.panels.onChange = { [weak self] in self?.refreshOpenWatchPanel() }
        room.toolbar.onSelectPanel = { [weak self] panel in self?.toggleWatchPanel(panel) }
        room.toolbar.onPanelMenu = { [weak self] panel, anchor in self?.presentWatchTabMenu(panel, at: anchor) }
        room.toolbar.onFollow = { [weak self] in self?.toggleWatchFollow() }
        room.toolbar.onSave = { [weak self] in self?.toggleWatchSaved() }
        room.toolbar.onMore = { [weak self] anchor in self?.presentWatchMenu(at: anchor) }
        room.toolbar.onEscape = { [weak self] in
            guard let self else { return }
            window?.focus.focus(self, animated: true)
        }
        room.modal.onClose = { [weak self] in self?.closeWatchPanel(animated: true) }
        room.modal.onResize = { [weak self] point in self?.resizeWatchPanel(to: point.x) }
        room.modal.onResizeEnd = { [weak self] in self?.saveWatchLayout() }
        room.modal.isHidden = true
        room.toolbar.isHidden = true
        addSubview(room.modal)
        addSubview(room.toolbar)
        updateWatchRoom()
    }

    /// Keeps the bar showing what plays now: the video, its channel, whether it is followed or saved, and the queue.
    func updateWatchRoom() {
        guard let room = watchRoom, let web else { return }
        let entry = web.video.map(WebEntry.init) ?? web.playback.entry
        let library = WebService.shared.library
        let following = entry.channelID.map { library.isSubscribed(to: $0) } ?? false
        let avatar = entry.channelID.flatMap { id in library.subscriptions.first { $0.id == id }?.avatar }
        room.panels.show(entry, video: web.video, queue: web.playback.queue, isFollowing: following, avatar: avatar, preloads: room.layout.isShown)
        room.toolbar.show(entry, video: web.video)
        room.toolbar.setLayout(room.layout)
        room.toolbar.setFollowing(following, saved: library.isSavedForLater(entry.id))
        setNeedsLayout()
    }

    /// The playhead reaching the panels, four times a second, for the transcript to follow.
    func updateWatchPlayhead() {
        guard let room = watchRoom, !isMini else { return }
        room.panels.update(position: playhead)
    }

    // MARK: The panel sheets

    func toggleWatchPanel(_ panel: WebWatchLayout.Panel) {
        guard let room = watchRoom else { return }
        if room.openPanel == panel {
            closeWatchPanel(animated: true)
        } else {
            openWatchPanel(panel)
        }
    }

    func openWatchPanel(_ panel: WebWatchLayout.Panel) {
        guard let room = watchRoom, showsWatchBar, room.layout.isShown(panel) else { return }
        viewerActed()
        room.openPanel = panel
        room.toolbar.openPanel = panel
        room.modal.side = room.layout.side
        room.modal.width = room.layout.width
        room.modal.show(panel, title: WebWatchCopy.title(of: panel), detail: room.panels.detail(for: panel),
                        content: room.panels.view(for: panel))
        MidgarLog.notice("Watch panel \(panel.rawValue) opens over a picture \(videoView?.frame ?? .zero) in a window \(bounds)", category: .playback)
        setNeedsLayout()
        showChrome(autoHide: true)
        window?.focus.focus(room.modal, animated: true)
    }

    func closeWatchPanel(animated: Bool) {
        guard let room = watchRoom, room.openPanel != nil else { return }
        let hadFocus = room.modal.containsFocus
        room.openPanel = nil
        room.toolbar.openPanel = nil
        room.modal.hide(animated: animated)
        if hadFocus { window?.focus.focus(self, animated: false) }
        setNeedsLayout()
    }

    /// What the open sheet's header says under its name, after a panel read something new.
    func refreshOpenWatchPanel() {
        guard let room = watchRoom, let panel = room.openPanel else { return }
        room.modal.update(detail: room.panels.detail(for: panel))
        room.modal.relayout()
    }

    // MARK: Keys and menus

    /// The watch room's keys: R shows or hides the bar, Shift+R opens the sheet that arranges it, and Tab reaches the bar
    /// from the picture.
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
        if event.key == .tab, window?.focusedView === self, showsWatchBar {
            window?.focus.focus(room.toolbar, animated: true)
            return true
        }
        return false
    }

    func setWatchShown(_ shown: Bool) {
        guard let room = watchRoom else { return }
        if !shown { closeWatchPanel(animated: false) }
        room.layout.isShown = shown
        applyWatchLayout(room.layout)
        if shown {
            room.panels.preloadComments()
            showChrome(autoHide: true)
        }
        if !shown, room.toolbar.containsFocus || room.modal.containsFocus { window?.focus.focus(self, animated: false) }
        setNeedsLayout()
    }

    func toggleWatchShown() {
        guard let room = watchRoom else { return }
        setWatchShown(!room.layout.isShown)
    }

    func applyWatchLayout(_ layout: WebWatchLayout) {
        guard let room = watchRoom else { return }
        room.layout = layout
        room.toolbar.setLayout(layout)
        room.modal.side = layout.side
        room.modal.width = layout.width
        WebSettings.watchLayout = layout
        if let open = room.openPanel, !layout.isShown || !layout.isShown(open) { closeWatchPanel(animated: true) }
        setNeedsLayout()
    }

    func saveWatchLayout() {
        guard let room = watchRoom else { return }
        WebSettings.watchLayout = room.layout
    }

    /// Widens or narrows a panel's sheet to where the pointer dragged its grip.
    func resizeWatchPanel(to x: Float) {
        guard let room = watchRoom, room.openPanel != nil else { return }
        let margin = Theme.current.metrics.tv(40)
        let width = room.layout.side == .right ? bounds.maxX - margin - x : x - margin
        room.layout.setWidth(width)
        room.modal.width = room.layout.width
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

    /// What a tab's right click offers: its place on the bar, or the sheet that arranges every panel.
    func presentWatchTabMenu(_ panel: WebWatchLayout.Panel, at anchor: Rect) {
        guard let window, let room = watchRoom else { return }
        let index = room.layout.panels.firstIndex { $0.panel == panel } ?? 0
        var entries: [ContextMenuView.Entry] = []
        entries.append(.action(ContextMenuView.Action(String(localized: "Move Up", comment: "Button that moves a panel up the bar"), symbol: "arrow.up",
                                                      isEnabled: index > 0) { [weak self] in
            guard let self, let room = self.watchRoom else { return }
            room.layout.move(panel, by: -1)
            self.applyWatchLayout(room.layout)
        }))
        entries.append(.action(ContextMenuView.Action(String(localized: "Move Down", comment: "Button that moves a panel down the bar"), symbol: "arrow.down",
                                                      isEnabled: index < room.layout.panels.count - 1) { [weak self] in
            guard let self, let room = self.watchRoom else { return }
            room.layout.move(panel, by: 1)
            self.applyWatchLayout(room.layout)
        }))
        entries.append(.separator)
        entries.append(.action(ContextMenuView.Action(WebWatchCopy.hidePanel, symbol: "eye.slash") { [weak self] in
            guard let self, let room = self.watchRoom else { return }
            room.layout.setShown(false, for: panel)
            self.applyWatchLayout(room.layout)
        }))
        entries.append(.separator)
        entries.append(.action(ContextMenuView.Action(WebWatchCopy.customizeRow, symbol: "slider.horizontal.3") { [weak self] in
            self?.presentWatchCustomize()
        }))
        let menu = ContextMenuView(anchor: anchor, highlightingFirstRow: true) { entries }
        menu.onDismiss = { [weak self] in self?.showChrome(autoHide: true) }
        menu.present(in: window)
        showChrome(autoHide: false)
        holdChrome()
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

    // MARK: The bar's More menu

    /// The bar's More menu: what can be done with the video without leaving it, and the way to arrange the bar.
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

    /// The Panels submenu: the bar on or off, the sheet, every panel, and the sheet's side.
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
}
