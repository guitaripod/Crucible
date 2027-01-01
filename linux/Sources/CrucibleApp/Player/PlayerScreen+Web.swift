import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// A web video handed to the player.
struct WebPlayback {
    var entry: WebEntry
    /// The moment to start at when a link names one; otherwise the video carries on where the viewer left it.
    var start: Double?
    /// The file a downloaded video plays from, without asking its site anything.
    var localPath: String?
}

/// The web side of one player: what yt-dlp said of the video, what the viewer chose from it, and what goes with it.
@MainActor
final class WebSession {
    var playback: WebPlayback
    var video: WebVideo?
    var selection: WebSelection?
    /// The quality the viewer picked, or nil while the picker chooses.
    var chosenQuality: WebQuality?
    var audioLanguage: String?
    /// The subtitle tracks offered, in menu order; a track's stream id is its place here, from 1.
    var subtitles: [WebSubtitle] = []
    var chosenSubtitle: Int?
    var sponsor: [SponsorBlock.Segment] = []
    var stills: WebStoryboardLoader?
    var savedPosition: Double = -1
    /// The seconds played in this viewing, and the seconds played before it of a video begun earlier, which with where the
    /// playhead was last seen make the time the History counts as watched.
    var played: Double = 0
    var playedBase: Double?
    var lastPlayedPosition: Double?
    /// What this viewing tells the account's own history, once the viewer asked for that and the video is one it keeps.
    var report: WebWatchReport?
    var reportAsked = false
    /// When yt-dlp was last asked again because the streams it named failed.
    var refreshedAt: ContinuousClock.Instant?
    /// The streams that failed to play since yt-dlp was last asked, which the picker leaves out.
    var failed: Set<String> = []
    /// Waits for the site to start serving the chosen streams.
    var loadTask: Task<Void, Never>?
    /// Set from handing mpv a file until that file is open. mpv reports the file it puts aside for another quality, language
    /// or the sound alone as ended, which is not the video ending.
    var isReplacing = false
    /// Whether only the sound plays, by the viewer's choice, with the video's thumbnail where the picture would be.
    var soundOnly = false
    var poster: ArtworkView?
    var sponsorTask: Task<Void, Never>?
    var subtitleTask: Task<Void, Never>?
    /// The loader following a broadcast's caption playlist, when the chosen subtitle is one.
    var liveCaptions: WebLiveCaptions?
    /// The file the live caption document was last written to, and whether mpv has it added.
    var liveCaptionFile: URL?
    var liveCaptionAdded = false
    /// How far playback trails a broadcast's live edge, across the pauses and the seeks since it last went live.
    var liveRewind = WebLiveRewind()
    /// Whether a broadcast whose stream stopped has already been asked of again, so a failing one cannot ask forever.
    var liveEndedRefresh = false
    /// The broadcast's live chat beside the picture, while the video has one (`PlayerScreen+LiveChat`).
    var liveChat: WebLiveChatPanel?
    /// Whether the live chat is the player's to show, as the viewer last left it.
    var liveChatShown = true
    /// The chat's saved arrangement, read when the panel is set up and kept as the viewer drags its divider.
    var liveChatSettings = WebSettings.liveChatSettings
    /// Where the chat stood in the last layout, so a drag knows which dock it moves.
    var liveChatPlace: WebLiveChatLayout.Place?
    /// Whether a drag of the divider is under way, holding the dock it began on until it ends.
    var liveChatResizing = false

    init(playback: WebPlayback) {
        self.playback = playback
    }
}

/// The player playing a video from the web: yt-dlp names the streams, the picker chooses the picture and the sound, mpv
/// plays them as one title, and the rest of the player (chapters, skips, menus, Stream Info, Match Content) reads them
/// through the same `ResolvedStream` a Plex title has. Progress is kept in the viewer's own library, never on a site.
extension PlayerScreen {
    func startWeb() {
        guard let web else { return }
        setUpWatchRoom()
        transport.isChannelLive = false
        transport.onGoLive = { [weak self] in
            self?.viewerActed()
            self?.goLive()
        }
        if let path = web.playback.localPath, FileManager.default.fileExists(atPath: path) {
            openDownload(at: path)
        } else {
            resolveWeb()
        }
    }

    /// Plays a downloaded video from its file, carrying on where the viewer left it; nothing is asked of its site.
    private func openDownload(at path: String) {
        guard let web else { return }
        let file = URL(fileURLWithPath: path)
        let entry = web.playback.entry
        loadWebArtworkForMediaControls(entry)
        stream = ResolvedStream(url: file, isDirectPlay: true, sessionId: "", subtitles: [], audioTracks: [], markers: [])
        segments = []
        streamOffset = 0
        prepareForWebFile()
        player?.load(file, start: web.playback.start ?? WebService.shared.library.resumePosition(of: entry.id))
        player?.setPaused(false)
        ScreenAwake.hold(true, in: window)
        MidgarLog.notice("Playing a downloaded web video", category: .playback)
    }

