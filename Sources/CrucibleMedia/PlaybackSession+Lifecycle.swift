import AVFoundation
import CrucibleCore
import Foundation
import MidgarCore

extension PlaybackSession {
    /// Takes the snapshot of where the viewer is, before the app has left the foreground: the player's own
    /// clock may no longer be right once it has. The snapshot wins over the clock until the session has
    /// recovered. It also notes whether the viewer was watching, since the system player pauses on its own
    /// when the app resigns and the rate alone no longer says. Does nothing while a snapshot is already held.
    package func holdPosition() {
        guard !isStopped, let player else { return }
        if !tracker.isHeld {
            resumesAfterReturn = player.rate > 0 || wasPlayingAtLastTick
            awaySince = awaySince ?? now()
        }
        let position = tracker.hold(playerSeconds: player.currentTime().seconds, isReady: isItemReady)
        keepPosition(position)
    }

    /// Lets go of a snapshot taken for an interruption that did not take the app away, such as a system
    /// overlay or the screen saver. The app kept running through it, so the stream is as good as its pings
    /// say, and the next play checks that (`resumeAfterPause`). An app that was suspended and comes back
    /// without a foreground notification recovers here.
    package func releasePositionIfForeground() {
        guard !isRecovering else { return }
        if isSuspended {
            recoverAfterSuspension()
            return
        }
        awaySince = nil
        resumesAfterReturn = false
        tracker.release()
    }

    func finishRecovery() {
        tracker.release()
        isRecovering = false
        pausedSince = player?.rate == 0 ? now() : nil
    }

    /// Called when the app leaves the foreground: stops the picture (unless the surface plays on in the
    /// background), and saves where the viewer is on the device. A player that is stopped from here on is
    /// held at that position until the app returns; one that keeps playing is only saved. Runs at once, so it
    /// is done before the system suspends the app; `reportSuspension` then tells the server.
    @discardableResult
    package func suspendNow(pausing: Bool = true) -> SuspensionReport? {
        guard !isStopped, let player else { return nil }
        let holds = pausing || player.rate == 0
        let position: Double?
        if holds {
            holdPosition()
            if pausing { player.pause() }
            isSuspended = true
            awaySince = awaySince ?? now()
            position = tracker.heldPosition
            keepPosition(position, finished: position.map { hasFinished(at: $0) } ?? false)
        } else {
            position = absolutePosition
            keepPosition(position, finished: position.map { hasFinished(at: $0) } ?? false)
        }
        MidgarLog.notice("Playback suspended ratingKey=\(request.ratingKey) position=\(Int(position ?? -1)) directPlay=\(stream?.isDirectPlay ?? false) held=\(holds)", category: .playback)
        return SuspensionReport(position: position, held: holds)
    }

    /// Tells the server where the viewer was when the app went away, so a suspended or terminated app leaves a
    /// truthful position behind.
    package func reportSuspension(_ report: SuspensionReport) async {
        await reporter?.send(state: report.held ? "paused" : "playing", positionSecs: report.position)
    }

    /// `suspendNow` followed by its report.
    package func suspend(pausing: Bool = true) async {
        guard let report = suspendNow(pausing: pausing) else { return }
        await reportSuspension(report)
    }

    /// Called when the app returns to the foreground after `suspendNow`.
    package func recoverAfterSuspension() {
        guard !isStopped, isSuspended else {
            awaySince = nil
            return
        }
        let away = awaySince.map { $0.duration(to: now()) } ?? .zero
        returnFromAway(trigger: "foreground", away: away)
    }

