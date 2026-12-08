import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln

/// What a panel is showing while it reads: nothing yet, the thing itself, or what went wrong.
enum WebWatchLoad<Value> {
    case idle
    case loading
    case loaded(Value)
    case failed(String)
}

/// The panels the watch bar opens, and what each one reads: the comments (a slower yt-dlp run of its own), the captions as
/// a transcript, and the channel's newest videos from its public feed. One view per panel is made the first time its sheet
/// opens and kept after, so switching between panels and a playhead tick cost nothing that is not shown.
@MainActor
final class WebWatchPanels {
    private(set) var entry: WebEntry?
    private(set) var video: WebVideo?
    private(set) var followed = false
    private(set) var avatar: String?

    var onSeek: ((Double) -> Void)?
    var onPlay: ((WebEntry) -> Void)?
    /// A right click on an Up Next row: its video, whether it is queued, and where to open the menu.
    var onUpNextMenu: ((WebEntry, Bool, Rect) -> Void)?
    var onFollow: (() -> Void)?
    var onOpenChannel: (() -> Void)?
    /// Something the account did (or could not do) in the comments, for the player to say.
    var onMessage: ((String) -> Void)?
    /// Delete was pressed on one of the viewer's comments, for the player to ask first.
    var onConfirmDeleteComment: ((WebComment) -> Void)?
    let commentActions = WebWatchCommentActions()
    /// A panel changed size, so the sheet holding it lays out again.
    var onSizeChange: (() -> Void)?
    /// What the panels read changed, so the open sheet takes its new detail.
    var onChange: (() -> Void)?

    private var comments: WebWatchLoad<[WebCommentThread]> = .idle
    private var transcript: WebWatchLoad<WebTranscript> = .idle
    private var channelVideos: [WebEntry] = []
    private var channelTried = false
    private var transcriptFollows = false
    private var showsAllComments = false
    private var views: [WebWatchLayout.Panel: View] = [:]
    private var commentsTask: Task<Void, Never>?
    private var transcriptTask: Task<Void, Never>?
    private var channelTask: Task<Void, Never>?
    private var position: Double = 0
    private var queueObserver: NSObjectProtocol?

