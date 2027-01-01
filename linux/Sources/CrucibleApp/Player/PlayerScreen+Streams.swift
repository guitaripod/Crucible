import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

extension PlayerScreen {
    func start() {
        guard let window, let loop = window.loop else { return }
        PlayerScreen.active = self
        askedAt = .now
        if run.beganWindowed == nil { run.beganWindowed = !window.isFullscreen }
        sleepTimer = run.sleepTimer
        applyTestPresets()
        followSubtitleMaking()
        do {
            let player = try takeWarmPlayer() ?? VideoPlayer(gpu: window.gpu, loop: loop)
            let view = VideoView(player: player)
            insertSubview(view, at: 0)
            view.frame = bounds
            self.player = player
            videoView = view
            transport.audioLevels = { [weak player] in player?.readAudioLevels() }
            player.onStateChange = { [weak self] state in self?.stateChanged(state) }
            player.onEvent = { [weak self] event in self?.handle(event) }
            player.onAudioTrackChanged = { [weak self] in self?.recheckAudioPassthrough() }
            pacePlayheadReports()
            window.onDisplayColorChange = { [weak self] _ in self?.applyDisplay() }
            window.onOutputChange = { [weak self] _ in self?.displayChanged() }
            controls = MediaControls(loop: loop)
            controls?.onCommand = { [weak self] command in self?.perform(command) }
            sessionWatch = SessionWatch(loop: loop)
            sessionWatch?.onEvent = { [weak self] event in self?.sessionChanged(event) }
            checkAudioOutput()
            installPictureFirstIfWanted()
        } catch {
            presentFailure(String(describing: error), retry: nil)
            return
        }
        showPreroll()
        startHeartbeat()
        guard case .plex = source else {
            if live != nil {
                startLive()
                return
            }
            if case .file(let url, _) = source {
                loadTweaks()
                player?.load(url)
                player?.setPaused(false)
                ScreenAwake.hold(true, in: window)
                showDemoUpNextIfAsked()
            }
            startWeb()
            return
        }
        loadInfo()
        loadArtworkForMediaControls()
        resolveFirstStream()
    }

    /// Resolves the stream the title starts with (`FirstStreamPlan`), or takes the one Instant Start resolved for it.
    func resolveFirstStream() {
        guard case .plex(let api, let item, let resumePosition) = source else { return }
        let plan = FirstStreamPlan(item: item, resume: resumePosition, tracks: chosenTracks, carried: run.trackLanguages)
        let warm = convertsAfterFailure ? nil : warm?.stream
        resolveTask?.cancel()
        resolveTask = Task { [weak self] in
            guard let self else { return }
            do {
                let ready = try? await warm?.value
                let resolved = if let ready { ready } else { try await plan.resolve(api: api, startSecs: resumePosition, forceTranscode: convertsAfterFailure) }
                guard !Task.isCancelled, !closed else { return }
                subtitlesTurnedOff = resolved.chosenSubtitleId == nil && plan.languages?.subtitlesOff == true
                load(resolved)
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.error("Resolving ratingKey=\(item.id) failed: \(error)", category: .playback)
                presentFailure(ConnectionError.message(for: error), retry: { [weak self] in self?.resolveFirstStream() })
            }
        }
    }