    /// Puts the player back after the app was away, however that was noticed: a transcode is rebuilt under a
    /// new server session at the snapshot and a direct-play file is seeked to it, both backed up by
    /// `BreakRule.rewind` when the viewer wants that. It plays on if the viewer was watching and the absence was
    /// short, and stays paused after a long one. The server is told the position again, in case the report
    /// made on the way out never left.
    func returnFromAway(trigger: String, away: Duration, snapshot noticed: Double? = nil) {
        guard !isStopped, let player, let stream, !isRecovering else { return }
        isSuspended = false
        isRecovering = true
        awaySince = nil
        awayDetector.reset(at: now())
        returnedAt = Date()
        let awayStarted = Date().addingTimeInterval(-away.seconds)
        failurePolicy.noteReturn()
        reporter?.holdReports()
        let snapshot = tracker.heldPosition ?? noticed ?? bestKnownPosition
        let wasPlaying = resumesAfterReturn || player.rate > 0
        let resumes = player.rate > 0 || BreakRule.resumesPlaying(wasPlaying: wasPlaying, away: away)
        let rewind = Preferences.rewindAfterBreak ? BreakRule.rewind(after: away) : 0
        let target = BreakRule.target(snapshot: snapshot, rewind: rewind, markers: stream.segments)
        let plan = ReturnPlan.make(target: target, isDirectPlay: stream.isDirectPlay)
        MidgarLog.notice("Playback returned ratingKey=\(request.ratingKey) trigger=\(trigger) away=\(Int(away.seconds))s snapshot=\(Int(snapshot)) target=\(Int(target)) plan=\(plan) playing=\(resumes)", category: .playback)
        if !resumes { player.pause() }
        resumesAfterReturn = false
        keepPosition(target)
        switch plan {
        case .restartTranscode(let position):
            restartTranscode(atAbsolute: position, resumesPlayback: resumes, freshSession: true, reason: "return (\(trigger))")
        case .seek(let position):
            seekAfterReturn(to: position, resumesPlayback: resumes)
        }
        returnCheck = Task { [weak self] in
            guard let self else { return }
            let verdict = await self.askServerAfterReturn(snapshot: snapshot, awayStarted: awayStarted)
            await self.apply(verdict, from: snapshot, target: target, resumes: resumes)
        }
    }

    /// What the server learned about the item while this player was away (`ReturnRule`). An offline item, or a server that
    /// cannot be asked, leaves the player where it came back to.
    private func askServerAfterReturn(snapshot: Double, awayStarted: Date) async -> ReturnVerdict {
        guard request.offline == nil, !request.isExtra,
              let item = try? await api.requestContainer(.metadata(ratingKey: request.ratingKey)).Metadata?.first else { return .stay }
        return ReturnRule.verdict(
            snapshot: snapshot,
            awaySince: awayStarted,
            serverOffsetSecs: item.positionSecs,
            serverWatched: item.isWatched,
            serverViewedAt: item.lastViewedAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
        )
    }

    private func apply(_ verdict: ReturnVerdict, from snapshot: Double, target: Double, resumes: Bool) async {
        switch verdict {
        case .finishedElsewhere:
            closeAsFinishedElsewhere()
        case .follow(let position):
            followAnotherClient(from: snapshot, to: position, resumes: resumes)
            reporter?.releaseReports()
            await reporter?.send(state: resumes ? "playing" : "paused", positionSecs: position)
        case .stay:
            reporter?.releaseReports()
            await reporter?.send(state: resumes ? "playing" : "paused", positionSecs: target)
        }
    }

    /// Another client finished the item while this player sat on it, so nothing this player knows is worth sending: its reports,
    /// its integrations' stop and the place it kept on the device are all dropped, and the surface is asked to close, which leaves
    /// the viewer on screens that read the server again and offer the episode after the one finished elsewhere.
    private func closeAsFinishedElsewhere() {
        guard !isFinishedElsewhere else { return }
        isFinishedElsewhere = true
        reporter?.abandon()
        watchers = []
        resumeStore.forget(server: serverID, ratingKey: request.ratingKey)
        player?.pause()
        MidgarLog.notice("Another client finished \(request.ratingKey) while this player was away; it closes without reporting", category: .playback)
        guard !isStopped else { return }
        emit(.finishedElsewhere)
    }

