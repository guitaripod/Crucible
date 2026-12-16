import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// What a web video's card can do, shared by every screen that shows one: play it, open what it stands for, and the
/// menu a right click or the Menu key opens.
@MainActor
enum WebActions {
    /// Selecting a card: a video plays, a playlist or a channel opens its page.
    static func open(_ entry: WebEntry, queue: [WebEntry] = [], from view: View) {
        switch entry.kind {
        case .video: play(entry, queue: queue, from: view)
        case .playlist: view.rootView?.push(WebListScreen.playlist(entry))
        case .channel: view.rootView?.push(WebChannelScreen(address: entry.url, title: entry.title))
        }
    }

    /// Plays `entry` from where the viewer left it (or from `start`), with `queue` to follow. A Short opens in the Shorts
    /// player, its channel's other Shorts after it.
    static func play(_ entry: WebEntry, queue: [WebEntry] = [], at start: Double? = nil, from view: View) {
        if entry.isShort, start == nil {
            playShorts(WebShortsFeed(entries: [entry], followsWithChannel: true), from: view)
            return
        }
        guard let root = view.rootView, isReady(in: view) else { return }
        if !queue.isEmpty { WebPlayQueue.shared.replace(with: queue) }
        _ = WebPlayQueue.shared.take(entry.id)
        root.closePlayer()
        root.playWeb(WebPlayback(entry: entry, start: start, localPath: WebService.shared.library.download(of: entry.id)?.path))
    }

    /// Lines a video up after the one playing, first (`next`) or last. With nothing playing it starts at once in the mini
    /// player, as the site's queue does.
    static func enqueue(_ entry: WebEntry, next: Bool, from view: View) {
        guard entry.kind == .video, let root = view.rootView else { return }
        if let player = root.player, player.web != nil {
            if next { WebPlayQueue.shared.playNext(entry) } else { WebPlayQueue.shared.append(entry) }
            player.say(next ? WebCopy.playsNext : WebCopy.addedToQueue, symbol: "list.and.film")
            return
        }
        guard isReady(in: view) else { return }
        _ = WebPlayQueue.shared.take(entry.id)
        root.closePlayer()
        root.playWeb(WebPlayback(entry: entry, localPath: WebService.shared.library.download(of: entry.id)?.path))
        root.minimizePlayer()
    }

    /// Lines every video up after the one playing, first (`next`) or last; with nothing playing the first starts at once
    /// in the mini player, as the site's queue does, and the rest line up the same way (`next` puts them ahead of the
    /// queue, not at its end).
    static func enqueueAll(_ entries: [WebEntry], next: Bool, from view: View) {
        let videos = entries.filter { $0.kind == .video }
        guard !videos.isEmpty, let root = view.rootView else { return }
        if let player = root.player, player.web != nil {
            lineUp(videos, next: next)
            player.say(next ? WebCopy.playsNext : WebCopy.addedToQueue, symbol: "list.and.film")
            return
        }
        guard isReady(in: view) else { return }
        _ = WebPlayQueue.shared.take(videos[0].id)
        root.closePlayer()
        root.playWeb(WebPlayback(entry: videos[0], localPath: WebService.shared.library.download(of: videos[0].id)?.path))
        root.minimizePlayer()
        lineUp(Array(videos.dropFirst()), next: next)
        root.player?.say(next ? WebCopy.playsNext : WebCopy.addedToQueue, symbol: "list.and.film")
    }

    /// Puts `entries` at the head of the queue in their order (`next`), or at its tail.
    static func lineUp(_ entries: [WebEntry], next: Bool, in queue: WebPlayQueue = .shared) {
        for entry in next ? entries.reversed() : entries {
            if next { queue.playNext(entry) } else { queue.append(entry) }
        }
    }

    /// Opens the Shorts player on `feed`.
    static func playShorts(_ feed: WebShortsFeed, from view: View) {
        guard let root = view.rootView, !feed.entries.isEmpty, isReady(in: view) else { return }
        root.playShorts(feed)
    }

    /// The Shorts player on `entry` among `shorts`, the list it was picked from.
    static func playShorts(_ entry: WebEntry, among shorts: [WebEntry], source: String?, from view: View) {
        let listed = shorts.filter { $0.kind == .video }
        guard let start = listed.firstIndex(where: { $0.id == entry.id }) else {
            play(entry, from: view)
            return
        }
        playShorts(WebShortsFeed(entries: listed, start: start, source: source), from: view)
    }