    /// Hands mpv what the viewer set for subtitles, speed, sync and the screen before a web file opens.
    private func prepareForWebFile() {
        player?.set("sub-scale", String(format: "%.2f", Double(Preferences.subtitleSize.rawValue) / 100))
        player?.set("speed", String(speed))
        loadTweaks()
        applyDisplay()
        reapplyLoop()
    }

    /// Asks yt-dlp for the video and plays it from `position` (by default the link's start or where the viewer left it).
    func resolveWeb(fresh: Bool = false, at position: Double? = nil, paused: Bool = false) {
        guard let web else { return }
        let address = web.playback.entry.url
        resolveTask?.cancel()
        resolveTask = Task { [weak self] in
            do {
                let video = try await WebService.shared.video(address, fresh: fresh)
                guard let self, !Task.isCancelled, !self.closed else { return }
                self.openWeb(video, at: position, paused: paused)
            } catch YtDlpError.upcoming(let wait) {
                guard let self, !Task.isCancelled, !self.closed else { return }
                self.presentUpcoming(web.playback.entry, startsAt: wait.map { Date().addingTimeInterval($0) })
            } catch {
                guard let self, !Task.isCancelled, !self.closed else { return }
                MidgarLog.error("Reading a web video failed: \(error)", category: .playback)
                self.presentFailure(WebService.message(for: error), retry: { [weak self] in self?.resolveWeb(fresh: true, at: position, paused: paused) })
            }
        }
    }