    /// Another client watched on while this app was away, so the server holds a position further along than this player's
    /// snapshot: playing on from here would show minutes the viewer has already watched, and reporting this player's own place
    /// would put the server back behind them, the position loss a viewer sees as one client overwriting another. The player
    /// moves to where the server says the viewer is. A player stopped while the server was being asked only takes the position,
    /// so its stop reports that.
    private func followAnotherClient(from snapshot: Double, to position: Double, resumes: Bool) {
        MidgarLog.notice(
            "Another client watched \(request.ratingKey) on to \(Int(position)) s; this player moves there from \(Int(snapshot)) s",
            category: .playback
        )
        tracker.moved(to: position)
        keepPosition(position)
        guard !isStopped else {
            positionTakenWhileStopping = position
            return
        }
        guard let stream else { return }
        switch ReturnPlan.make(target: position, isDirectPlay: stream.isDirectPlay) {
        case .restartTranscode(let target):
            restartTranscode(atAbsolute: target, resumesPlayback: resumes, freshSession: true, reason: "another client watched on")
        case .seek(let target):
            seekAfterReturn(to: target, resumesPlayback: resumes)
        }
    }

    func seekAfterReturn(to position: Double, resumesPlayback: Bool) {
        guard let player else { return }
        forgetSeeks()
        tracker.moved(to: position)
        if let original {
            seekOriginalAfterReturn(original, to: position, resumesPlayback: resumesPlayback)
            return
        }
        let tolerance = !request.playsConvertedCopy ? CMTime.zero : CMTime(seconds: ResumeStrategy.offlineToleranceBefore, preferredTimescale: 600)
        player.seek(
            to: CMTime(seconds: position, preferredTimescale: 600),
            toleranceBefore: tolerance,
            toleranceAfter: !request.playsConvertedCopy ? .zero : .positiveInfinity
        ) { @Sendable [weak self] _ in
            Task { @MainActor in
                if resumesPlayback, self?.isStopped == false { self?.player?.play() }
                self?.finishRecovery()
            }
        }
    }

    /// The engine gave its item up while the app was away and brings it back first, which its own seek waits for.
    private func seekOriginalAfterReturn(_ original: any OriginalFile, to position: Double, resumesPlayback: Bool) {
        Task { [weak self] in
            await original.seek(to: position)
            guard let self, !isStopped, self.original === original else { return }
            if resumesPlayback { original.play() }
            finishRecovery()
        }
    }

