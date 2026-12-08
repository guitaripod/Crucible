import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// The watch room of one web player: the bar over the picture with the panels as tabs, the sheet holding the panels open
/// together, what every panel reads, and the account's rating of the video. The picture keeps the window unless a live
/// chat is docked; the bar and the sheet keep the picture's stage.
@MainActor
final class WebWatchRoom {
    var layout: WebWatchLayout
    let panels: WebWatchPanels
    let toolbar: WebWatchToolbar
    let modal = WebWatchModal()
    let rating = WebWatchRating()
    var customize: WebWatchCustomizeSheet?

    /// Whether the sheet stands over the picture with at least one panel in it.
    var hasOpenPanels: Bool { !modal.panels.isEmpty }

    init(layout: WebWatchLayout) {
        self.layout = layout
        panels = WebWatchPanels()
        toolbar = WebWatchToolbar(layout: layout)
    }
}

/// The player's watch room for a web video: setting it up, keeping it in step with what plays, opening and closing its
/// panels (several at once, kept in the saved layout so they come back with the bar, the window or the next video), the
/// rating, and the menus that arrange the bar.
extension PlayerScreen {
    /// Gives a web player its watch bar and panel sheet.
    func setUpWatchRoom() {
        guard web != nil, watchRoom == nil else { return }
        let room = WebWatchRoom(layout: WebSettings.watchLayout)
        watchRoom = room
        room.panels.onSeek = { [weak self] seconds in self?.watchSeek(seconds) }
        room.panels.onPlay = { [weak self] entry in self?.playWatchEntry(entry) }
        room.panels.onUpNextMenu = { [weak self] entry, queued, anchor in self?.presentUpNextMenu(for: entry, queued: queued, at: anchor) }
        room.panels.onFollow = { [weak self] in self?.toggleWatchFollow() }
        room.panels.onOpenChannel = { [weak self] in self?.openWatchChannel() }
        room.panels.onSizeChange = { [weak self] in self?.watchRoom?.modal.relayout() }
        room.panels.onChange = { [weak self] in self?.refreshOpenWatchPanel() }
        room.toolbar.onSelectPanel = { [weak self] panel in self?.toggleWatchPanel(panel) }
        room.toolbar.onPanelMenu = { [weak self] panel, anchor in self?.presentWatchTabMenu(panel, at: anchor) }
        room.toolbar.onFollow = { [weak self] in self?.toggleWatchFollow() }
        room.toolbar.onSave = { [weak self] in self?.toggleWatchSaved() }
        room.toolbar.onMore = { [weak self] anchor in self?.presentWatchMenu(at: anchor) }
        room.toolbar.onRate = { [weak self] rating in
            self?.viewerActed()
            self?.watchRoom?.rating.press(rating)
        }
        room.rating.onChange = { [weak self] in self?.refreshWatchRating() }
        room.rating.onMessage = { [weak self] message in self?.say(message, symbol: "hand.thumbsup") }
        room.panels.onMessage = { [weak self] message in self?.say(message, symbol: "bubble.left") }
        room.panels.onConfirmDeleteComment = { [weak self] comment in self?.confirmDeleteComment(comment) }
        room.toolbar.onEscape = { [weak self] in
            guard let self else { return }
            window?.focus.focus(self, animated: true)
        }
        room.modal.onClose = { [weak self] panel in self?.closeWatchPanel(panel) }
        room.modal.onResize = { [weak self] point in self?.resizeWatchPanel(to: point.x) }
        room.modal.onResizeEnd = { [weak self] in self?.saveWatchLayout() }
        room.modal.onDivide = { [weak self] index, delta in self?.divideWatchPanels(below: index, by: delta) }
        room.modal.onDivideEnd = { [weak self] in self?.saveWatchLayout() }
        room.modal.isHidden = true
        room.toolbar.isHidden = true
        addSubview(room.modal)
        addSubview(room.toolbar)
        updateWatchRoom()
        syncWatchSheet(animated: false)
    }

