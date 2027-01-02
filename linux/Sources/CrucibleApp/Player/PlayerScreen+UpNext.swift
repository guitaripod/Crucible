import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// The player's Up Next card, its own play controls and the skips over intros and credits.
extension PlayerScreen {
    /// Asks for the next episode; shows the card, or plays at once when asked for, or what's next at the end with none.
    func offerNext(_ reason: UpNextOffer.Reason) {
        guard let resolver = upNext, case .plex(let api, _, _) = source else {
            if reason != .credits, playNextWeb(byViewer: reason == .requested) { return }
            if reason == .playbackEnded { endOfPlayback() }
            return
        }
        offerTask?.cancel()
        isCardComing = reason == .credits
        offerTask = Task { [weak self] in
            let answer = await Result { try await resolver.loadOffer(api: api, reason: reason) }
            guard let self, !Task.isCancelled, !self.closed else { return }
            self.isCardComing = false
            if case .success(let found) = answer { self.nextKnown = found.map(NextKnown.offer) ?? .nothingNext }
            guard case .success(let found) = answer, let offer = found else {
                if reason == .playbackEnded { self.endOfPlayback() }
                return
            }
            if reason == .requested {
                self.playNext(offer, byViewer: true)
            } else {
                self.show(offer)
            }
        }
    }

    func show(_ offer: UpNextOffer) {
        if holdsForAfterword(offer) { return }
        if startsInstantly(offer) {
            playNext(offer, byViewer: false)
            return
        }
        card?.removeFromSuperview()
        let next = UpNextCard(offer: offer, countdown: upNextCountdown, asksStillWatching: run.asksStillWatching, stopsAfterItem: sleepTimer?.stopsAtEndOfItem == true)
        next.onPlay = { [weak self] byViewer in self?.playNext(offer, byViewer: byViewer) }
        next.onLeave = { [weak self] in
            self?.viewerActed()
            if offer.playbackEnded { self?.close() } else { self?.dismissCard() }
        }
        next.onRate = canOpenAfterword ? { [weak self] in self?.openAfterword() } : nil
        card = next
        addSubview(next)
        refreshAfterwordButton()
        setNeedsLayout()
        next.appearNow()
        window?.focus.focus(next, animated: false)
        updateSkip()
        showChrome(autoHide: true)
    }

    /// How long the Up Next card counts down for this show: its own choice, or Settings'.
    var upNextCountdown: Int { titleRules.countdown(settings: UpNextOffer.countdownSeconds) }

    /// Whether the countdown is set to Instant and the card would count, so the next episode starts without it.
    private func startsInstantly(_ offer: UpNextOffer) -> Bool {
        upNextCountdown == 0 && offer.autoplays && !run.asksStillWatching && sleepTimer?.stopsAtEndOfItem != true
    }