    /// Beats once a second for as long as the session plays. A beat that comes long after the last one
    /// means nothing ran in between, which is an absence even when no notification said so; while the app
    /// is known to be suspended the foreground notification deals with it instead. Each beat notes where the
    /// viewer is, so an absence comes back to the position from before it, whatever the player's clock has
    /// read since the device woke.
    func startHeartbeat() {
        heartbeatTask?.cancel()
        awayDetector.reset(at: now())
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                beat()
            }
        }
    }

    private func beat() {
        guard !isStopped, !noticeAbsence(trigger: "heartbeat") else { return }
        positionAtLastBeat = bestKnownPosition
        checkSleepTimer()
    }

    /// Sets the sleep timer, or cancels it with nil. A timer that stops at the end keeps the next episode from starting on
    /// its own; a timed one fades the sound out over its last seconds.
    package func setSleepTimer(_ choice: SleepTimerChoice?) {
        restoreVolumeAfterFade()
        sleepTimer = choice.map { SleepTimer(choice: $0, now: wallClock()) }
        if choice != nil { EyeComfort.sleepTimerWasSet() }
        MidgarLog.notice("Sleep timer \(choice.map { "\($0)" } ?? "off") ratingKey=\(request.ratingKey)", category: .playback)
    }

    /// Whether the viewer asked playback to stop when this item ends, so no countdown may start the next one on its own.
    package var stopsAtEndOfItem: Bool {
        sleepTimer?.stopsAtEndOfItem == true
    }

    /// Carries a timed sleep timer over to the next episode's session; one that stops at the end of an episode ends with it.
    package func continueSleepTimer(from previous: PlaybackSession) {
        adoptSleepTimer(previous.sleepTimer)
    }

    package func adoptSleepTimer(_ timer: SleepTimer?) {
        guard let timer, !timer.stopsAtEndOfItem else { return }
        sleepTimer = timer
    }

    /// Ends playback once the timer is due, whether or not anything is playing: the deadline passes just the same over a pause,
    /// the Up Next card at the end of an item or the titles after a movie. Only sound that is playing fades.
    private func checkSleepTimer() {
        guard let timer = sleepTimer else { return }
        let now = wallClock()
        if timer.isDue(now: now) {
            fallAsleep()
        } else if let player, player.rate > 0, timer.startsFading(now: now), fadeTask == nil {
            fadeOut(towards: timer)
        }
    }

    /// Lowers the volume over the timer's last seconds in steps too small to hear, from wherever it stood to silence at the
    /// deadline, which then ends playback on the dot instead of at the next heartbeat.
    private func fadeOut(towards timer: SleepTimer) {
        guard let player else { return }
        if volumeBeforeFade == nil { volumeBeforeFade = player.volume }
        let full = volumeBeforeFade ?? 1
        fadeTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let remaining = timer.remaining(now: wallClock()) else { return }
                player.volume = full * Float(min(1, remaining / SleepTimer.fadeSeconds))
                guard remaining > 0 else {
                    fadeTask = nil
                    checkSleepTimer()
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// Pauses for the sleep timer and puts the volume back for whenever the viewer plays again.
    func fallAsleep() {
        sleepTimer = nil
        player?.pause()
        restoreVolumeAfterFade()
        MidgarLog.notice("Sleep timer paused playback ratingKey=\(request.ratingKey) position=\(Int(bestKnownPosition))", category: .playback)
        emit(.sleepTimerFired)
    }

    private func restoreVolumeAfterFade() {
        fadeTask?.cancel()
        fadeTask = nil
        guard let volume = volumeBeforeFade else { return }
        player?.volume = volume
        volumeBeforeFade = nil
    }

    private func wallClock() -> Date {
        Date()
    }

    /// Checks for an absence before anything acts on the player: a callback that runs right after the device
    /// woke, before the heartbeat, would otherwise act on a clock and a stream that are no longer right. Returns
    /// true when the absence was found and dealt with, and the caller should do nothing more.
    func noticeAbsence(trigger: String) -> Bool {
        guard !isStopped, let away = awayDetector.beat(at: now()) else { return false }
        guard !isSuspended else { return false }
        returnFromAway(trigger: trigger, away: away, snapshot: positionAtLastBeat)
        return true
    }

    /// Notes a lifecycle notification of the surface in the log, with what the player was doing.
    package func noteLifecycle(_ phase: String) {
        guard !isStopped else { return }
        let rate = player?.rate ?? -1
        let status = player?.currentItem?.status.rawValue ?? -1
        MidgarLog.notice("Lifecycle \(phase) ratingKey=\(request.ratingKey) position=\(Int(bestKnownPosition)) rate=\(rate) itemStatus=\(status) suspended=\(isSuspended)", category: .playback)
    }

    /// Writes the position to the device (`PlaybackResumeStore`) unless it is already the one saved. A run
    /// that reached the credits or the end is stored as finished, so a report the server never received is
    /// sent at the next launch instead of being lost with the process.
    func keepPosition(_ position: Double?, force: Bool = true, finished: Bool = false) {
        guard !request.isExtra, let position, position.isFinite, position >= 0 else { return }
        if !force, !finished, let lastSavedPosition, abs(position - lastSavedPosition) < PlaybackTiming.saveInterval { return }
        lastSavedPosition = position
        resumeStore.save(
            server: serverID,
            ratingKey: request.ratingKey,
            positionSecs: position,
            durationSecs: request.durationSecs,
            finished: finished
        )
    }
}

/// Where the viewer was when the app went away and whether the player was held there.
package struct SuspensionReport: Sendable {
    package let position: Double?
    package let held: Bool
}

extension Duration {
    var seconds: Double {
        let parts = components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }
}
