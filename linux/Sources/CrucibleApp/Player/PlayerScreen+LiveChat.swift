import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln

/// The live chat beside a broadcast's picture: one panel per video kept across a quality or language reload, the dock it
/// takes beside or above the picture, and the key and menu rows that show or hide it. The picture, its chrome, the watch
/// bar and the panel sheet keep what the chat leaves (`pictureStage`).
extension PlayerScreen {
    /// Whether the broadcast's chat is on screen now: a live web video with its panel made, the chat turned on, and the
    /// player neither in a corner nor filling the screen.
    var showsLiveChat: Bool {
        guard let web, web.video?.isLive == true, web.liveChat != nil, web.liveChatShown, !isMini else { return false }
        return !(window?.isFullscreen ?? false)
    }

    /// Gives a live broadcast its chat: the panel already reading the same video stays, with its messages, so another
    /// quality or language of it never starts the chat again; a new video gets its own panel, shown as the viewer last
    /// left the chat. The arrangement the viewer saved is read here, and the screen the window is on noted in it.
    func setUpLiveChat(for video: WebVideo) {
        guard let web, let address = video.chatURL, URL(string: address)?.host?.contains("youtube.com") == true else { return }
        web.liveChatSettings = WebSettings.liveChatSettings
        recordLiveChatDisplay()
        if let panel = web.liveChat, panel.videoID == video.id {
            panel.onClose = { [weak self] in self?.toggleLiveChat() }
            panel.onUpdate = { [weak self] in self?.setNeedsLayout() }
            return
        }
        tearDownLiveChat()
        let panel = WebLiveChatPanel(video: video)
        panel.onClose = { [weak self] in self?.toggleLiveChat() }
        panel.onUpdate = { [weak self] in self?.setNeedsLayout() }
        panel.onResize = { [weak self] point in self?.resizeLiveChat(to: point) }
        panel.onResizeEnd = { [weak self] in self?.finishLiveChatResize() }
        panel.isResizing = false
        panel.start()
        insertSubview(panel, below: transport)
        web.liveChat = panel
        web.liveChatShown = WebSettings.liveChatShown
        setNeedsLayout()
    }

    /// Stops the chat's reading and takes its panel away, so a closed player or a video without a chat leaves nothing
    /// polling.
    func tearDownLiveChat() {
        guard let panel = web?.liveChat else { return }
        panel.stop()
        panel.removeFromSuperview()
        web?.liveChat = nil
        web?.liveChatPlace = nil
        web?.liveChatResizing = false
    }

    /// The room the picture and its chrome keep: the window with the chat docked beside or above the picture, or the whole
    /// window when the chat is not the player's to show. The panel takes its own dock, laid out with the picture, and the
    /// edge facing the picture is the one the viewer drags.
    func liveStage() -> Rect {
        guard showsLiveChat, let web, let panel = web.liveChat else {
            web?.liveChat?.isHidden = true
            web?.liveChatPlace = nil
            return bounds
        }
        let display = self.window?.outputName
        let window = WebLiveChatBox(x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height)
        let arrangement = WebLiveChatLayout.arrange(in: window, videoAspect: liveChatAspect, settings: web.liveChatSettings,
                                                    display: display)
        web.liveChatPlace = arrangement.place
        let chat = arrangement.chat
        panel.frame = Rect(x: chat.x, y: chat.y, width: chat.width, height: chat.height)
        panel.isHidden = arrangement.place == .hidden
        switch arrangement.place {
        case .left: panel.edge = .right
        case .right: panel.edge = .left
        case .above: panel.edge = .bottom
        case .below: panel.edge = .top
        case .hidden: panel.edge = nil
        }
        let video = arrangement.video
        return Rect(x: video.x, y: video.y, width: video.width, height: video.height)
    }

    /// The picture's aspect, from mpv once it has the file open, so the dock that leaves the picture closest to its shape
    /// wins while the window has room for both.
    private var liveChatAspect: Float {
        guard let state = player?.state, state.videoWidth > 0, state.videoHeight > 0 else { return 16.0 / 9.0 }
        return Float(state.videoWidth) / Float(state.videoHeight)
    }