    /// Whether yt-dlp is there to play anything; says so when it is not.
    private static func isReady(in view: View) -> Bool {
        if WebService.shared.isAvailable || WebService.shared.locateTool() { return true }
        if let window = view.window {
            AlertView.notice(title: String(localized: "yt-dlp Is Missing", comment: "Title of the alert shown when web video cannot play"),
                             message: WebService.message(for: YtDlpError.notInstalled), in: window)
        }
        return false
    }

    /// Opens the channel `entry` belongs to.
    static func openChannel(of entry: WebEntry, from view: View) {
        guard let address = entry.channelURL ?? entry.channelID.map({ "https://www.youtube.com/channel/\($0)" }) else { return }
        view.rootView?.push(WebChannelScreen(address: address, title: entry.channel ?? ""))
    }

    /// The hover check in a card's corner: counts `entry` watched, which takes it off Continue Watching, or forgets a video
    /// already watched.
    static func toggleWatched(_ entry: WebEntry) {
        guard entry.kind == .video else { return }
        let library = WebService.shared.library
        if library.watch(of: entry.id)?.isFinished == true { library.removeFromHistory(entry.id) } else { library.markWatched(entry) }
    }

    /// What a notification row can say about itself in the menu, and the ways to change it.
    struct NotificationMenu {
        var isUnread: Bool
        var isMuted: Bool
        var markRead: () -> Void
        var markUnread: () -> Void
        var toggleMute: () -> Void
    }