    /// `CRUCIBLE_UPNEXT_DEMO=1` with a local file shows the Up Next card two seconds in, for headless checks of its look.
    func showDemoUpNextIfAsked() {
        guard ProcessInfo.processInfo.environment["CRUCIBLE_UPNEXT_DEMO"] == "1" else { return }
        let json = #"{"ratingKey":"demo-2","key":"/library/metadata/2","type":"episode","title":"What the Bees Know","index":2,"parentIndex":1}"#
        guard let episode = try? JSONDecoder().decode(PlexMetadata.self, from: Data(json.utf8)) else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            self?.show(UpNextOffer(episode: episode, seasonRatingKey: "demo", reason: .credits, autoplays: true))
        }
    }

    func dismissCard() {
        card?.stopCounting()
        card?.removeFromSuperview()
        card = nil
        refreshAfterwordButton()
        window?.focus.focus(self, animated: false)
    }

    /// Ends this playback (the server hears it stopped) and hands the next episode, or the playlist's next entry, on with the
    /// run it continues.
    func playNext(_ offer: UpNextOffer, byViewer: Bool) {
        let next = run.advancing(byViewer: byViewer, languages: trackLanguages, sleepTimer: sleepTimer, queue: offer.queue)
        let hand = onPlayNext
        onClose = nil
        close()
        hand?(offer.episode, next)
    }

    var showTitle: String? {
        if case .plex(_, let item, _) = source { return item.grandparentTitle }
        return web?.video?.channel ?? web?.playback.entry.channel
    }

    func perform(_ command: MediaControls.Command) {
        guard let player else { return }
        switch command {
        case .playPause: togglePause()
        case .play: player.setPaused(false)
        case .pause: player.setPaused(true)
        case .stop: close()
        case .seek(let offset):
            guard offset != 0 else { return }
            seek(to: playhead + Double(offset > 0 ? Preferences.skipForwardSeconds : -Preferences.skipBackSeconds))
        case .setPosition(let target): seek(to: target)
        case .next: if live != nil { zap(by: 1) } else { offerNext(.requested) }
        case .previous: if live != nil { zap(by: -1) } else { startOver() }
        case .raise: window?.raise()
        case .quit: MediaControls.onQuit?()
        }
    }

    func togglePause() {
        player?.togglePause()
    }

    /// Seeks to `absolute` on the title's timeline; a long exact jump shows the preview still there until the picture lands.
    /// A converted stream starts where the server began it, so a place before that asks the server for the stream again
    /// from there (a drag waits for its release). A live broadcast has no timeline to land on: its seeks are relative to
    /// where playback is, within the stream's rewind window.
    func seek(to absolute: Double, mode: VideoPlayer.SeekMode = .exact) {
        if web?.video?.isLive == true {
            guard let web, let player, liveCanSeek else { return }
            let origin = playhead
            let delta = absolute - origin
            guard abs(delta) >= 0.05 else { return }
            seekTarget = (max(0, origin + delta), .now)
            player.seek(by: delta)
            web.liveRewind.seek(by: delta)
            transport.behindLive = web.liveRewind.shownBehind(at: Date())
            transport.setNeedsDisplay()
            showChrome(autoHide: true)
            MidgarLog.notice("A live web video seeks \(String(format: "%+.1f", delta)) s, \(String(format: "%.1f", transport.behindLive)) s behind",
                             category: .playback)
            return
        }
        guard !isOnLibraryChannel else { return }
        let target = min(max(absolute, 0), max(duration - 1, 0))
        if let stream, !stream.isDirectPlay, target < streamOffset - 0.5 {
            guard mode == .exact else { return }
            seekTarget = (target, .now)
            veil(at: target)
            reloadStream(at: target, freshSession: false, paused: player?.state.isPaused ?? false)
            return
        }
        if mode == .exact, abs(target - position) >= Self.jumpWorthReturning { veil(at: target) }
        seekTarget = (target, .now)
        stills?.titleSeeks(true)
        if arriving?.isOpen == true { arriving = nil }
        player?.seek(to: target - streamOffset, mode: mode)
        controls?.seeked(to: target)
        showChrome(autoHide: true)
    }

    /// Back to the start of the title, playing on if it was playing; on a channel made from the library, out of the channel.
    func startOver() {
        if isOnLibraryChannel { return watchFromStart() }
        seek(to: 0)
    }


    /// Shows Skip Intro, Skip Credits and the like inside a segment, or skips it at once when this title's rules or
    /// Settings say so (once per segment, so seeking back into it plays it), then offers Undo Skip for a few seconds. The
    /// credits are only offered to someone rating and reading over them, and not while the Up Next card is on its way: it
    /// would push the button off the moment it came.
    func updateSkip() {
        if let undo {
            if ContinuousClock.now < undo.until { return }
            self.undo = nil
        }
        let now = position
        if let segment = segments.first(where: { now >= $0.startSecs && now < $0.endSecs - 1 }), card == nil {
            switch skipDecision(for: segment) {
            case .ignore:
                if !skip.isHidden { skip.isHidden = true }
            case .skip where !autoSkipped.contains(segment) && !(segment.isCredits && afterword.isOpen):
                autoSkipped.insert(segment)
                seek(to: segment.endSecs)
                offerUndo(returningTo: now)
            case .skip, .offer:
                guard !isCardComing else { return skip.isHidden = true }
                showSkip(title: skipTitle(of: segment), symbol: "forward.end.fill")
            }
        } else if !skip.isHidden {
            skip.isHidden = true
        }
    }

    func showSkip(title: String, symbol: Symbol) {
        skip.title = title
        skip.symbol = symbol
        if skip.isHidden {
            skip.isHidden = false
            setNeedsLayout()
        }
    }

    func offerUndo(returningTo position: Double) {
        undo = (position, ContinuousClock.now.advanced(by: PlaybackTiming.autoSkipUndoWindow))
        showSkip(title: String(localized: "Undo Skip"), symbol: "arrow.uturn.backward")
    }

    func skipSegment() {
        if let undo {
            self.undo = nil
            skip.isHidden = true
            seek(to: undo.returnTo)
            return
        }
        let now = position
        guard let segment = segments.first(where: { now >= $0.startSecs && now < $0.endSecs }) else { return }
        if segment.isCredits && segment.endSecs >= duration - 2 {
            close()
        } else {
            seek(to: segment.endSecs)
        }
    }
}