    /// Keeps the bar showing what plays now: the video, its channel, whether it is followed or saved, and the queue.
    func updateWatchRoom() {
        guard let room = watchRoom, let web else { return }
        let entry = web.video.map(WebEntry.init) ?? web.playback.entry
        let library = WebService.shared.library
        let following = entry.channelID.map { library.isSubscribed(to: $0) } ?? false
        let avatar = entry.channelID.flatMap { id in library.subscriptions.first { $0.id == id }?.avatar }
        room.panels.show(entry, video: web.video, isFollowing: following, avatar: avatar, preloads: room.layout.isShown)
        room.toolbar.show(entry, video: web.video)
        room.toolbar.setLayout(room.layout)
        room.toolbar.setFollowing(following, saved: library.isSavedForLater(entry.id))
        room.rating.show(entry, likes: web.video?.likeCount)
        setNeedsLayout()
    }

    func refreshWatchRating() {
        guard let room = watchRoom else { return }
        room.toolbar.setRating(room.rating.rating, votes: room.rating.votes, available: room.rating.videoID != nil)
    }

    /// The playhead reaching the panels, four times a second, for the transcript to follow.
    func updateWatchPlayhead() {
        guard let room = watchRoom, !isMini else { return }
        room.panels.update(position: playhead)
    }

    // MARK: The panels

    /// A tab's press: opens its panel beside those already open, or closes it.
    func toggleWatchPanel(_ panel: WebWatchLayout.Panel) {
        guard let room = watchRoom else { return }
        let opening = !room.layout.isOpen(panel)
        room.layout.toggleOpen(panel)
        saveWatchLayout()
        syncWatchSheet(focusing: opening ? panel : nil)
    }

    func openWatchPanel(_ panel: WebWatchLayout.Panel) {
        guard let room = watchRoom, room.layout.isShown(panel) else { return }
        room.layout.setOpen(true, for: panel)
        saveWatchLayout()
        syncWatchSheet(focusing: panel)
    }

    func closeWatchPanel(_ panel: WebWatchLayout.Panel) {
        guard let room = watchRoom, room.layout.isOpen(panel) else { return }
        room.layout.setOpen(false, for: panel)
        saveWatchLayout()
        syncWatchSheet()
    }

    /// Closes every panel but `panel`, which stays open or opens.
    func openWatchPanelAlone(_ panel: WebWatchLayout.Panel) {
        guard let room = watchRoom, room.layout.isShown(panel) else { return }
        for other in room.layout.openPanels where other != panel { room.layout.setOpen(false, for: other) }
        room.layout.setOpen(true, for: panel)
        saveWatchLayout()
        syncWatchSheet(focusing: panel)
    }

    /// Puts the sheet in step with the layout: the open panels while the bar is the player's to show, else none, and the
    /// tabs lit to match. The panels stay open in the layout while the sheet is away. `focusing` is a panel the viewer just
    /// opened, which brings the chrome up and the keyboard into the sheet.
    func syncWatchSheet(animated: Bool = true, focusing: WebWatchLayout.Panel? = nil) {
        guard let room = watchRoom else { return }
        let open = showsWatchBar ? room.layout.openPanes : []
        room.toolbar.openPanels = Set(open.map(\.panel))
        if open.isEmpty {
            let hadFocus = room.modal.containsFocus
            room.modal.hide(animated: animated)
            if hadFocus { window?.focus.focus(self, animated: false) }
            setNeedsLayout()
            return
        }
        room.modal.side = room.layout.side
        room.modal.width = room.layout.width
        room.modal.show(open.map { pane in
            WebWatchModal.Content(panel: pane.panel, title: WebWatchCopy.title(of: pane.panel), detail: room.panels.detail(for: pane.panel),
                                  view: room.panels.view(for: pane.panel), share: pane.share)
        })
        setNeedsLayout()
        guard let focusing else { return }
        viewerActed()
        MidgarLog.notice("Watch panel \(focusing.rawValue) opens beside \(open.count - 1) more in a window \(bounds)", category: .playback)
        showChrome(autoHide: true)
        window?.focus.focus(room.modal, animated: true)
    }

    /// What the open panes' headers say under their names, after a panel read something new.
    func refreshOpenWatchPanel() {
        guard let room = watchRoom else { return }
        for panel in room.modal.panels { room.modal.update(detail: room.panels.detail(for: panel), for: panel) }
        room.modal.relayout()
    }

    /// Moves the divider under the pane at `index`, sharing the sheet's height out anew.
    func divideWatchPanels(below index: Int, by delta: Float) {
        guard let room = watchRoom else { return }
        room.layout.moveDivider(below: index, by: delta)
        syncWatchSheet()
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
        syncWatchSheet()
    }

