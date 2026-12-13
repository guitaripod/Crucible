import CrucibleCore
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// The app's side of web video: yt-dlp on this machine, what it said lately, the viewer's own library, and the open
/// services beside it (SponsorBlock, the sites' caption files). Screens and the player ask here and never run yt-dlp
/// themselves.
@MainActor
final class WebService {
    static let shared = WebService()

    /// The channels followed, Watch Later and progress, in `web/library.json` beside the app's other data.
    let library: WebLibrary
    /// What the viewer watched, noted on the signed-in account's own history on its site when they asked for that.
    let accountHistory: WebAccountHistory
    private var executable: URL?
    private var videos: [String: (video: WebVideo, at: Date)] = [:]
    private var videoTasks: [String: Task<WebVideo, any Error>] = [:]
    private var listings: [String: (listing: WebListing, at: Date)] = [:]

    /// A video's stream addresses stop working some hours after yt-dlp read them; what it said is trusted this long. A
    /// broadcast's addresses last minutes, so its answer is kept only briefly.
    private static let videoLife: TimeInterval = 90 * 60
    private static let liveVideoLife: TimeInterval = 5 * 60
    private static let listingLife: TimeInterval = 10 * 60

    private init() {
        library = WebLibrary(file: AppPlatform.persistentDirectory.appendingPathComponent("web/library.json"))
        accountHistory = WebAccountHistory(outbox: YouTubeWatchOutbox(file: AppPlatform.persistentDirectory.appendingPathComponent("web/account-history.json")),
                                           cookies: { fresh in try await WebService.shared.accountCookieJar(fresh: fresh) })
        executable = YtDlp.locate()
        MidgarLog.notice("Web video: yt-dlp \(executable == nil ? "not found" : "found")", category: .lifecycle)
    }

    /// Whether yt-dlp is installed, without which nothing from the web plays.
    var isAvailable: Bool { executable != nil }

    /// Looks for yt-dlp again, as after the viewer installed it.
    @discardableResult
    func locateTool() -> Bool {
        executable = YtDlp.locate()
        return executable != nil
    }

    private func tool() throws -> YtDlp {
        guard let executable else { throw YtDlpError.notInstalled }
        return YtDlp(executable: executable, cookiesBrowser: WebSettings.cookiesBrowser)
    }

    /// The version of the yt-dlp in use, for Diagnostics and Settings.
    func toolVersion() async -> String? {
        guard let tool = try? tool() else { return nil }
        return try? await tool.version()
    }

    /// Everything about the video at `address`. Two askers of one video share one run, and an answer is kept while its
    /// stream addresses last; `fresh` asks again regardless, as after those addresses failed.
    func video(_ address: String, fresh: Bool = false) async throws -> WebVideo {
        if !fresh, let kept = videos[address],
           Date().timeIntervalSince(kept.at) < (kept.video.isLive ? Self.liveVideoLife : Self.videoLife) { return kept.video }
        if let running = videoTasks[address] { return try await running.value }
        let tool = try tool()
        let task = Task { try await tool.video(address) }
        videoTasks[address] = task
        defer { videoTasks[address] = nil }
        let video = try await task.value
        videos[address] = (video, Date())
        if videos.count > 60, let oldest = videos.min(by: { $0.value.at < $1.value.at })?.key { videos[oldest] = nil }
        return video
    }

    /// A video with the top of its comments, which takes yt-dlp noticeably longer than the video alone.
    func videoWithComments(_ address: String, limit: Int = 40) async throws -> WebVideo {
        try await tool().video(address, comments: limit)
    }

    /// A channel's tab, a playlist, a search or one of the signed-in viewer's own feeds.
    func listing(_ address: String, limit: Int = 60, fresh: Bool = false) async throws -> WebListing {
        let key = "\(address)#\(limit)"
        if !fresh, let kept = listings[key], Date().timeIntervalSince(kept.at) < Self.listingLife { return kept.listing }
        let listing = try await tool().listing(address, limit: limit)
        listings[key] = (listing, Date())
        if listings.count > 80, let oldest = listings.min(by: { $0.value.at < $1.value.at })?.key { listings[oldest] = nil }
        return listing
    }

    private var channelCache: [String: (entries: [WebEntry], at: Date)] = [:]
    private static let channelLife: TimeInterval = 15 * 60