    /// Moves the divider between the picture and the chat to where the pointer dragged it, in steps of two points so the
    /// chat's text is not laid out again for every subpixel. The first move holds the dock the drag began on, so an
    /// automatic arrangement cannot turn the chat to another side while the picture changes shape, and unpins a picture
    /// above or below the chat so the drag moves the picture's edge instead of finding it fixed; nothing is kept until
    /// the drag ends.
    func resizeLiveChat(to point: Point) {
        guard let web, let panel = web.liveChat, let place = web.liveChatPlace, place != .hidden else { return }
        if !web.liveChatResizing {
            web.liveChatResizing = true
            panel.isResizing = true
            liveChatPlacementBeforeDrag = web.liveChatSettings.placement
            switch place {
            case .left, .right: web.liveChatSettings.placement = .beside
            case .above:
                web.liveChatSettings.placement = .above
                web.liveChatSettings.pinsPicture = false
            case .below:
                web.liveChatSettings.placement = .below
                web.liveChatSettings.pinsPicture = false
            case .hidden: return
            }
        }
        switch place {
        case .left:
            web.liveChatSettings.sideShare = liveChatShare(of: point.x - bounds.minX, in: bounds.width)
        case .right:
            web.liveChatSettings.sideShare = liveChatShare(of: bounds.maxX - point.x, in: bounds.width)
        case .above:
            web.liveChatSettings.stackShare = liveChatShare(of: point.y - bounds.minY, in: bounds.height)
        case .below:
            web.liveChatSettings.stackShare = liveChatShare(of: bounds.maxY - point.y, in: bounds.height)
        case .hidden:
            return
        }
        web.liveChatSettings = web.liveChatSettings.sanitized()
        setNeedsLayout()
    }

    /// Ends a drag of the divider: the arrangement as the viewer left it is kept once, and the chat goes back to following
    /// the window as it moves.
    func finishLiveChatResize() {
        guard let web, let panel = web.liveChat, web.liveChatResizing else { return }
        if liveChatPlacementBeforeDrag == .automatic, let place = web.liveChatPlace, place == .left || place == .right {
            web.liveChatSettings.placement = .automatic
        }
        liveChatPlacementBeforeDrag = nil
        WebSettings.liveChatSettings = web.liveChatSettings
        web.liveChatResizing = false
        panel.isResizing = false
        setNeedsLayout()
    }

    /// The share of the window a drag leaves the chat, its extent rounded to a step of two points before it is divided so
    /// the divider moves in steps the chat's text can follow.
    private func liveChatShare(of extent: Float, in length: Float) -> Float {
        guard length > 0 else { return 0 }
        return (max(extent, 0) / 2).rounded() * 2 / length
    }

    /// Notes the screen the window is on in the live chat's settings, under the compositor's own name for it, and keeps
    /// them only when the screen was not already known under it.
    func recordLiveChatDisplay() {
        guard let web, let id = window?.outputName, !id.isEmpty else { return }
        let description = window?.outputDescription ?? ""
        let before = web.liveChatSettings
        web.liveChatSettings.noteDisplay(id, name: description.isEmpty ? id : description)
        guard web.liveChatSettings != before else { return }
        WebSettings.liveChatSettings = web.liveChatSettings
    }

    /// The window moved to another screen: the chat's side kept there is noted, and the picture and the chat are laid out
    /// again where that screen wants them.
    func displayChanged() {
        guard web != nil else { return }
        recordLiveChatDisplay()
        setNeedsLayout()
    }

    /// Shows or hides the broadcast's chat, keeping the choice for the next broadcast.
    func toggleLiveChat() {
        guard let web, web.video?.isLive == true, web.liveChat != nil else { return }
        web.liveChatShown.toggle()
        WebSettings.liveChatShown = web.liveChatShown
        if web.liveChatShown { web.liveChat?.start() }
        setNeedsLayout()
        viewerActed()
        say(web.liveChatShown
                ? String(localized: "Live Chat On", comment: "Player message after showing a broadcast's live chat")
                : String(localized: "Live Chat Off", comment: "Player message after hiding a broadcast's live chat"),
            symbol: "bubble.left")
    }