    func saveWatchLayout() {
        guard let room = watchRoom else { return }
        WebSettings.watchLayout = room.layout
    }

    /// Widens or narrows a panel's sheet to where the pointer dragged its grip, within the picture's stage.
    func resizeWatchPanel(to x: Float) {
        guard let room = watchRoom, room.hasOpenPanels else { return }
        let margin = Theme.current.metrics.tv(40)
        let width = room.layout.side == .right ? pictureStage.maxX - margin - x : x - pictureStage.minX - margin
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
        let isOpen = room.layout.isOpen(panel)
        entries.append(.action(ContextMenuView.Action(isOpen ? WebWatchCopy.closePanel : WebWatchCopy.openPanel,
                                                      symbol: isOpen ? "xmark" : "plus") { [weak self] in
            self?.toggleWatchPanel(panel)
        }))
        if room.layout.openPanels.contains(where: { $0 != panel }) {
            entries.append(.action(ContextMenuView.Action(WebWatchCopy.openAlone, symbol: "rectangle") { [weak self] in
                self?.openWatchPanelAlone(panel)
            }))
        }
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

    /// Plays a video the Up Next panel offers, taking it out of the queue when it was queued; the rest of the queue stays.
    func playWatchEntry(_ entry: WebEntry) {
        guard web != nil else { return }
        _ = WebPlayQueue.shared.take(entry.id)
        playWatch(WebPlayback(entry: entry, localPath: WebService.shared.library.download(of: entry.id)?.path))
    }

    /// A right click on an Up Next row: a queued video moves, plays at once or leaves the queue; a suggestion plays at once
    /// or joins the queue.
    func presentUpNextMenu(for entry: WebEntry, queued: Bool, at anchor: Rect) {
        guard let window else { return }
        let queue = WebPlayQueue.shared
        var entries: [ContextMenuView.Entry] = [
            .action(ContextMenuView.Action(WebWatchCopy.playNow, symbol: "play.fill") { [weak self] in self?.playWatchEntry(entry) }),
        ]
        if queued {
            let index = queue.entries.firstIndex { $0.id == entry.id } ?? 0
            entries.append(.action(ContextMenuView.Action(WebCopy.playNext, symbol: "text.insert", isEnabled: index > 0) { queue.playNext(entry) }))
            entries.append(.action(ContextMenuView.Action(WebWatchCopy.moveUp, symbol: "arrow.up", isEnabled: index > 0) { queue.move(entry.id, by: -1) }))
            entries.append(.action(ContextMenuView.Action(WebWatchCopy.moveDown, symbol: "arrow.down", isEnabled: index < queue.entries.count - 1) {
                queue.move(entry.id, by: 1)
            }))
            entries.append(.separator)
            entries.append(.action(ContextMenuView.Action(WebWatchCopy.removeFromQueue, symbol: "xmark") { queue.remove(entry.id) }))
            entries.append(.action(ContextMenuView.Action(WebWatchCopy.clearQueue, symbol: "trash") { queue.removeAll() }))
        } else {
            entries.append(.action(ContextMenuView.Action(WebCopy.playNext, symbol: "text.insert") { queue.playNext(entry) }))
            entries.append(.action(ContextMenuView.Action(WebCopy.addToQueue, symbol: "text.append") { queue.append(entry) }))
        }
        entries.append(.separator)
        entries.append(.action(ContextMenuView.Action(String(localized: "Copy Link", comment: "Web video menu"), symbol: "link") { window.copy(entry.url) }))
        let menu = ContextMenuView(anchor: anchor, highlightingFirstRow: true) { entries }
        menu.onDismiss = { [weak self] in self?.showChrome(autoHide: true) }
        menu.present(in: window)
        showChrome(autoHide: false)
        holdChrome()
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
            entries.append(.action(ContextMenuView.Action(WebDownloads.copyFileTitle, symbol: "doc.on.doc") { [weak self] in
                WebDownloads.shared.copyFile(entry.id, in: self?.window)
            }))
            entries.append(.action(ContextMenuView.Action(WebDownloads.openFolderTitle, symbol: "folder") { WebDownloads.shared.reveal(entry.id) }))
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
        entries += watchAccountEntries(for: entry)
        if entry.channelURL != nil || entry.channelID != nil {
            entries.append(.action(ContextMenuView.Action(String(localized: "Go to Channel", comment: "Web video menu"), symbol: "person.crop.circle") { [weak self] in
                self?.openWatchChannel()
            }))
        }
        entries.append(.action(ContextMenuView.Action(String(localized: "View Details", comment: "Web video menu"), symbol: "info.circle") { [weak self] in
            self?.openWatchDetails()
        }))
        if let liveChat = liveChatMenuEntry() { entries.append(liveChat) }
        entries.append(.separator)
        entries.append(.action(ContextMenuView.Action(String(localized: "Copy Link", comment: "Web video menu"), symbol: "link") {
            window.copy(entry.url)
        }))
        if !entry.isLive, position >= 1 {
            let seconds = Int(position)
            entries.append(.action(ContextMenuView.Action(WebWatchCopy.copyLinkAtTime, detail: TransportView.clock(Double(seconds)), symbol: "clock") {
                window.copy(Self.address(entry.url, at: seconds))
            }))
        }
        entries.append(.action(ContextMenuView.Action(String(localized: "Open in Browser", comment: "Web video menu"), symbol: "globe") {
            if let url = URL(string: entry.url) { Browser.open(url) }
        }))
        entries.append(.separator)
        entries.append(.action(ContextMenuView.Action(WebWatchCopy.autoplay, symbol: "play.circle", isChecked: WebSettings.autoplay, keepsOpen: true) { [weak self] in
            WebSettings.autoplay.toggle()
            self?.watchRoom?.panels.refreshUpNextNow()
        }))
        entries.append(.submenu(WebWatchCopy.title, symbol: "sidebar.left") { [weak self] in self?.watchRoomEntries() ?? [] })
        let menu = ContextMenuView(anchor: anchor, highlightingFirstRow: false) { entries }
        menu.onDismiss = { [weak self] in self?.showChrome(autoHide: true) }
        menu.present(in: window)
        showChrome(autoHide: false)
        holdChrome()
    }

    /// What the YouTube account does from the menu: subscribe on the site and save to one of its playlists.
    private func watchAccountEntries(for entry: WebEntry) -> [ContextMenuView.Entry] {
        guard let rating = watchRoom?.rating, rating.videoID != nil else { return [] }
        var entries: [ContextMenuView.Entry] = []
        if let channelID = entry.channelID ?? web?.video?.channelID {
            let subscribed = rating.subscribed == true
            entries.append(.action(ContextMenuView.Action(subscribed ? WebWatchCopy.unsubscribe : WebWatchCopy.subscribe,
                                                          symbol: subscribed ? "bell.badge" : "bell", isChecked: subscribed,
                                                          isEnabled: rating.subscribed != nil || rating.isSignedOut) { [weak self] in
                self?.watchRoom?.rating.toggleSubscription(to: channelID)
            }))
        }
        entries.append(.submenu(WebWatchCopy.saveToPlaylist, symbol: "text.badge.plus", isEnabled: !rating.isSignedOut) { [weak self] in
            self?.watchPlaylistEntries() ?? []
        })
        return entries
    }

    private func watchPlaylistEntries() -> [ContextMenuView.Entry] {
        guard let rating = watchRoom?.rating else { return [] }
        guard let playlists = rating.playlists else {
            return [.action(ContextMenuView.Action(WebWatchCopy.loadingPlaylists, isEnabled: false) {})]
        }
        return playlists.map { playlist in
            .action(ContextMenuView.Action(playlist.title, symbol: playlist.isPrivate ? "lock" : "list.bullet",
                                           isChecked: rating.savedIn[playlist.id] == true, keepsOpen: true) { [weak self] in
                self?.watchRoom?.rating.toggleSaved(in: playlist)
            })
        }
    }

    /// The video's address starting `seconds` in, as the site's own Share at time gives it.
    static func address(_ url: String, at seconds: Int) -> String {
        guard var components = URLComponents(string: url) else { return url }
        var items = (components.queryItems ?? []).filter { $0.name != "t" && $0.name != "start" }
        items.append(URLQueryItem(name: "t", value: "\(seconds)s"))
        components.queryItems = items
        return components.string ?? url
    }

    private func confirmDeleteComment(_ comment: WebComment) {
        guard let window else { return }
        AlertView.confirm(title: WebWatchCopy.deleteCommentTitle, message: WebWatchCopy.deleteCommentMessage, confirm: WebWatchCopy.delete, in: window) {
            [weak self] in self?.watchRoom?.panels.commentActions.delete(comment)
        }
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