    /// Plays `resolved` from `requested` (the title's resume point by default).
    func load(_ resolved: ResolvedStream, from requested: Double? = nil, paused: Bool = false) {
        guard case .plex(let api, let item, let resumePosition) = source else { return }
        stream = resolved
        segments = resolved.segments
        sharpenIntro(of: resolved, ratingKey: item.id, api: api)
        let start = Self.streamStart(of: resolved, at: requested ?? resumePosition)
        streamOffset = resolved.isDirectPlay ? 0 : start
        upNext = UpNextResolver(ratingKey: item.id, isEpisode: item.mediaType == "episode", seasonRatingKey: item.parentRatingKey,
                                showRatingKey: item.grandparentRatingKey, queue: run.queue, markers: resolved.markers)
        applyTitleRules()
        startWatchers(for: item, api: api)
        transport.chapterMarks = ChapterList.playable(resolved.chapters).map(\.startSecs)
        showStills(of: resolved, api: api)
        player?.set("sub-scale", String(format: "%.2f", Double(Preferences.subtitleSize.rawValue) / 100))
        player?.set("speed", String(speed))
        loadTweaks()
        applyDisplay()
        reapplyLoop()
        let headers = PlexHeaders.allHeaders(token: api.token)
        let opensAt = resolved.isDirectPlay ? start : 0
        if !adoptsWarmFile(resolved.url, start: opensAt) {
            player?.load(resolved.url, start: opensAt, headers: headers, options: resolved.isDirectPlay ? FileTracks(resolved).loadOptions : [:])
        }
        player?.setPaused(paused)
        engageMatchContent(resolved)
        matchedFullscreen = window?.isFullscreen ?? false
        ScreenAwake.hold(true, in: window)
        MidgarLog.notice("Playing \(item.id) \(resolved.isDirectPlay ? "directly" : "converted") from \(Int(start)) s", category: .playback)
        DemoTour.shared.record(.play)
        startReporting()
        keepAlive(resolved)
        infoPanel?.update(infoContent)
    }

    /// Resolves the stream again at `position` with the tracks playing now, as after a failure or a long absence.
    func reloadStream(at position: Double, freshSession: Bool, paused: Bool = false, then failed: (() -> Void)? = nil) {
        guard let stream, case .plex(let api, let item, _) = source else { return }
        let subtitle = stream.chosenSubtitleId
        let audio = stream.chosenAudioStreamId
        if freshSession, !stream.isDirectPlay {
            let session = stream.sessionId
            Task { try? await api.requestVoid(.stopTranscode(session: session)) }
        }
        let converts = convertsAfterFailure
        resolveTask?.cancel()
        resolveTask = Task { [weak self] in
            do {
                let resolved = try await StreamResolver.resolve(api: api, ratingKey: item.id, startSecs: position, selectedSubtitleId: subtitle,
                                                                selectedAudioStreamId: audio, forceTranscode: converts)
                guard let self, !Task.isCancelled, !self.closed else { return }
                self.load(resolved, from: position, paused: paused)
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.error("Reloading the stream failed: \(error)", category: .playback)
                failed?()
            }
        }
    }

    var position: Double { (player?.state.position ?? 0) + streamOffset }

    /// The position a relative move starts from: where a seek still on its way is going, else the playhead.
    var playhead: Double {
        if let seekTarget, seekTarget.at.duration(to: .now) < .seconds(1) { return seekTarget.position }
        return position
    }

    var duration: Double {
        if case .plex(_, let item, _) = source, item.durationSecs > 0 { return item.durationSecs }
        if web?.video?.isLive == true { return 0 }
        if let known = web?.video?.duration, known > 0 { return known }
        return (player?.state.duration ?? 0) + streamOffset
    }

    var isEpisode: Bool {
        if case .plex(_, let item, _) = source { return item.mediaType == "episode" }
        return false
    }

    func stateChanged(_ playerState: VideoPlayer.State) {
        if let preroll, !preroll.isRevealed, playerState.videoWidth > 0 { revealPicture() }
        transport.update(position: position, duration: duration, buffered: playerState.cachedSeconds, paused: playerState.isPaused,
                         buffering: playerState.isBuffering)
        transport.updateSound(volume: playerState.volume, muted: playerState.isMuted, maximum: player?.maximumVolume ?? 100)
        liveTick(paused: playerState.isPaused)
        updateSkip()
        afterwordFollows()
        if var resolver = upNext, card == nil, postPlay == nil, resolver.creditsReached(at: position) {
            upNext = resolver
            offerNext(.credits)
        }
        controls?.update(playing: !playerState.isPaused, title: transport.title, show: showTitle, artURL: artworkFile, duration: duration,
                         position: position, canGoNext: upNext?.canOfferNext ?? (web != nil && (!WebPlayQueue.shared.entries.isEmpty || watchRoom?.panels.suggestions.isEmpty == false)))
        let reportState = playerState.isPaused ? "paused" : "playing"
        let held = scrubOrigin != nil || scan != nil
        if !held { notePause(playerState.isPaused) }
        if reportState != lastReportedState, !held {
            report(reportState)
            let change: PlaybackChange = playerState.isPaused ? .paused(position: position) : .playing(position: position)
            watchers.forEach { $0.playback(change) }
        }
        if playerState.isPaused, preroll == nil {
            if !pictureIsCleared || keepsPictureClear { showChrome(autoHide: false) }
        } else if !playerState.isPaused, wasPaused {
            pictureIsCleared = false
            if chromeShown { showChrome(autoHide: true) }
        }
        pictureFirstStateChanged(paused: playerState.isPaused, wasPaused: wasPaused)
        wasPaused = playerState.isPaused
        followBorrowedSubtitle(muted: playerState.isMuted)
        updateWatchPlayhead()
        setNeedsDisplay()
    }