    /// Chooses the video's streams and hands them to mpv. The first time, and when the video or its broadcast state
    /// changes, the storyboard, the subtitles on offer and SponsorBlock's stretches are set up too; later calls (another
    /// quality or language, a retry) keep those.
    func openWeb(_ video: WebVideo, at requested: Double?, paused: Bool) {
        guard let web else { return }
        if video.liveStatus == .upcoming {
            presentUpcoming(WebEntry(video), startsAt: video.scheduledStart)
            return
        }
        dismissUpcoming()
        let differentVideo = web.video?.id != video.id
        let changed = differentVideo || web.video?.liveStatus != video.liveStatus
        if differentVideo { stopLiveSubtitle() }
        if changed || video.isLive {
            let chosen = differentVideo ? nil : web.chosenSubtitle.flatMap { web.subtitles.indices.contains($0 - 1) ? web.subtitles[$0 - 1].id : nil }
            web.subtitles = video.subtitles.filter { !$0.isAutomatic || $0.isOriginal || $0.isLive }
            web.chosenSubtitle = chosen.flatMap { id in web.subtitles.firstIndex(where: { $0.id == id }).map { $0 + 1 } }
        }
        if changed {
            web.sponsorTask?.cancel()
            web.sponsor = []
            segments = []
            web.stills = nil
            transport.still = nil
            if !video.isLive, let loader = WebStoryboardLoader(video: video, window: window) {
                loader.onChange = { [weak self] in self?.transport.setNeedsDisplay() }
                web.stills = loader
                transport.still = { [weak loader] time in loader?.still(at: time) }
            }
            if !video.isLive { loadSponsorSegments(for: video) }
            let entry = WebEntry(video)
            preroll?.update(title: entry.title, subtitle: entry.channel, posterPath: WebArtwork.url(entry.thumbnailCandidates)?.absoluteString)
            loadWebArtworkForMediaControls(entry)
        }
        web.video = video
        if video.isLive {
            if changed {
                showWebLive(video)
            } else {
                transport.isChannelLive = false
                web.liveRewind = WebLiveRewind()
                transport.behindLive = 0
            }
            setUpLiveChat(for: video)
        } else {
            hideWebLive()
            tearDownLiveChat()
        }
        updateWatchRoom()
        var preferences = WebService.shared.preferences(in: window, surround: !spdifCodecs.isEmpty, audioLanguage: web.audioLanguage, excluded: web.failed)
        preferences.soundOnly = web.soundOnly
        guard let selection = WebFormatPicker.pick(from: video, preferences: preferences, quality: web.chosenQuality), let plan = WebPlaybackPlan(selection) else {
            presentFailure(String(localized: "yt-dlp found nothing to play in this video.", comment: "Web video error: no stream without protection"), retry: nil)
            return
        }
        web.selection = selection
        let start = video.isLive ? 0 : (requested ?? web.playback.start ?? WebService.shared.library.resumePosition(of: video.id))
        let resolved = webStream(of: video, selection: selection)
        stream = resolved
        segments = resolved.segments
        streamOffset = 0
        transport.title = video.title
        transport.chapterMarks = ChapterList.playable(resolved.chapters).map(\.startSecs)
        prepareForWebFile()
        videoView?.isHidden = selection.video == nil
        showWebPoster(selection.video == nil ? WebEntry(video) : nil)
        infoPanel?.update(infoContent)
        web.loadTask?.cancel()
        let wait = min(selection.readyAt?.timeIntervalSinceNow ?? 0, 10)
        guard wait > 0.05 else {
            load(plan, of: video, from: start, paused: paused)
            return
        }
        MidgarLog.notice("The site serves these streams in \(String(format: "%.1f", wait)) s; waiting", category: .playback)
        web.loadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(wait * 1000) + 200))
            guard let self, !Task.isCancelled, !self.closed else { return }
            self.load(plan, of: video, from: start, paused: paused)
        }
    }

    /// Hands the chosen streams to mpv. A broadcast keeps twenty seconds read ahead and reconnects when its stream drops,
    /// as live streams do now and then, instead of ending.
    private func load(_ plan: WebPlaybackPlan, of video: WebVideo, from start: Double, paused: Bool) {
        web?.isReplacing = true
        player?.set("user-agent", plan.userAgent ?? WebArtwork.userAgent)
        if video.isLive {
            setSpeed(1)
            player?.load(location: plan.location, start: -1, headers: plan.headers, options: Self.liveWebOptions)
        } else {
            player?.load(location: plan.location, start: start, headers: plan.headers)
        }
        player?.setPaused(paused)
        if let stream { engageMatchContent(stream) }
        matchedFullscreen = window?.isFullscreen ?? false
        ScreenAwake.hold(true, in: window)
        let transport = plan.selection.video?.isProgressive == false ? "segments" : "one file"
        let quality = plan.selection.quality?.label ?? (plan.selection.video == nil ? "sound only" : "its one quality")
        let kind = video.isLive ? "a live web video" : "a web video"
        MidgarLog.notice("Playing \(kind) from \(video.site) at \(quality) (\(transport)) from \(Int(start)) s",
                         category: .playback)
    }

    private static let liveWebOptions: KeyValuePairs<String, String> = [
        "cache": "yes",
        "cache-pause": "yes",
        "demuxer-readahead-secs": "20",
        "stream-lavf-o": "reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=4",
    ]

    /// Once mpv has the file open: the chosen subtitle is added again (a reload drops what was added beside the last
    /// one), and the frame rate mpv read from the file replaces the site's rounded one for Match Content. A broadcast
    /// that opened has not failed, so a later end may ask yt-dlp again.
    func settleWebTracks() {
        web?.isReplacing = false
        guard let web, let video = web.video, let selection = web.selection else { return }
        if video.isLive {
            web.liveEndedRefresh = false
            web.liveCaptionAdded = false
        }
        if selection.video == nil { revealPicture() }
        showWebSubtitle()
        guard let measured = player?.get("container-fps").flatMap(Double.init), measured > 0, let declared = selection.video?.frameRate,
              abs(measured - declared) > 0.005, abs(measured - declared) < 1 else { return }
        let corrected = webStream(of: video, selection: selection, frameRate: measured)
        stream = corrected
        if let window, window.isFullscreen, !isMini { engageMatchContent(corrected) }
    }

    // MARK: Live

    /// Puts a broadcast on the transport as LIVE, with how many people are watching now, and counts how far playback
    /// trails the live edge from here.
    private func showWebLive(_ video: WebVideo) {
        guard let web else { return }
        web.liveRewind = WebLiveRewind()
        web.liveEndedRefresh = false
        speed = 1
        transport.behindLive = 0
        transport.isChannelLive = false
        transport.live = Self.liveAiring(of: video)
    }

    /// Takes a broadcast off the transport and its behind-live count with it, so the next video opens ordinary.
    private func hideWebLive() {
        guard let web else { return }
        web.liveRewind = WebLiveRewind()
        web.liveEndedRefresh = false
        transport.behindLive = 0
        transport.isChannelLive = false
        transport.live = nil
    }

    /// A broadcast as the transport's LIVE header shows it: its channel, its title, and how many people are watching now.
    private static func liveAiring(of video: WebVideo) -> TransportView.LiveAiring {
        TransportView.LiveAiring(channel: video.channel ?? WebFormatting.siteName(video.site), tags: [], title: video.title,
                                 detail: video.concurrentViewCount.map(Self.webViewers))
    }

    /// "3.4K watching" for a broadcast's viewer count.
    static func webViewers(_ count: Int) -> String {
        String(localized: "\(Formatters.compactCount(count)) watching", comment: "How many people are watching a live broadcast now, as in \"3.4K watching\"")
    }

    // MARK: The stream as the player reads it

    /// The video as the `ResolvedStream` the rest of the player works from: playing directly, with the site's chapters,
    /// SponsorBlock's stretches as skip markers, and the languages and subtitles on offer as streams.
    private func webStream(of video: WebVideo, selection: WebSelection, frameRate: Double? = nil) -> ResolvedStream {
        let languages = WebFormatPicker.audioLanguages(of: video)
        var audio: [PlexStream] = []
        var playing: Int?
        if languages.isEmpty {
            audio = [Self.audioStream(id: 1, format: selection.audio ?? selection.video, language: selection.audio?.language ?? video.language, original: false)].compactMap { $0 }
            playing = audio.first?.id
        } else {
            for (index, language) in languages.enumerated() {
                let isPlaying = language.code == selection.audio?.language
                if isPlaying { playing = index + 1 }
                if let stream = Self.audioStream(id: index + 1, format: isPlaying ? selection.audio : nil, language: language.code, original: language.isOriginal) {
                    audio.append(stream)
                }
            }
        }
        let subtitles = (web?.subtitles ?? []).enumerated().compactMap { Self.subtitleStream($1, id: $0 + 1) }
        let storyboard = WebStoryboardLoader.preferred(in: video)
        let chapters = video.chapters.enumerated().map { index, chapter in
            var still: String?
            if let storyboard, let found = storyboard.still(at: chapter.start) { still = WebArtwork.still(found, of: storyboard) }
            return PlexChapter(index: index + 1, tag: chapter.title, startTimeOffset: Int(chapter.start * 1000), endTimeOffset: Int(chapter.end * 1000), thumb: still)
        }
        return ResolvedStream(url: URL(string: video.pageURL) ?? URL(fileURLWithPath: "/"), isDirectPlay: true, sessionId: "", subtitles: subtitles,
                              audioTracks: audio, markers: [], media: Self.media(of: selection, frameRate: frameRate), chapters: chapters,
                              chosenSubtitleId: web?.chosenSubtitle, chosenAudioStreamId: playing,
                              segments: (web?.sponsor ?? []).map(Self.marker))
    }

    /// Builds one of Core's server records from the fields it would decode, so web streams need no initializer of their
    /// own in the code the Apple apps share.
    private static func record<Record: Decodable>(_ type: Record.Type, _ fields: [String: Any]) -> Record? {
        guard let data = try? JSONSerialization.data(withJSONObject: fields) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func languageName(_ code: String?) -> String? {
        guard let code, !code.isEmpty else { return nil }
        return Formatters.displayLocale.localizedString(forIdentifier: code) ?? code
    }

    private static func audioStream(id: Int, format: WebFormat?, language: String?, original: Bool) -> PlexStream? {
        var title = languageName(language) ?? String(localized: "Original", comment: "Web video audio track whose language the site does not say")
        if original { title = String(localized: "\(title), original", comment: "Web video audio track in the language the video was made in, as in \"English, original\"") }
        var fields: [String: Any] = ["id": id, "streamType": 2, "displayTitle": title]
        if let language { fields["languageTag"] = language }
        if let format {
            if let codec = format.audioFamily, codec != .other { fields["codec"] = codec.rawValue }
            if let channels = format.audioChannels { fields["channels"] = channels }
            if let bitrate = format.audioBitrate ?? (format.hasVideo ? nil : format.bitrate) { fields["bitrate"] = Int(bitrate) }
        }
        return record(PlexStream.self, fields)
    }

    private static func subtitleStream(_ subtitle: WebSubtitle, id: Int) -> PlexStream? {
        var title = languageName(subtitle.language) ?? subtitle.name ?? subtitle.language
        if subtitle.isAutomatic {
            title = String(localized: "\(title), auto-generated", comment: "Web video subtitle made by the site from the speech, as in \"English, auto-generated\"")
        }
        return record(PlexStream.self, ["id": id, "streamType": 3, "codec": subtitle.format, "languageTag": subtitle.language, "displayTitle": title, "key": "web"])
    }

    /// The chosen streams as a server's media record, which Stream Info and Match Content read the picture from.
    private static func media(of selection: WebSelection, frameRate: Double?) -> PlexMedia? {
        var fields: [String: Any] = ["id": 1]
        var streams: [[String: Any]] = []
        if let picture = selection.video, picture.videoCodec != nil {
            let codec = picture.videoFamily.flatMap { $0 == .other ? nil : $0.displayName } ?? picture.videoCodec ?? ""
            var video: [String: Any] = ["id": 1, "streamType": 1, "codec": codec]
            if let rate = frameRate ?? picture.frameRate { video["frameRate"] = rate }
            if picture.isHDR {
                video["colorTrc"] = picture.dynamicRange?.contains("HLG") == true ? "arib-std-b67" : "smpte2084"
                video["bitDepth"] = 10
            }
            streams.append(video)
            fields["videoCodec"] = codec
            if let width = picture.width { fields["width"] = width }
            if let height = picture.height { fields["height"] = height }
            if let container = picture.container { fields["container"] = container }
        }
        let rate = [selection.video, selection.audio].compactMap { $0?.bitrate }.reduce(0, +)
        if rate > 0 { fields["bitrate"] = Int(rate) }
        fields["Part"] = [["id": 1, "key": "", "Stream": streams]]
        return record(PlexMedia.self, fields)
    }

    // MARK: SponsorBlock

    private func loadSponsorSegments(for video: WebVideo) {
        web?.sponsorTask = Task { [weak self] in
            let found = await WebService.shared.sponsorSegments(for: video)
            guard let self, !Task.isCancelled, !self.closed, let web = self.web, !found.isEmpty else { return }
            web.sponsor = found
            self.segments = found.map(Self.marker)
            if let video = web.video, let selection = web.selection { self.stream = self.webStream(of: video, selection: selection) }
            MidgarLog.notice("SponsorBlock marks \(found.count) stretches of this video", category: .playback)
        }
    }

    /// A SponsorBlock stretch as the kind of skip marker nearest it: promotion of any kind is a commercial, and an
    /// outro is an ending, which is skipped like any stretch instead of handing over to Up Next as credits do.
    private static func marker(_ segment: SponsorBlock.Segment) -> SkipMarker {
        let kind: SkipMarker.Kind
        switch segment.category {
        case .sponsor, .selfPromotion, .interaction, .filler, .offTopicMusic: kind = .commercial
        case .intro: kind = .intro
        case .outro: kind = .ending
        case .preview, .hook: kind = .preview
        }
        return SkipMarker(kind: kind, startSecs: segment.start, endSecs: segment.end)
    }

    /// Whether `segment` is skipped on its own, offered or left alone: a Plex title's stretches follow its show's or movie's
    /// own rules over Settings › Playback › Skipping, a web video's the SponsorBlock setting.
    func skipDecision(for segment: SkipMarker) -> SkipDecision {
        guard web != nil else {
            let kind = SkipKind(segment.kind)
            return SkipDecision.decide(Together.skipping(titleRules.mode(for: kind, settings: SkipSettings.mode(for: kind))), for: segment, titlesBefore: run.titlesBefore)
        }
        switch WebSettings.sponsorMode {
        case .automatic: return segment.isCredits ? .offer : .skip
        case .offer: return .offer
        case .off: return .ignore
        }
    }

    /// What the skip button says for `segment`: SponsorBlock's own name for a web video's stretch.
    func skipTitle(of segment: SkipMarker) -> String {
        guard let category = web?.sponsor.first(where: { $0.start == segment.startSecs && $0.end == segment.endSecs })?.category else { return segment.title }
        switch category {
        case .sponsor: return String(localized: "Skip Sponsor", comment: "Player button that jumps past a paid promotion in a web video")
        case .selfPromotion: return String(localized: "Skip Promotion", comment: "Player button that jumps past a channel promoting its own things")
        case .interaction: return String(localized: "Skip Reminder", comment: "Player button that jumps past a reminder to like and subscribe")
        case .outro: return String(localized: "Skip Outro", comment: "Player button that jumps past a web video's end cards")
        case .filler, .offTopicMusic: return String(localized: "Skip Ahead", comment: "Player button that jumps past a stretch off the video's subject")
        case .intro, .preview, .hook: return segment.title
        }
    }

    // MARK: Choices

    /// Another language to hear is another sound stream, so the video is opened again where it is; a subtitle is
    /// fetched and shown beside the picture.
    func chooseWeb(track id: Int?, audio: Bool) {
        guard let web, let video = web.video else { return }
        if audio {
            let languages = WebFormatPicker.audioLanguages(of: video)
            guard let id, languages.indices.contains(id - 1), languages[id - 1].code != web.selection?.audio?.language else { return }
            web.audioLanguage = languages[id - 1].code
            openWeb(video, at: position, paused: player?.state.isPaused ?? false)
            return
        }
        subtitlesTurnedOff = id == nil
        if let id { lastChosenSubtitle = id }
        borrowedSubtitle = nil
        web.chosenSubtitle = id
        showWebSubtitle()
        if let selection = web.selection { stream = webStream(of: video, selection: selection) }
        infoPanel?.update(infoContent)
    }

    /// Shows the chosen subtitle, fetching its file first, or none.
    private func showWebSubtitle() {
        guard let web, let video = web.video else { return }
        web.subtitleTask?.cancel()
        guard let id = web.chosenSubtitle, web.subtitles.indices.contains(id - 1) else {
            stopLiveSubtitle()
            player?.setSubtitleTrack(nil)
            return
        }
        let subtitle = web.subtitles[id - 1]
        guard !subtitle.isLive else {
            showLiveSubtitle(subtitle, of: video)
            return
        }
        stopLiveSubtitle()
        web.subtitleTask = Task { [weak self] in
            let file = await WebService.shared.subtitleFile(subtitle, of: video)
            guard let self, !Task.isCancelled, !self.closed, self.web?.chosenSubtitle == id else { return }
            guard let file else {
                self.say(String(localized: "Those subtitles couldn’t be loaded", comment: "Player message: a web video's subtitle file failed to download"),
                         symbol: "captions.bubble")
                return
            }
            self.player?.command(["sub-add", file.path, "cached", Self.languageName(subtitle.language) ?? subtitle.language, subtitle.language])
        }
    }

    // MARK: Live captions

    /// Shows a broadcast's caption playlist: a loader follows the playlist and mpv is handed the document it writes, so
    /// the captions keep arriving as the broadcast goes on. An already loaded track is added again after a player reload.
    private func showLiveSubtitle(_ subtitle: WebSubtitle, of video: WebVideo) {
        guard let web else { return }
        if let loader = web.liveCaptions, loader.track.url == subtitle.url {
            if !web.liveCaptionAdded, let file = web.liveCaptionFile { addLiveCaption(file, of: subtitle) }
            return
        }
        web.liveCaptions?.stop()
        let loader = WebLiveCaptions(track: subtitle, of: video)
        loader.cache = { [weak self] in self?.player?.cacheTimestamps }
        loader.onChange = { [weak self, weak loader] file in
            self?.liveCaptionChanged(file, of: subtitle, from: loader)
        }
        loader.onFailure = { [weak self] in
            self?.say(String(localized: "Those subtitles couldn’t be loaded", comment: "Player message: a web video's subtitle file failed to download"),
                     symbol: "captions.bubble")
        }
        web.liveCaptions = loader
        web.liveCaptionFile = nil
        web.liveCaptionAdded = false
        loader.start()
    }

    /// A live caption document was written: mpv adds it the first time and reloads it as it changes, unless the viewer
    /// has chosen another track or a newer loader has taken this one's place.
    private func liveCaptionChanged(_ file: URL, of subtitle: WebSubtitle, from loader: WebLiveCaptions?) {
        guard let web, let loader, web.liveCaptions === loader,
              let index = web.subtitles.firstIndex(where: { $0.id == subtitle.id }), web.chosenSubtitle == index + 1
        else { return }
        guard web.liveCaptionAdded else {
            addLiveCaption(file, of: subtitle)
            return
        }
        player?.commandLater(["sub-reload"])
        web.liveCaptionFile = file
    }

    /// Hands mpv a live caption file as the chosen subtitle, which it then reloads as the broadcast writes more.
    private func addLiveCaption(_ file: URL, of subtitle: WebSubtitle) {
        guard let web, let player,
              player.command(["sub-add", file.path, "select", Self.languageName(subtitle.language) ?? subtitle.language, subtitle.language]) == 0
        else { return }
        web.liveCaptionAdded = true
        web.liveCaptionFile = file
    }

    /// Stops following a broadcast's caption playlist and forgets the file it wrote.
    private func stopLiveSubtitle() {
        web?.liveCaptions?.stop()
        web?.liveCaptions = nil
        web?.liveCaptionFile = nil
        web?.liveCaptionAdded = false
    }

    /// Plays on in `quality`, or in what the picker chooses with nil.
    func setWebQuality(_ quality: WebQuality?) {
        guard let web, let video = web.video, web.chosenQuality != quality || web.soundOnly else { return }
        web.soundOnly = false
        web.chosenQuality = quality
        openWeb(video, at: position, paused: player?.state.isPaused ?? false)
        let label = web.selection?.quality?.label ?? ""
        say(String(localized: "Quality \(label)", comment: "Player message after changing a web video's quality, as in \"Quality 1080p60\""), symbol: "sparkles.tv")
    }

    /// The Quality menu: Automatic with what it chose, then every quality the video has, then Sound Only.
    func webQualityEntries() -> [ContextMenuView.Entry] {
        guard let web, let video = web.video else { return [] }
        let playing = web.selection?.quality
        var entries: [ContextMenuView.Entry] = [.action(ContextMenuView.Action(
            String(localized: "Automatic", comment: "Web video quality menu: Crucible picks"), detail: web.chosenQuality == nil ? playing?.label : nil,
            isChecked: web.chosenQuality == nil && !web.soundOnly) { [weak self] in self?.setWebQuality(nil) })]
        entries.append(.separator)
        entries += WebFormatPicker.qualities(of: video).map { quality in
            .action(ContextMenuView.Action(quality.label, isChecked: web.chosenQuality == quality && !web.soundOnly) { [weak self] in self?.setWebQuality(quality) })
        }
        entries.append(.separator)
        entries.append(.action(ContextMenuView.Action(Self.soundOnlyTitle, detail: String(localized: "No picture is fetched", comment: "Player menu: what Sound Only does"),
                                                      isChecked: web.soundOnly) { [weak self] in self?.setWebSoundOnly(!web.soundOnly) }))
        return entries
    }

    static var soundOnlyTitle: String { String(localized: "Sound Only", comment: "Player menu: play a web video's sound without its picture") }

    /// Plays on with the sound alone, or with the picture again.
    func setWebSoundOnly(_ on: Bool) {
        guard let web, let video = web.video, web.soundOnly != on else { return }
        web.soundOnly = on
        openWeb(video, at: position, paused: player?.state.isPaused ?? false)
        say(on ? Self.soundOnlyTitle : String(localized: "Quality \(web.selection?.quality?.label ?? "")", comment: "Player message after changing a web video's quality, as in \"Quality 1080p60\""),
            symbol: on ? "waveform" : "sparkles.tv")
    }

    /// Shows `entry`'s thumbnail where the picture would be while only the sound plays, or takes it away for nil. The
    /// picture's own view is hidden meanwhile (`openWeb`): mpv takes its video output down for a file without a picture,
    /// and asking it to draw then crashes it.
    private func showWebPoster(_ entry: WebEntry?) {
        guard let web else { return }
        guard let entry else {
            web.poster?.removeFromSuperview()
            web.poster = nil
            return
        }
        let poster = web.poster ?? ArtworkView()
        poster.source = WebArtwork.source(for: entry)
        if poster.superview == nil { insertSubview(poster, below: transport) }
        poster.frame = bounds
        web.poster = poster
    }

    /// The Quality row of the player's menu for a web video with more than one quality.
    func webQualitySubmenu() -> ContextMenuView.Entry? {
        guard let web, let video = web.video, !WebFormatPicker.qualities(of: video).isEmpty else { return nil }
        return .submenu(String(localized: "Quality", comment: "Player menu: a web video's picture quality"),
                        detail: web.soundOnly ? Self.soundOnlyTitle : web.selection?.quality?.label, symbol: "sparkles.tv") {
            [weak self] in self?.webQualityEntries() ?? []
        }
    }

    // MARK: Progress

    /// Keeps where the viewer is in the video, every ten seconds of it and when the player closes.
    func saveWebProgress(force: Bool = false) {
        guard let web, web.video?.isLive != true, web.video != nil || web.playback.localPath != nil, let state = player?.state, state.duration > 0,
              state.videoWidth > 0 || state.position > 1 else { return }
        let now = position
        guard now > 1, force || abs(now - web.savedPosition) >= 10 else { return }
        web.savedPosition = now
        let library = WebService.shared.library
        let entry = web.video.map(WebEntry.init) ?? web.playback.entry
        if web.playedBase == nil {
            web.playedBase = library.watch(of: entry.id).map { $0.isFinished ? 0 : ($0.played ?? $0.position) } ?? 0
        }
        library.record(entry, position: now, duration: duration, played: (web.playedBase ?? 0) + web.played)
    }

    /// Adds what the playhead moved on by since the last look to the time played, unless it jumped (a seek) or stood still.
    /// A broadcast plays on at the live edge, where the playhead is no measure of what was watched.
    func trackWebPlayed() {
        guard let web, let state = player?.state, !state.isPaused, !state.isSeeking, !web.isReplacing, web.video?.isLive != true,
              state.duration > 0 else { return }
        let now = position
        if let last = web.lastPlayedPosition, now > last, now - last <= 3 { web.played += now - last }
        web.lastPlayedPosition = now
    }

    /// Tells the account's own history where the viewer is, when they asked for that: it hears of the video a few seconds
    /// into it, as it goes and when the viewer leaves.
    func reportWebWatch() {
        guard let web, web.video?.isLive != true, !web.isReplacing, let state = player?.state, state.duration > 0,
              state.videoWidth > 0 || state.position > 1 else { return }
        if !web.reportAsked {
            web.reportAsked = true
            web.report = WebService.shared.accountHistory.report(of: web.video.map(WebEntry.init) ?? web.playback.entry, startingAt: position)
        }
        web.report?.observe(position: position, isPaused: state.isPaused)
    }

    /// The web side of closing: the last position is kept, and the account's own history hears where the viewer stopped.
    func closeWeb() {
        guard let web else { return }
        web.sponsorTask?.cancel()
        web.subtitleTask?.cancel()
        web.loadTask?.cancel()
        stopLiveSubtitle()
        saveWebProgress(force: true)
        web.report?.finish(position: position, duration: duration)
        web.report = nil
        hideWebLive()
        tearDownLiveChat()
    }

    /// A stream that fails soon after yt-dlp read the video is one the site refuses: the next best stream plays in its
    /// place, since a site hands out the same picture in more than one way. One that fails later is most often an
    /// address that ran out, hours on: yt-dlp is asked again once and the video carries on where it was. A failure soon
    /// after that says so, with Retry.
    func recoverWeb(from message: String) {
        guard let web else { return }
        if web.video?.isLive == true {
            recoverLiveWeb(stopped: "failed (\(message))", message: message)
            return
        }
        let at = stream == nil || position < 1 ? nil : position
        if let video = web.video, let refused = web.selection, web.failed.count < 4, let read = video.extracted, Date().timeIntervalSince(read) < 15 * 60 {
            web.failed.formUnion(refused.formats)
            let preferences = WebService.shared.preferences(in: window, surround: !spdifCodecs.isEmpty, audioLanguage: web.audioLanguage, excluded: web.failed)
            if WebFormatPicker.pick(from: video, preferences: preferences, quality: web.chosenQuality) != nil {
                MidgarLog.notice("A web stream failed (\(message)); playing the next best one", category: .playback)
                openWeb(video, at: at, paused: false)
                return
            }
        }
        web.failed = []
        if web.refreshedAt.map({ $0.duration(to: .now) > .seconds(60) }) ?? true {
            web.refreshedAt = .now
            MidgarLog.notice("A web stream failed (\(message)); asking yt-dlp again", category: .playback)
            resolveWeb(fresh: true, at: at)
            return
        }
        presentFailure(message, retry: { [weak self] in
            self?.web?.refreshedAt = .now
            self?.resolveWeb(fresh: true, at: at)
        })
    }

    /// A broadcast whose stream `stopped` (for the log) is asked of again at the live edge rather than at the position
    /// that failed: a fresh answer that is still live plays live, and one whose broadcast is over plays as an ordinary
    /// video from the start. One that stops again before it has opened says so with Retry instead of asking forever.
    func recoverLiveWeb(stopped reason: String, message: String) {
        guard let web else { return }
        guard !web.liveEndedRefresh else {
            presentFailure(message, retry: { [weak self] in
                self?.web?.liveEndedRefresh = false
                self?.resolveWeb(fresh: true, at: 0)
            })
            return
        }
        web.liveEndedRefresh = true
        web.failed = []
        web.liveRewind = WebLiveRewind()
        transport.behindLive = 0
        MidgarLog.notice("A live web stream \(reason); asking yt-dlp again at the live edge", category: .playback)
        resolveWeb(fresh: true, at: 0)
    }

    /// Plays the next video in this player's place: the queue's first, else, with Autoplay on, the first video Up Next
    /// offers; false when there is none.
    func playNextWeb(byViewer: Bool) -> Bool {
        guard web != nil, onPlayWeb != nil else { return false }
        let next = WebPlayQueue.shared.popFirst() ?? ((byViewer || WebSettings.autoplay) ? watchRoom?.panels.suggestions.first : nil)
        guard let next, let hand = onPlayWeb else { return false }
        let following = WebPlayback(entry: next, start: nil, localPath: WebService.shared.library.download(of: next.id)?.path)
        let run = run.advancing(byViewer: byViewer, languages: nil, sleepTimer: sleepTimer)
        onClose = nil
        close()
        hand(following, run)
        return true
    }

    // MARK: Info and artwork

    /// What the info panel shows for a web video: its channel, when it was published and how often it was watched, its
    /// description, its chapters, and how it reaches the screen.
    var webInfoContent: PlayerInfoPanel.Content {
        let entry = web?.video.map(WebEntry.init) ?? web?.playback.entry
        var lines: [StreamInfoLine] = []
        if let video = web?.video {
            lines.append(StreamInfoLine(label: String(localized: "Source", comment: "Stream Info label: the site a web video comes from"),
                                        value: String(localized: "\(WebFormatting.siteName(video.site)), through yt-dlp",
                                                      comment: "Stream Info: the site and the open-source tool that reads it, as in \"YouTube, through yt-dlp\"")))
            if video.isLive {
                lines.append(StreamInfoLine(label: String(localized: "Live", comment: "Stream Info label: a broadcast playing now"),
                                            value: video.concurrentViewCount.map(Self.webViewers)
                                                ?? String(localized: "On air", comment: "Stream Info: a broadcast the site gives no viewer count for")))
            }
        }
        if let stream {
            lines += StreamInfo.lines(stream: stream, route: HomeServerRoute.classify(stream.url), quality: QualityPolicy.current(for: stream.url),
                                      audioId: stream.chosenAudioStreamId, subtitleId: stream.chosenSubtitleId).dropFirst(2)
        }
        var facts = entry.flatMap(WebFormatting.facts)
        if let video = web?.video, video.isLive, let viewers = video.concurrentViewCount {
            facts = [facts, Self.webViewers(viewers)].compactMap { $0 }.joined(separator: " · ")
        }
        return PlayerInfoPanel.Content(title: entry?.title ?? transport.title, subtitle: entry?.channel, summary: web?.video?.summary,
                                       facts: facts.map { [$0] } ?? [], posterPath: entry.flatMap { WebArtwork.url($0.thumbnailCandidates)?.absoluteString },
                                       posterIsLandscape: true, chapters: ChapterList.playable(stream?.chapters ?? []), streamLines: lines,
                                       liveLines: livePlaybackLines, deliveryLines: liveDeliveryLines, bitrates: bitrateHistory)
    }

    /// Saves the thumbnail where the desktop's media controls can read it, keeping only the one playing.
    private func loadWebArtworkForMediaControls(_ entry: WebEntry) {
        guard let url = WebArtwork.url(entry.thumbnailCandidates) else { return }
        let directory = AppPlatform.cachesDirectory.appendingPathComponent("media-controls", isDirectory: true)
        let file = directory.appendingPathComponent("web-\(entry.id.filter { $0.isLetter || $0.isNumber }).jpg")
        Task { [weak self] in
            guard let data = try? await WebArtwork.fetch(url) else { return }
            let saved = await Task.detached(priority: .utility) { () -> Bool in
                try? FileManager.default.removeItem(at: directory)
                guard (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)) != nil else { return false }
                return (try? data.write(to: file, options: .atomic)) != nil
            }.value
            guard saved, let self, !self.closed else { return }
            self.artworkFile = file
        }
    }
}