    /// A channel's newest videos from its public feed, its Shorts left out: no yt-dlp run, one small request, which is
    /// what the watch room's Up Next panel shows when nothing is queued.
    func channelVideos(channelID: String, limit: Int = 10, fresh: Bool = false) async -> [WebEntry] {
        if !fresh, let kept = channelCache[channelID], Date().timeIntervalSince(kept.at) < Self.channelLife { return kept.entries }
        guard let address = WebFeed.address(channelID: channelID), let data = try? await WebArtwork.data(from: address, timeout: 10),
              let feed = WebFeed(atom: data) else { return channelCache[channelID]?.entries ?? [] }
        let entries = Array(feed.entries.filter { !$0.isShort }.prefix(max(limit, 0)))
        channelCache[channelID] = (entries, Date())
        if channelCache.count > 60, let oldest = channelCache.min(by: { $0.value.at < $1.value.at })?.key { channelCache[oldest] = nil }
        return entries
    }

    /// Saves the video at `address` into `folder`, within the quality the viewer set, and returns the file's path.
    /// `progress` hears how it is getting on, from yt-dlp's first byte to ffmpeg's last frame.
    func download(_ address: String, into folder: URL, progress: (@Sendable (DownloadProgress) -> Void)? = nil) async throws -> String {
        let tool = try tool()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try await tool.download(address, maximumHeight: WebSettings.quality.maximumHeight, into: folder, progress: progress)
    }

    // MARK: The subscriptions feed

    private var feed: (entries: [WebEntry], at: Date, channels: Set<String>)?
    private var keptFeed: (entries: [WebEntry], followed: Set<String>)?
    private var feedTask: Task<(entries: [WebEntry], names: [String: String]), Never>?
    private(set) var feedGeneration = 0
    private var inboxCache: (revision: Int, generation: Int, subscriptions: Int, watch: Int, items: [WebInboxItem])?
    private var unreadCache: (revision: Int, generation: Int, subscriptions: Int, count: Int)?
    private var notificationMonitor: Task<Void, Never>?
    private var accountNotesAt: Date?
    private var accountNotesTask: Task<Void, Never>?
    private var accountCookies: (cookies: YouTubeCookies, at: Date)?
    private var historySyncAt: Date?
    private var historySyncTask: Task<Bool, Never>?
    /// Whether the account's watch history is being read now, and whether the last reading failed.
    private(set) var isSyncingHistory = false
    private(set) var historySyncFailed = false
    /// Posted when a reading of the account's watch history starts or ends.
    static let historySyncDidChange = Notification.Name("org.guitaripod.Crucible.WebHistorySyncDidChange")
    private static let historySyncLife: TimeInterval = 20
    private static let historySyncedKey = "web.historySyncedAt"
    /// Pages of the account's history read the first time, about a week each, and on every later reading.
    private static let firstSyncPages = 4
    /// Whether the browser's cookies are no longer a signed-in account's, so comments cannot be read until it signs in.
    private(set) var accountInboxSignedOut = false
    private static let feedLife: TimeInterval = 15 * 60
    private static let accountNotesLife: TimeInterval = 10 * 60
    private static let cookiesLife: TimeInterval = 30 * 60
    private static var feedFile: URL { AppPlatform.cachesDirectory.appendingPathComponent("web/feed.json") }

    /// Posted when the subscriptions feed brought videos the viewer had not been shown, or was read afresh, so the
    /// window's badges and an open inbox can follow.
    static let notificationsDidChange = Notification.Name("org.guitaripod.Crucible.WebNotificationsDidChange")