    func handle(_ event: VideoPlayer.Event) {
        switch event {
        case .loaded:
            live?.failures = 0
            settleFileTracks()
            recheckAudioPassthrough()
        case .seeked:
            seekVeil?.lift()
            stills?.titleSeeks(false)
            if let live { live.clock.picture(of: live.channel.id) }
        case .ended:
            if web?.isReplacing == true { return }
            if web?.video?.isLive == true {
                recoverLiveWeb(stopped: "ended", message: String(localized: "The broadcast has ended.",
                                                                  comment: "Player error: a live web stream ended and did not start again"))
                return
            }
            if endedShort() { return }
            if sleepTimer?.stopsAtEndOfItem == true {
                closeForSleep()
                return
            }
            if isOnLibraryChannel { return liveTitleEnded() }
            if let card, card.offer.autoplays || card.offer.playbackEnded { return }
            if card != nil { dismissCard() }
            offerNext(.playbackEnded)
        case .failed(let message):
            MidgarLog.error("Playback failed: \(message)", category: .playback)
            recover(from: message)
        }
    }

    /// Where on the title's timeline `resolved` starts for a position of `at`: a file playing directly opens right there, since
    /// mpv seeks it before the first frame; a converted stream starts where the server can begin it.
    static func streamStart(of resolved: ResolvedStream, at position: Double) -> Double {
        guard resolved.isDirectPlay else { return ResumeStrategy.streamStart(resumePosition: position, isDirectPlay: false) }
        return position.isFinite && position > 0 ? position : 0
    }

    /// Checks the tracks a file playing directly opened on against what it carries, since the server can list streams the file
    /// lacks: a missing audio track falls back to mpv's own pick and a missing subtitle to none. A chosen subtitle beside the
    /// file is fetched and added now that the file is open.
    func settleFileTracks() {
        if web != nil {
            settleWebTracks()
            return
        }
        guard let stream, stream.isDirectPlay, let player else { return }
        let tracks = FileTracks(stream)
        if let audio = tracks.audio, audio > player.fileTrackCount("audio") { player.set("aid", "auto") }
        if let subtitle = tracks.subtitle, subtitle > player.fileTrackCount("sub") { player.setSubtitleTrack(nil) }
        if let sidecar = tracks.sidecar { addSidecar(sidecar, of: stream) }
    }

    /// Fetches a subtitle that sits beside the file from the server and shows it.
    func addSidecar(_ subtitle: PlexStream, of stream: ResolvedStream) {
        guard let key = subtitle.key, var components = URLComponents(url: stream.url, resolvingAgainstBaseURL: false) else { return }
        components.path = key
        components.query = nil
        guard let url = components.url else { return }
        player?.addSubtitle(url, title: subtitle.displayTitle)
    }

    // MARK: Chrome

    /// Reapplies the sound's filters when the audio codec that decides whether the meter may run may have changed: mpv only
    /// knows a file's codec once it opens it, and a switch of track can move between a bitstream and one the receiver
    /// cannot take, so the meter's passthrough gate has to run again.
    func recheckAudioPassthrough() {
        applyAudioFilters()
    }

    /// Keeps the desk's meter in step with the chain: the player knows whether it meters the master bus at all and how far
    /// its volume may go, so the transport never has to guess whether a bitstream runs straight to a receiver or whether
    /// Volume Boost's over-zone belongs on screen.
}
