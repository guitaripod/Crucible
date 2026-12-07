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
    /// left the chat.
    func setUpLiveChat(for video: WebVideo) {
        guard let web, let address = video.chatURL, URL(string: address)?.host?.contains("youtube.com") == true else { return }
        if let panel = web.liveChat, panel.videoID == video.id {
            panel.onClose = { [weak self] in self?.toggleLiveChat() }
            panel.onUpdate = { [weak self] in self?.setNeedsLayout() }
            return
        }
        tearDownLiveChat()
        let panel = WebLiveChatPanel(video: video)
        panel.onClose = { [weak self] in self?.toggleLiveChat() }
        panel.onUpdate = { [weak self] in self?.setNeedsLayout() }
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
    }

    /// The room the picture and its chrome keep: the window with the chat docked beside or above the picture, or the whole
    /// window when the chat is not the player's to show. The panel takes its own dock, laid out with the picture.
    func liveStage() -> Rect {
        guard showsLiveChat, let panel = web?.liveChat else {
            web?.liveChat?.isHidden = true
            return bounds
        }
        let window = WebLiveChatBox(x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height)
        let arrangement = WebLiveChatLayout.arrange(in: window, videoAspect: liveChatAspect)
        let chat = arrangement.chat
        panel.frame = Rect(x: chat.x, y: chat.y, width: chat.width, height: chat.height)
        panel.isHidden = arrangement.place == .hidden
        let video = arrangement.video
        return Rect(x: video.x, y: video.y, width: video.width, height: video.height)
    }

    /// The picture's aspect, from mpv once it has the file open, so the dock that leaves the picture closest to its shape
    /// wins while the window has room for both.
    private var liveChatAspect: Float {
        guard let state = player?.state, state.videoWidth > 0, state.videoHeight > 0 else { return 16.0 / 9.0 }
        return Float(state.videoWidth) / Float(state.videoHeight)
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

    /// The menu row that shows or hides a live video's chat; nothing on a video without one.
    func liveChatMenuEntry() -> ContextMenuView.Entry? {
        guard let web, web.video?.isLive == true, web.liveChat != nil else { return nil }
        return .action(ContextMenuView.Action(String(localized: "Live Chat", comment: "Player menu: the chat beside a live broadcast"),
                                              symbol: "bubble.left", shortcut: "Shift+C", isChecked: web.liveChatShown,
                                              keepsOpen: true) { [weak self] in
            self?.toggleLiveChat()
        })
    }
}