    /// Shift+C on a live web video shows or hides the chat.
    func liveChatKey(_ event: KeyEvent) -> Bool {
        guard web?.video?.isLive == true, event.modifiers.contains(.shift),
              event.key == Key.character("c") || event.key == Key.character("C") else { return false }
        toggleLiveChat()
        return true
    }

    /// The menu row that arranges a live video's chat: showing or hiding it, where it docks and whether a picture above
    /// or below it keeps its shape; nothing on a video without a chat.
    func liveChatMenuEntry() -> ContextMenuView.Entry? {
        guard let web, web.video?.isLive == true, web.liveChat != nil else { return nil }
        let detail = LiveChatMenuCopy.title(of: web.liveChatSettings.placement)
        return .submenu(LiveChatMenuCopy.title, detail: detail, symbol: "bubble.left") { [weak self] in
            self?.liveChatEntries() ?? []
        }
    }

    /// What the Live Chat submenu holds: the chat's on or off, each dock it can take with the one set now checked, and
    /// whether the picture keeps its shape above or below the chat.
    private func liveChatEntries() -> [ContextMenuView.Entry] {
        guard let web else { return [] }
        typealias Action = ContextMenuView.Action
        let settings = web.liveChatSettings
        var entries: [ContextMenuView.Entry] = [
            .action(Action(LiveChatMenuCopy.show, symbol: "bubble.left", shortcut: "Shift+C", isChecked: web.liveChatShown,
                           keepsOpen: true) { [weak self] in self?.toggleLiveChat() }),
            .separator,
        ]
        entries += WebLiveChatSettings.Placement.allCases.map { placement in
            .action(Action(LiveChatMenuCopy.title(of: placement), isChecked: settings.placement == placement,
                           keepsOpen: true) { [weak self] in self?.applyLiveChatPlacement(placement) })
        }
        entries.append(.separator)
        entries.append(.action(Action(LiveChatMenuCopy.pins, isChecked: settings.pinsPicture, keepsOpen: true) { [weak self] in
            self?.toggleLiveChatPins()
        }))
        return entries
    }

    /// Points the chat at `placement` and keeps it, so the broadcast on screen takes it now and the next opens that way.
    private func applyLiveChatPlacement(_ placement: WebLiveChatSettings.Placement) {
        guard let web else { return }
        web.liveChatSettings.placement = placement
        WebSettings.liveChatSettings = web.liveChatSettings
        setNeedsLayout()
    }

    /// Flips whether a picture above or below the chat keeps its own shape, and keeps it for the next broadcast.
    private func toggleLiveChatPins() {
        guard let web else { return }
        web.liveChatSettings.pinsPicture.toggle()
        WebSettings.liveChatSettings = web.liveChatSettings
        setNeedsLayout()
    }
}

/// The words of the player's Live Chat submenu.
private enum LiveChatMenuCopy {
    static let title = String(localized: "Live Chat", comment: "Player menu: the chat beside a live broadcast")
    static let show = String(localized: "Show Live Chat", comment: "Player menu: draw the chat beside a live broadcast, checked while it shows")
    static let pins = String(localized: "No Black Bars", comment: "Player menu: above or below the picture, keep the picture's shape and give the rest of the window to the chat")

    static func title(of placement: WebLiveChatSettings.Placement) -> String {
        switch placement {
        case .automatic: String(localized: "Automatic", comment: "Live Chat placement: Crucible picks the side or the top by the picture each leaves")
        case .beside: String(localized: "Beside the Picture", comment: "Live Chat placement: the chat docks down the side of the picture")
        case .above: String(localized: "Above the Picture", comment: "Live Chat placement: the chat runs across the top of the picture")
        case .below: String(localized: "Below the Picture", comment: "Live Chat placement: the chat runs across the bottom of the picture")
        }
    }
}