    /// Everything the feed held when it was last read, at once: this launch's, else the one kept from the launch before.
    private var feedEntriesAtHand: [WebEntry] {
        if let feed { return feed.entries }
        let followed = library.subscriptionIDs
        if let keptFeed, keptFeed.followed == followed { return keptFeed.entries }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: Self.feedFile), let kept = try? decoder.decode([WebEntry].self, from: data) else { return [] }
        let entries = kept.filter { $0.channelID.map(followed.contains) ?? false }
        keptFeed = (entries, followed)
        return entries
    }

    /// The feed's videos as they were last read.
    var subscriptionsFeedAtHand: [WebEntry] { visible(feedEntriesAtHand) }

    /// Every video the feed held when it was last read, Shorts included, for the inbox.
    var inboxEntriesAtHand: [WebEntry] { feedEntriesAtHand }

    /// The subscriptions inbox as it stands: every video of the followed channels in the last sixty days, with what the
    /// viewer read, muted and finished. Kept until something that can change it does, since the badge and the screen both
    /// ask for it.
    var notificationItems: [WebInboxItem] {
        let revision = library.notificationRevision
        let generation = feedGeneration
        let subscriptions = library.subscriptionCount
        let watch = library.watchRevision
        if let inboxCache, inboxCache.revision == revision, inboxCache.generation == generation,
           inboxCache.subscriptions == subscriptions, inboxCache.watch == watch {
            return inboxCache.items
        }
        let finished = Set(library.history.lazy.filter { $0.isFinished }.map { $0.entry.id })
        let items = WebInbox.items(entries: feedEntriesAtHand, state: library.notificationState, watched: finished, notes: library.notes)
        inboxCache = (revision, generation, subscriptions, watch, items)
        return items
    }

    /// Whether the browser's cookies can carry the account's own inbox, where replies and mentions arrive.
    var canReadAccountInbox: Bool { WebSettings.cookiesBrowser != nil }

    /// How many videos and comments in the inbox have not been read. Kept between library changes that cannot alter it
    /// (a video's progress, a download), so the tab's badge never sorts the whole inbox on a tick.
    var notificationUnreadCount: Int {
        let revision = library.notificationRevision
        let generation = feedGeneration
        let subscriptions = library.subscriptionCount
        if let unreadCache, unreadCache.revision == revision, unreadCache.generation == generation,
           unreadCache.subscriptions == subscriptions {
            return unreadCache.count
        }
        let count = notificationItems.lazy.filter(\.isUnread).count
        unreadCache = (revision, generation, subscriptions, count)
        return count
    }

    /// The feed's Shorts as they were last read, those the viewer has not watched first; none while they hide Shorts.
    var subscriptionShortsAtHand: [WebEntry] {
        guard !WebSettings.hidesShorts else { return [] }
        let history = library
        return WebShorts.lineUp(feedEntriesAtHand) { history.watch(of: $0)?.isFinished ?? false }
    }

    /// The newest videos of every followed channel, newest first, read from each channel's public feed: a hundred
    /// channels are a hundred small requests, sixteen at a time, and none of them is a yt-dlp run. A feed read in the last
    /// quarter of an hour for the same channels is kept unless `fresh`.
    func subscriptionsFeed(fresh: Bool = false) async -> [WebEntry] {
        visible(await feedEntries(fresh: fresh))
    }

    /// Reads the feeds afresh for the inbox and hands back everything they hold, Shorts included.
    func notificationsFeed(fresh: Bool = false) async -> [WebEntry] {
        await feedEntries(fresh: fresh)
    }

    /// Checks the feeds on a timer while the app runs, so the badge is current without opening the page.
    func startNotificationMonitoring() {
        guard notificationMonitor == nil else { return }
        notificationMonitor = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10 * 60))
                guard !Task.isCancelled, let self else { return }
                await self.refreshNotificationsIfStale()
                await self.syncAccountHistory()
            }
        }
    }

    /// Reads the feeds and the account's own inbox again unless they were read within `maxAge`.
    func refreshNotificationsIfStale(maxAge: TimeInterval = 10 * 60) async {
        guard !library.subscriptions.isEmpty else { return }
        if feed == nil || Date().timeIntervalSince(feed?.at ?? .distantPast) >= maxAge {
            _ = await notificationsFeed(fresh: true)
        }
        await refreshAccountInbox(fresh: false)
    }

    /// Reads the signed-in account's notification menu, where replies, mentions and likes on the viewer's comments arrive.
    /// The browser's cookies are exported by yt-dlp into a private file, read here and thrown away; a note is kept with the
    /// library and never written back to the site.
    func refreshAccountInbox(fresh: Bool = false) async {
        guard canReadAccountInbox, isAvailable else { return }
        if !fresh, let accountNotesAt, Date().timeIntervalSince(accountNotesAt) < Self.accountNotesLife { return }
        if let running = accountNotesTask { return await running.value }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.loadAccountInbox(fresh: fresh)
        }
        accountNotesTask = task
        await task.value
        accountNotesTask = nil
    }

    private func loadAccountInbox(fresh: Bool) async {
        defer { accountNotesAt = Date() }
        do {
            let cookies = try await accountCookieJar(fresh: fresh)
            let notes = try await YouTubeInbox().notes(cookies: cookies)
            library.replaceNotes(notes)
            accountInboxSignedOut = false
        } catch YouTubeInboxError.signedOut {
            accountInboxSignedOut = true
            MidgarLog.notice("The web account inbox is not signed in", category: .networking)
        } catch {
            MidgarLog.notice("The web account inbox could not be read: \(error)", category: .networking)
        }
    }

    func accountCookieJar(fresh: Bool) async throws -> YouTubeCookies {
        if !fresh, let accountCookies, Date().timeIntervalSince(accountCookies.at) < Self.cookiesLife { return accountCookies.cookies }
        let text = try await tool().cookieJar()
        guard let cookies = YouTubeCookies(netscape: text, now: Date()) else { throw YouTubeInboxError.signedOut }
        accountCookies = (cookies, Date())
        return cookies
    }

    /// Takes the signed-in account's own watch history into the viewer's: what they watched on their phone or the TV comes in
    /// with how far they got, a video left half way there carries on from the same place here, and one finished there shows as
    /// watched. It is one request to the site's own history feed (the first time a few, for the weeks before), kept apart
    /// by `force` from a reading less than twenty seconds old. True when the history changed.
    @discardableResult
    func syncAccountHistory(force: Bool = false) async -> Bool {
        guard accountHistory.isEnabled else { return false }
        if let running = historySyncTask { return await running.value }
        if !force, let historySyncAt, Date().timeIntervalSince(historySyncAt) < Self.historySyncLife { return false }
        let task = Task { [weak self] in await self?.readAccountHistory() ?? false }
        historySyncTask = task
        setSyncingHistory(true)
        let changed = await task.value
        historySyncTask = nil
        setSyncingHistory(false)
        return changed
    }

    private func setSyncingHistory(_ syncing: Bool) {
        isSyncingHistory = syncing
        NotificationCenter.default.post(name: Self.historySyncDidChange, object: self)
    }

    private func readAccountHistory() async -> Bool {
        let first = UserDefaults.standard.object(forKey: Self.historySyncedKey) == nil
        do {
            var items: [YouTubeHistoryFeed.Item] = []
            var token: String?
            for _ in 0..<(first ? Self.firstSyncPages : 1) {
                let page = try await accountHistoryPage(after: token)
                items += page.items
                guard let next = page.continuation else { break }
                token = next
            }
            let library = library
            let watches = YouTubeHistoryFeed(items: items).watches(now: Date(), knownTime: { library.watch(of: $0)?.watchedAt })
            historySyncAt = Date()
            historySyncFailed = false
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.historySyncedKey)
            return library.mergeAccountWatches(watches)
        } catch {
            historySyncFailed = true
            historySyncAt = Date()
            if case YouTubeError.signedOut = error { accountInboxSignedOut = true }
            MidgarLog.notice("The account's watch history could not be read: \(error)", category: .networking)
            return false
        }
    }

    private func accountHistoryPage(after token: String?) async throws -> YouTubeHistoryFeed {
        do {
            return try await YouTubeHistory(cookies: accountCookieJar(fresh: false)).feed(continuation: token)
        } catch YouTubeError.signedOut {
            return try await YouTubeHistory(cookies: accountCookieJar(fresh: true)).feed(continuation: token)
        }
    }

    private func feedEntries(fresh: Bool = false) async -> [WebEntry] {
        let channels = library.subscriptions
        let followed = Set(channels.map(\.id))
        if !fresh, let feed, feed.channels == followed, Date().timeIntervalSince(feed.at) < Self.feedLife { return feed.entries }
        if let running = feedTask { return await running.value.entries }
        let task = Task.detached(priority: .userInitiated) { await Self.readFeeds(of: channels) }
        feedTask = task
        let (entries, names) = await task.value
        feedTask = nil
        feed = (entries, Date(), followed)
        feedGeneration &+= 1
        keptFeed = nil
        inboxCache = nil
        unreadCache = nil
        library.refreshTitles(names)
        let file = Self.feedFile
        Task.detached(priority: .utility) {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(entries) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
        NotificationCenter.default.post(name: Self.notificationsDidChange, object: self)
        return entries
    }

    /// The feed's videos; its Shorts have a shelf and a player of their own (`subscriptionShortsAtHand`).
    private func visible(_ entries: [WebEntry]) -> [WebEntry] {
        entries.filter { !$0.isShort }
    }

    /// Reads every channel's feed and merges them, newest first, with each channel's name as its feed gives it now.
    private nonisolated static func readFeeds(of channels: [WebChannel]) async -> (entries: [WebEntry], names: [String: String]) {
        let batch = 16
        let read: @Sendable (WebChannel) async -> (String, WebFeed?) = { channel in
            guard let address = WebFeed.address(channelID: channel.id), let data = try? await WebArtwork.data(from: address, timeout: 10)
            else { return (channel.id, nil) }
            return (channel.id, WebFeed(atom: data))
        }
        let all = await withTaskGroup(of: (String, WebFeed?).self, returning: [(String, WebFeed?)].self) { group in
            var index = 0
            func addNext() {
                guard index < channels.count else { return }
                let channel = channels[index]
                index += 1
                group.addTask { await read(channel) }
            }
            for _ in 0..<min(batch, channels.count) { addNext() }
            var results: [(String, WebFeed?)] = []
            for await result in group {
                results.append(result)
                addNext()
            }
            return results
        }
        var entries: [WebEntry] = []
        var names: [String: String] = [:]
        for (id, feed) in all {
            guard let feed else { continue }
            entries += feed.entries
            if let name = feed.channel { names[id] = name }
        }
        let newestFirst = entries.sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
        return (Array(newestFirst.prefix(1200)), names)
    }

    // MARK: Beside yt-dlp

    /// The stretches of a YouTube video SponsorBlock's contributors marked; none for other sites or with it off.
    func sponsorSegments(for video: WebVideo) async -> [SponsorBlock.Segment] {
        guard WebSettings.sponsorMode != .off, video.site == "Youtube",
              let address = SponsorBlock.address(videoID: video.id, categories: WebSettings.sponsorCategories) else { return [] }
        guard let data = try? await WebArtwork.data(from: address, timeout: 6) else { return [] }
        return SponsorBlock.segments(for: video.id, in: data)
    }

    /// Fetches a subtitle track into the cache and returns the file, so mpv adds it without waiting on the network.
    func subtitleFile(_ subtitle: WebSubtitle, of video: WebVideo) async -> URL? {
        guard let address = URL(string: subtitle.url) else { return nil }
        let folder = AppPlatform.cachesDirectory.appendingPathComponent("web/subtitles", isDirectory: true)
        let name = "\(video.site)-\(video.id)-\(subtitle.id)".unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? Character($0) : "_" }
        let file = folder.appendingPathComponent(String(name) + "." + subtitle.format)
        if FileManager.default.fileExists(atPath: file.path) { return file }
        guard let data = try? await WebArtwork.data(from: address), !data.isEmpty else { return nil }
        let saved = await Task.detached(priority: .utility) { () -> Bool in
            guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return false }
            return (try? data.write(to: file, options: .atomic)) != nil
        }.value
        return saved ? file : nil
    }

    /// What the picker should aim for: the viewer's settings, HDR only on a screen that shows it, and surround only
    /// when the sound output takes more than stereo.
    func preferences(in window: Window?, surround: Bool, audioLanguage: String? = nil, excluded: Set<String> = []) -> WebPlaybackPreferences {
        WebPlaybackPreferences(maximumHeight: WebSettings.quality.maximumHeight, codec: WebSettings.codec,
                               allowsHDR: window?.displayColor?.isHDR ?? false, prefersSurround: surround, audioLanguage: audioLanguage,
                               excluded: excluded)
    }

    /// What to tell the viewer when yt-dlp could not answer.
    static func message(for error: any Error) -> String {
        guard let error = error as? YtDlpError else { return ConnectionError.message(for: error) }
        switch error {
        case .notInstalled:
            return String(localized: "yt-dlp isn’t installed. Install it with your package manager, then try again.",
                          comment: "Web video error: the open-source tool Crucible plays web video through is missing")
        case .botCheck:
            return String(localized: "The site asked to confirm you’re not a bot. Wait a while, or sign in with your browser’s cookies in Settings › Web Video.",
                          comment: "Web video error: the site blocked anonymous playback for now")
        case .signInRequired:
            return String(localized: "This video needs an account. Sign in with your browser’s cookies in Settings › Web Video.",
                          comment: "Web video error: private, members-only or age-restricted video")
        case .unavailable(let reason):
            return reason.isEmpty ? String(localized: "This video isn’t available.", comment: "Web video error") : reason
        case .rateLimited:
            return String(localized: "The site is limiting requests from this connection. Try again in a while.", comment: "Web video error: HTTP 429")
        case .unsupported:
            return String(localized: "yt-dlp doesn’t know how to play this link.", comment: "Web video error: unsupported site or address")
        case .network(let reason):
            return reason.isEmpty ? String(localized: "The site didn’t answer.", comment: "Web video error: network failure") : reason
        case .upcoming:
            return String(localized: "This video hasn’t started yet.", comment: "Web video error: a scheduled broadcast or premiere that has not begun")
        case .timedOut:
            return String(localized: "The site took too long to answer.", comment: "Web video error: yt-dlp ran out of time")
        case .malformed:
            return String(localized: "yt-dlp answered in a way Crucible couldn’t read. Updating yt-dlp usually fixes this.",
                          comment: "Web video error: unexpected output")
        case .failed(let reason), .cookiesUnreadable(let reason):
            return String(localized: "yt-dlp couldn’t read this video. Updating yt-dlp usually fixes this.\n\(reason)",
                          comment: "Web video error with yt-dlp's own message on the second line")
        }
    }
}