    init() {
        commentActions.onChange = { [weak self] in
            (self?.views[.comments] as? WebWatchCommentsView)?.refreshActions()
        }
        commentActions.onMessage = { [weak self] message in self?.onMessage?(message) }
        queueObserver = NotificationCenter.default.addObserver(forName: WebPlayQueue.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshUpNext() }
        }
    }

    isolated deinit {
        queueObserver.map(NotificationCenter.default.removeObserver)
        commentsTask?.cancel()
        transcriptTask?.cancel()
        channelTask?.cancel()
    }

    /// The video the panels stand beside and whether the viewer follows its channel. `preloads` is whether the comments
    /// should be read before their sheet is asked for. What plays after it is the app's queue, which the panels follow.
    func show(_ entry: WebEntry, video: WebVideo?, isFollowing: Bool, avatar: String?, preloads: Bool) {
        let startedOver = self.entry?.id != entry.id
        let contentChanged = startedOver || self.video?.id != video?.id
        let followsChanged = followed != isFollowing || self.avatar != avatar
        self.entry = entry
        self.video = video
        followed = isFollowing
        self.avatar = avatar
        if startedOver {
            commentsTask?.cancel()
            transcriptTask?.cancel()
            channelTask?.cancel()
            comments = .idle
            transcript = .idle
            channelVideos = []
            channelTried = false
            channelTask = nil
            transcriptFollows = false
            showsAllComments = false
            position = 0
            if preloads { startComments() }
        }
        commentActions.show(entry, uploaderID: video?.channelID ?? entry.channelID)
        startChannel()
        if views[.transcript] != nil { startTranscript() }
        if contentChanged {
            applyAll()
        } else if followsChanged {
            refreshChannel()
        }
        if contentChanged || followsChanged { onChange?() }
    }

    func setFollowed(_ isFollowing: Bool, avatar: String?) {
        followed = isFollowing
        self.avatar = avatar
        refreshChannel()
        onChange?()
    }

    /// The playhead reaching the panels, for the transcript to light and follow.
    func update(position: Double) {
        self.position = position
        guard let view = views[.transcript] as? WebWatchTranscriptView else { return }
        view.position = position
    }

    /// Reads the comments before their sheet is asked for, as the bar is shown.
    func preloadComments() {
        startComments()
    }

    func tearDown() {
        commentsTask?.cancel()
        transcriptTask?.cancel()
        channelTask?.cancel()
    }

    // MARK: The views

    /// The view of one panel, made the first time it is asked for and kept after.
    func view(for panel: WebWatchLayout.Panel) -> View {
        if let view = views[panel] { return view }
        let view = makeView(for: panel)
        views[panel] = view
        apply(panel, to: view)
        return view
    }

    /// What the sheet's header says under a panel's name: how many comments, how many in the queue, which language.
    func detail(for panel: WebWatchLayout.Panel) -> String? {
        switch panel {
        case .comments:
            guard let count = video?.commentCount, count > 0 else { return nil }
            return Formatters.compactCount(count)
        case .upNext:
            let queued = WebPlayQueue.shared.entries.count
            if queued > 0 { return WebWatchCopy.queueTitle(queued) }
            return entry?.channel.map { WebWatchCopy.moreFrom($0) }
        case .transcript:
            return transcriptLanguage
        case .channel:
            return nil
        case .description:
            return nil
        }
    }

    private func makeView(for panel: WebWatchLayout.Panel) -> View {
        switch panel {
        case .comments:
            let view = WebWatchCommentsView()
            view.actions = commentActions
            view.onConfirmDelete = { [weak self] comment in self?.onConfirmDeleteComment?(comment) }
            view.onSeek = { [weak self] seconds in self?.onSeek?(seconds) }
            view.onShowMore = { [weak self] in
                self?.showsAllComments = true
                self?.refreshComments()
            }
            view.onSizeChange = { [weak self] in self?.onSizeChange?() }
            return view
        case .upNext:
            let view = WebWatchUpNextView()
            view.onPlay = { [weak self] entry in self?.onPlay?(entry) }
            view.onMenu = { [weak self] entry, queued, anchor in self?.onUpNextMenu?(entry, queued, anchor) }
            view.onRemove = { entry in WebPlayQueue.shared.remove(entry.id) }
            view.onClear = { WebPlayQueue.shared.removeAll() }
            view.onToggleAutoplay = { [weak self] in
                WebSettings.autoplay.toggle()
                self?.refreshUpNext()
            }
            view.onSizeChange = { [weak self] in self?.onSizeChange?() }
            return view
        case .description:
            let view = WebWatchDescriptionView()
            view.onSeek = { [weak self] seconds in self?.onSeek?(seconds) }
            view.onLink = { url in Browser.open(url) }
            view.onSizeChange = { [weak self] in self?.onSizeChange?() }
            return view
        case .transcript:
            let view = WebWatchTranscriptView()
            view.onSeek = { [weak self] seconds in self?.onSeek?(seconds) }
            view.onToggleFollow = { [weak self] in
                guard let self else { return }
                self.transcriptFollows.toggle()
                self.refreshTranscript()
                self.onChange?()
            }
            view.onSizeChange = { [weak self] in self?.onSizeChange?() }
            startTranscript()
            return view
        case .channel:
            let view = WebWatchChannelView()
            view.onFollow = { [weak self] in self?.onFollow?() }
            view.onOpen = { [weak self] in self?.onOpenChannel?() }
            view.onPlay = { [weak self] entry in self?.onPlay?(entry) }
            view.onSizeChange = { [weak self] in self?.onSizeChange?() }
            return view
        }
    }

    private func applyAll() {
        for (panel, view) in views { apply(panel, to: view) }
    }

    private func apply(_ panel: WebWatchLayout.Panel, to view: View) {
        switch panel {
        case .comments: applyComments(to: view)
        case .upNext: applyUpNext(to: view)
        case .description: applyDescription(to: view)
        case .transcript: applyTranscript(to: view)
        case .channel: applyChannel(to: view)
        }
    }

    private func applyComments(to view: View) {
        guard let view = view as? WebWatchCommentsView else { return }
        view.limit = showsAllComments ? Int.max : 10
        view.threads = commentsThreads
        switch comments {
        case .idle, .loading:
            view.show(WebWatchCopy.loadingComments, busy: true)
        case .failed(let message):
            view.show(message, tone: .error)
        case .loaded(let threads):
            let empty = video?.commentCount == 0 ? WebWatchCopy.commentsOff
                                                  : String(localized: "No comments.", comment: "A web video without comments")
            view.show(threads.isEmpty ? empty : nil)
        }
    }

    private func applyUpNext(to view: View) {
        guard let view = view as? WebWatchUpNextView else { return }
        let queued = WebPlayQueue.shared.entries.filter { $0.id != entry?.id }
        view.set(queued: queued, suggested: suggestions, suggestionsTitle: entry?.channel.map { WebWatchCopy.moreFrom($0) } ?? WebWatchCopy.suggestions,
                 autoplay: WebSettings.autoplay)
        view.show(queued.isEmpty && suggestions.isEmpty && channelTried && channelTask == nil ? WebWatchCopy.nothingNext : nil,
                  busy: queued.isEmpty && channelTask != nil)
    }

    private func applyDescription(to view: View) {
        guard let view = view as? WebWatchDescriptionView else { return }
        view.summary = video?.summary ?? ""
        view.facts = descriptionFacts
        view.chapters = video?.chapters.filter { $0.start > 0 } ?? []
        view.links = WebWatchLinks.inText(video?.summary ?? "")
    }

    private func applyTranscript(to view: View) {
        guard let view = view as? WebWatchTranscriptView else { return }
        view.follows = transcriptFollows
        switch transcript {
        case .idle, .loading:
            view.show(WebWatchCopy.loadingTranscript, busy: true)
        case .failed(let message):
            view.show(message, tone: .error)
        case .loaded(let read):
            view.cues = read.cues
            view.show(read.isEmpty ? WebWatchCopy.noTranscript : nil)
        }
        view.position = position
    }

    private func applyChannel(to view: View) {
        guard let view = view as? WebWatchChannelView else { return }
        if let entry { view.show(entry, video: video, avatar: avatar) }
        view.isFollowing = followed
        view.show(latest: Array(channelVideos.filter { $0.id != entry?.id }.prefix(6)))
    }

    private func refreshComments() {
        guard let view = views[.comments] else { return }
        applyComments(to: view)
        onChange?()
    }

    private func refreshTranscript() {
        guard let view = views[.transcript] else { return }
        applyTranscript(to: view)
    }

    private func refreshChannel() {
        guard let view = views[.channel] else { return }
        applyChannel(to: view)
    }

    func refreshUpNextNow() {
        refreshUpNext()
    }

    private func refreshUpNext() {
        guard let view = views[.upNext] else { return }
        applyUpNext(to: view)
        onChange?()
    }

    // MARK: Reading what the panels show

    private func startComments() {
        guard case .idle = comments, let address = entry?.url, !address.isEmpty else { return }
        comments = .loading
        if views[.comments] != nil { refreshComments() }
        commentsTask = Task { [weak self] in
            let outcome: Result<[WebCommentThread], any Error>
            do {
                let video = try await WebService.shared.videoWithComments(address)
                outcome = .success(WebCommentThread.threads(video.comments))
            } catch {
                outcome = .failure(error)
            }
            guard let self, !Task.isCancelled else { return }
            switch outcome {
            case .success(let threads):
                self.comments = .loaded(threads)
            case .failure(let error):
                self.comments = .failed(WebService.message(for: error))
            }
            self.refreshComments()
        }
    }

    private func startTranscript() {
        guard case .idle = transcript, let video else { return }
        guard let track = Self.transcriptTrack(of: video) else {
            transcript = .loaded(WebTranscript(cues: []))
            refreshTranscript()
            return
        }
        transcript = .loading
        transcriptTask = Task { [weak self] in
            let outcome: Result<WebTranscript, any Error>
            do {
                guard let file = await WebService.shared.subtitleFile(track, of: video),
                      let text = try? String(contentsOf: file, encoding: .utf8) else { throw YtDlpError.malformed }
                outcome = .success(WebTranscript(text: text))
            } catch {
                outcome = .failure(error)
            }
            guard let self, !Task.isCancelled else { return }
            switch outcome {
            case .success(let read):
                self.transcript = .loaded(read)
            case .failure(let error):
                self.transcript = .failed(WebService.message(for: error))
            }
            self.refreshTranscript()
        }
    }

    /// The captions a transcript reads: the publisher's own in the video's language, else the automatic one in it, else
    /// whatever the video has.
    private static func transcriptTrack(of video: WebVideo) -> WebSubtitle? {
        guard !video.isLive else { return nil }
        let spoken = video.language
        return video.subtitles.first { !$0.isAutomatic && $0.language == spoken }
            ?? video.subtitles.first { $0.isAutomatic && $0.isOriginal }
            ?? video.subtitles.first { !$0.isAutomatic }
            ?? video.subtitles.first
    }

    private func startChannel() {
        guard let channelID = entry?.channelID ?? video?.channelID, !channelTried else { return }
        channelTried = true
        channelTask = Task { [weak self] in
            let videos = await WebService.shared.channelVideos(channelID: channelID)
            guard let self, !Task.isCancelled else { return }
            self.channelTask = nil
            self.channelVideos = videos
            self.refreshUpNext()
        }
    }

    private var commentsThreads: [WebCommentThread] {
        if case .loaded(let threads) = comments { return threads }
        return []
    }

    /// What Up Next offers after the queue, and Autoplay plays when it runs out: the channel's newest videos, less the one
    /// playing, those queued and those finished.
    var suggestions: [WebEntry] {
        let library = WebService.shared.library
        let queued = Set(WebPlayQueue.shared.entries.map(\.id))
        return channelVideos.filter { $0.id != entry?.id && !queued.contains($0.id) && library.watch(of: $0.id)?.isFinished != true }
    }

    private var descriptionFacts: String? {
        guard let entry, let video else { return nil }
        var parts: [String] = []
        if let likes = video.likeCount, likes > 0 {
            parts.append(String(localized: "\(Formatters.compactCount(likes)) likes", comment: "How many liked a web video, as in \"12K likes\""))
        }
        if let facts = WebFormatting.facts(entry) { parts.append(facts) }
        if let duration = video.duration, duration > 0, !video.isLive { parts.append(Formatters.timestamp(duration)) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var transcriptLanguage: String? {
        guard let video, let track = Self.transcriptTrack(of: video) else { return nil }
        return Locale.current.localizedString(forLanguageCode: track.language)?.capitalized ?? track.language
    }
}
