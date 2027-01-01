import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// What the player tells the server and the integrations as the playback goes, and how it ends.
extension PlayerScreen {
    /// The integrations that follow this title (Trakt scrobbling), made once for it: a stream restarted mid-play keeps
    /// them, so a play is never started twice.
    func startWatchers(for item: PlexMetadata, api: APIClient) {
        guard !watchersStarted else { return }
        watchersStarted = true
        watchers = Integrations.playbackWatchers(for: PlaybackSubject(
            ratingKey: item.id, mediaType: item.mediaType, showRatingKey: item.grandparentRatingKey, title: item.title,
            showTitle: item.grandparentTitle, seasonNumber: item.parentIndex, episodeNumber: item.index, durationSecs: duration,
            server: ServerBootstrap.savedMachineIdentifier ?? "", api: api))
    }

    func startReporting() {
        reportTask?.cancel()
        reportTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(PlaybackTiming.timelineInterval * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                self.keepPosition()
                self.report(self.player?.state.isPaused == true ? "paused" : "playing")
            }
        }
    }

    /// Keeps where the viewer is on this machine as playback goes, so a process that is ended by a crash, a logout or the
    /// machine losing power still knows: the next launch hands the server the position its last report never carried
    /// (`PlaybackResumeSync.flush`, in the launch pipeline). The write reaches the disk at once, since the point of it is a
    /// process that ends without being asked.
    func keepPosition(finished: Bool? = nil) {
        guard returnCheck == nil, case .plex(_, let item, _) = source, duration > 0,
              let server = ServerBootstrap.savedMachineIdentifier, !server.isEmpty else { return }
        PlaybackResumeStore.shared.save(
            server: server,
            ratingKey: item.id,
            positionSecs: position,
            durationSecs: duration,
            finished: finished ?? WatchedRule.isFinished(positionSecs: position, durationSecs: duration, creditsStartSecs: upNext?.creditsStartSecs)
        )
        UserDefaults.standard.synchronize()
    }

    /// Beats four times a second for as long as the player is open: the sleep timer counts and fades on it, and a beat that
    /// comes long after the last one means the machine slept, which brings the player back where it was.
    func startHeartbeat() {
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, !Task.isCancelled else { return }
                self.beat()
            }
        }
    }

    @discardableResult
    func report(_ playbackState: String, at place: Double? = nil) -> Task<Void, Never>? {
        guard returnCheck == nil, stream != nil, duration > 0, case .plex(let api, let item, _) = source else { return nil }
        lastReportedState = playbackState
        let seconds = place ?? position
        let reported = reportedPosition(seconds, stopping: playbackState == "stopped")
        let endpoint = PlexEndpoint.timeline(ratingKey: item.id, state: playbackState, timeMs: Int(reported * 1000), durationMs: Int(duration * 1000))
        let server = ServerBootstrap.savedMachineIdentifier
        return Task {
            do {
                try await api.requestVoid(endpoint)
                if let server { PlaybackResumeStore.shared.recordReport(server: server, ratingKey: item.id, positionSecs: reported) }
            } catch {
                MidgarLog.error("Timeline report failed: \(error)", category: .playback)
            }
        }
    }

    /// The place a report may carry (`CompletionReporting`): under the server's completion point until the viewer finished
    /// the title by Crucible's rule, and under it on every playing report while an A-B loop repeats, so a loop that passes it
    /// every time never counts a view on each pass.
    private func reportedPosition(_ seconds: Double, stopping: Bool) -> Double {
        let credits = stream.flatMap { PlexMarker.firstCreditsStart(in: $0.markers) }
        let finished = WatchedRule.isFinished(positionSecs: seconds, durationSecs: duration, creditsStartSecs: upNext?.creditsStartSecs)
        if finished, stopping || loop.b == nil { return seconds }
        return CompletionReporting.capped(seconds, durationSecs: duration, creditsStartSecs: credits)
    }

    /// Stops playback, tells the server where it stopped and leaves. A player closed while the server is still being asked what
    /// happened during a sleep tells it nothing: the server's place is then the one to keep.
    func close() {
        guard !closed else { return }
        closed = true
        togetherWatch = nil
        Together.shared.ended(self)
        scan?.task?.cancel()
        scan = nil
        window?.showsHDRContent = false
        settingsObservers.forEach { NotificationCenter.default.removeObserver($0) }
        settingsObservers = []
        soundLift.stop()
        MatchContent.release()
        resolveTask?.cancel()
        reportTask?.cancel()
        heartbeatTask?.cancel()
        pingTask?.cancel()
        revealTask?.cancel()
        waitingTask?.cancel()
        metadataTask?.cancel()
        hideTask?.cancel()
        offerTask?.cancel()
        card?.stopCounting()
        alert?.dismiss()
        alert = nil
        contextMenu?.dismiss()
        afterword.dock?.removeFromSuperview()
        afterword.dock = nil
        afterword.model = nil
        watchRoom?.customize?.dismiss()
        watchRoom?.panels.tearDown()
        calibration?.removeFromSuperview()
        calibration = nil
        closeWeb()
        closeLive()
        let finished = WatchedRule.isFinished(positionSecs: position, durationSecs: duration, creditsStartSecs: upNext?.creditsStartSecs)
        keepPosition(finished: finished)
        noteLeft(finished: finished)
        if returnCheck == nil { watchers.forEach { $0.playback(.stopped(position: position, finished: finished, at: Date())) } }
        if finished { recordFinish() }
        watchers = []
        if let stopped = report("stopped") {
            let pending = Task { @MainActor in
                await stopped.value
                self.noteLanded()
                if case .plex(_, let item, _) = self.source { InStep.shared.did([item.id]) }
                PlayerScreen.pendingStop = nil
            }
            PlayerScreen.pendingStop = pending
        }
        if let stream, !stream.isDirectPlay, case .plex(let api, _, _) = source {
            let session = stream.sessionId
            Task { try? await api.requestVoid(.stopTranscode(session: session)) }
        }
        player?.stop()
        player?.shutDown()
        player = nil
        controls?.close()
        controls = nil
        orders.map(PlayerOrders.shared.release)
        orders = nil
        sessionWatch?.close()
        sessionWatch = nil
        ScreenAwake.hold(false, in: window)
        window?.setCursor(.default)
        window?.onDisplayColorChange = nil
        window?.onOutputChange = nil
        restoreWindow()
        onClose?()
    }

    /// Tells the pages under the player where the viewer leaves the title (`RecentPlayback`), before any request: they draw it
    /// as the player goes. A mini player covers no page, so closing one moves no cursor, and a player closed while the server
    /// is still being asked what happened during a sleep only says where the cursor belongs.
    private func noteLeft(finished: Bool) {
        guard let title = leftTitle(finished: finished) else { return }
        guard returnCheck == nil else {
            if !isMini { RecentPlayback.shared.shrank(title) }
            return
        }
        RecentPlayback.shared.left(title, landsCursor: !isMini)
    }

    /// Moves the cursor of the pages under a player that shrinks into its corner to the title it plays on with.
    func noteShrank() {
        guard let title = leftTitle(finished: false) else { return }
        RecentPlayback.shared.shrank(title)
    }

    /// Ends the overlay for the title once the server confirmed the stop.
    private func noteLanded() {
        guard case .plex(_, let item, _) = source, let server = ServerBootstrap.savedMachineIdentifier,
              PlaybackResumeStore.shared.point(server: server, ratingKey: item.id)?.needsReport == false else { return }
        RecentPlayback.shared.landed(item.id)
    }

    /// Where the title stands now, as the pages want to know it; nil for an extra, a web video or a live channel.
    private func leftTitle(finished: Bool) -> LeftTitle? {
        guard case .plex(_, let item, _) = source, ["movie", "episode"].contains(item.mediaType) else { return nil }
        var next: PlexMetadata?
        var isLast = false
        switch nextKnown {
        case .offer(let offer): next = offer.episode
        case .nothingNext: isLast = run.queue == nil
        case nil: break
        }
        return LeftTitle(
            ratingKey: item.id,
            seasonRatingKey: item.parentRatingKey,
            showRatingKey: item.mediaType == "episode" ? item.grandparentRatingKey : nil,
            positionSecs: position,
            durationSecs: duration,
            finished: finished,
            item: item,
            next: next,
            isLast: isLast
        )
    }

    /// Takes the window back out of full screen as the sitting's last title closes, whichever way it closes, when the sitting
    /// began in a window; a hand-over to the next title (no `onClose`) keeps it full screen.
    func restoreWindow() {
        guard onClose != nil, run.beganWindowed == true else { return }
        _ = LinuxDisplay.leaveFullscreen(window)
    }

    /// Notes a finished movie or episode in the ledger behind Rate What You Watched and the shows the viewer follows
    /// (`PlaybackSession.recordFinish`): an episode closed its season when the next one belongs to another season, and
    /// closed the show when there was nothing next; a playlist's entries close neither.
    func recordFinish() {
        guard case .plex(_, let item, _) = source else { return }
        let kind: FinishedTitle.Kind
        switch item.mediaType {
        case "movie": kind = .movie
        case "episode": kind = .episode
        default: return
        }
        var endedShow = false
        var endedSeason = false
        if kind == .episode, run.queue == nil {
            switch nextKnown {
            case .offer(let offer):
                endedSeason = offer.episode.parentIndex != nil && offer.episode.parentIndex != item.parentIndex
            case .nothingNext:
                endedShow = true
            case nil:
                break
            }
        }
        FinishedTitlesLedger.shared.record(FinishedTitle(
            ratingKey: item.id, kind: kind, title: item.title, showTitle: item.grandparentTitle, showRatingKey: item.grandparentRatingKey,
            seasonNumber: item.parentIndex, episodeNumber: item.index, posterPath: item.thumb, showPosterPath: item.grandparentThumb,
            finishedAt: Date(), endedShow: endedShow, endedSeason: endedSeason, librarySectionID: item.librarySectionID
        ), server: ServerBootstrap.savedMachineIdentifier)
    }
}