    /// Play or Resume, Play from Beginning, what the inbox can change about a row, Watch Later, Go to Channel, Follow,
    /// Copy Link, Open in Browser and Remove from History; what does not apply is left out. `afterChange` runs once the
    /// library changed.
    static func presentMenu(for entry: WebEntry, at point: Point?, in view: View, showsChannel: Bool = true, afterChange: (() -> Void)? = nil,
                            notification: NotificationMenu? = nil, offersNotInterested: Bool = false) {
        guard let window = view.window else { return }
        let library = WebService.shared.library
        var items: [MenuView.Item] = []
        let watch = library.watch(of: entry.id)
        if entry.kind == .video {
            let resumes = library.resumePosition(of: entry.id) > 0
            items.append(.init(id: "play", title: resumes ? String(localized: "Resume") : String(localized: "Play"), symbol: "play.fill"))
            if resumes { items.append(.init(id: "restart", title: String(localized: "Play from Beginning"), symbol: "gobackward")) }
            if let notification {
                items.append(.init(id: "notification.read", title: notification.isUnread ? String(localized: "Mark as Read")
                                                                                            : String(localized: "Mark as Unread"),
                                   symbol: notification.isUnread ? "circle-check" : "circle-dot"))
                if entry.channelID != nil {
                    items.append(.init(id: "notification.mute", title: notification.isMuted ? String(localized: "Unmute Notifications")
                                                                                            : String(localized: "Mute Notifications"),
                                       symbol: notification.isMuted ? "bell" : "bell-dot"))
                }
            }
            items.append(.init(id: "queue.next", title: WebCopy.playNext, symbol: "text.insert"))
            items.append(.init(id: "queue.add", title: WebCopy.addToQueue, symbol: "text.append"))
            let saved = library.isSavedForLater(entry.id)
            items.append(.init(id: "later", title: saved ? String(localized: "Remove from Watch Later", comment: "Web video menu")
                                                        : String(localized: "Watch Later", comment: "Web video menu: save the video for later"),
                               symbol: saved ? "minus.circle" : "clock"))
            let watched = watch?.isFinished == true
            items.append(.init(id: "watched", title: watched ? String(localized: "Mark as Unwatched", comment: "Web video menu: forget that the video was watched")
                                                             : String(localized: "Mark as Watched", comment: "Web video menu: count the video as watched"),
                               symbol: watched ? "eye.slash" : "eye"))
            items.append(.init(id: "details", title: String(localized: "View Details"), symbol: "info.circle"))
            if offersNotInterested {
                items.append(.init(id: "notInterested", title: WebCopy.notInterested, symbol: "hand.thumbsdown"))
            }
            if WebDownloads.shared.isRunning(entry.id) {
                items.append(.init(id: "download.cancel", title: WebDownloads.cancelTitle, symbol: "xmark.circle"))
            } else if library.download(of: entry.id) != nil {
                items.append(.init(id: "download.copy", title: WebDownloads.copyFileTitle, symbol: "doc.on.doc"))
                items.append(.init(id: "download.folder", title: WebDownloads.openFolderTitle, symbol: "folder"))
                items.append(.init(id: "download.delete", title: WebDownloads.deleteTitle, symbol: "trash"))
            } else if !entry.isLive, !entry.isUpcoming {
                items.append(.init(id: "download", title: WebDownloads.downloadTitle, symbol: "arrow.down.circle"))
            }
        } else {
            items.append(.init(id: "open", title: String(localized: "Open"), symbol: "chevron.right"))
        }
        if showsChannel, entry.kind != .channel, entry.channelURL != nil || entry.channelID != nil {
            items.append(.init(id: "channel", title: String(localized: "Go to Channel", comment: "Web video menu"), symbol: "person.crop.circle"))
        }
        if let channelID = entry.channelID, entry.kind != .channel {
            let follows = library.isSubscribed(to: channelID)
            items.append(.init(id: "follow", title: follows ? String(localized: "Unfollow \(entry.channel ?? "")", comment: "Web video menu: stop following the video's channel")
                                                           : String(localized: "Follow \(entry.channel ?? "")", comment: "Web video menu: follow the video's channel"),
                               symbol: follows ? "xmark.circle" : "person.badge.plus"))
        }
        items.append(.init(id: "copy", title: String(localized: "Copy Link", comment: "Web video menu"), symbol: "link"))
        items.append(.init(id: "browser", title: String(localized: "Open in Browser", comment: "Web video menu"), symbol: "globe"))
        if watch != nil {
            items.append(.init(id: "forget", title: String(localized: "Remove from History", comment: "Web video menu"), symbol: "trash"))
        }
        let frame = window.focusedView?.frameInWindow ?? view.frameInWindow
        let anchor = Rect(x: point.map { $0.x } ?? frame.minX, y: point.map { $0.y } ?? frame.maxY, width: 1, height: 1)
        let menu = MenuView(title: entry.title, items: items, anchor: anchor)
        menu.onSelect = { [weak view] item in
            guard let view else { return }
            switch item.id {
            case "play": play(entry, from: view)
            case "restart": play(entry, at: 0, from: view)
            case "queue.next": enqueue(entry, next: true, from: view)
            case "queue.add": enqueue(entry, next: false, from: view)
            case "notification.read":
                if notification?.isUnread == true { notification?.markRead() } else { notification?.markUnread() }
                afterChange?()
            case "notification.mute":
                notification?.toggleMute()
                afterChange?()
            case "open": open(entry, from: view)
            case "later":
                if library.isSavedForLater(entry.id) { library.removeFromWatchLater(entry.id) } else { library.saveForLater(entry) }
                afterChange?()
            case "watched":
                toggleWatched(entry)
                afterChange?()
            case "details": view.rootView?.push(WebVideoScreen(entry: entry))
            case "notInterested":
                WebFeedPicks.shared.setNotInterested(true, in: entry)
                afterChange?()
            case "download": WebDownloads.shared.start(entry, in: window)
            case "download.cancel": WebDownloads.shared.cancel(entry.id)
            case "download.copy": WebDownloads.shared.copyFile(entry.id, in: window)
            case "download.folder": WebDownloads.shared.reveal(entry.id)
            case "download.delete":
                WebDownloads.shared.delete(entry.id)
                afterChange?()
            case "channel": openChannel(of: entry, from: view)
            case "follow":
                guard let channelID = entry.channelID else { return }
                if library.isSubscribed(to: channelID) {
                    library.unsubscribe(from: channelID)
                } else {
                    library.subscribe(to: WebChannel(id: channelID, title: entry.channel ?? channelID, url: entry.channelURL))
                }
                afterChange?()
            case "copy": window.copy(entry.url)
            case "browser":
                if let url = URL(string: entry.url) { Browser.open(url) }
            case "forget":
                library.removeFromHistory(entry.id)
                afterChange?()
            default: break
            }
        }
        menu.present(in: window)
    }
}
