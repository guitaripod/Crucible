import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// What Picture First keeps for one player: the readout over the picture and where the hand is.
@MainActor
final class PictureFirstHand {
    let readout = PictureFirstReadout()
    /// The viewer asked for the transport (the pointer on its band, X on a gamepad); it comes and goes as it always does
    /// until it hides, and then the picture is left alone again.
    var summoned = false
    /// The primary button went down on the picture here, and whether the hand has since dragged it into a scrub.
    var press: (start: Point, last: Point, at: Double, scrubbing: Bool)?
    var glide: ScrubGlide?
    var catches: ScrubDetents?
    var dial = JogDial()
    var lastTilt: Double?
    /// The skips of a run on one side, which the word over the picture adds up.
    var run: (forward: Bool, count: Int, at: Double)?
    var linger: Task<Void, Never>?
    var pointerRest: Task<Void, Never>?
    var pointerAwake = false
    var hinted = false
}

/// Picture First on Linux (`PictureFirst`): nothing over the picture while it plays. The pointer shows over the picture but
/// brings nothing with it; on the transport's band at the foot of the window it brings the transport, as X does on a
/// gamepad. A drag across the picture scrubs, finer when slow and coarser when fast, catching on chapters, intros and
/// credits; the wheel or a touchpad and the triggers scan as they always do; the right stick turned in circles is a jog
/// wheel. While any of them moves, and when a skip lands or the title pauses, a hairline and the time show in the black
/// around the picture instead of the transport, and a run of skips says what it added up to. The player's menu switches
/// it on and off.
extension PlayerScreen {
    /// Picture First suits the titles the transport would otherwise cover: a title from the server, or a file.
    var offersPictureFirst: Bool {
        switch source {
        case .plex, .file: true
        case .web, .live: false
        }
    }

    /// Whether the picture is being left alone now: Picture First is on, the full player is up and the viewer has not asked
    /// for the transport.
    var keepsPictureClear: Bool {
        guard let hand = pictureFirst, !hand.summoned else { return false }
        return !isMini && preroll == nil
    }

    func installPictureFirstIfWanted() {
        guard offersPictureFirst, PictureFirst.isEnabled, pictureFirst == nil else { return }
        let hand = PictureFirstHand()
        pictureFirst = hand
        insertSubview(hand.readout, below: transport)
        hideChromeForPictureFirst()
        MidgarLog.notice("Picture First on (Linux)", category: .playback)
        setNeedsLayout()
    }

    /// Switches Picture First for this player and the ones after it.
    func setPictureFirst(_ on: Bool) {
        PictureFirst.isEnabled = on
        MidgarLog.notice("Picture First \(on ? "on" : "off") while playing (Linux)", category: .playback)
        guard on else {
            removePictureFirst()
            showChrome(autoHide: true)
            return
        }
        installPictureFirstIfWanted()
    }

    func removePictureFirst() {
        guard let hand = pictureFirst else { return }
        hand.linger?.cancel()
        hand.pointerRest?.cancel()
        hand.readout.tearDown()
        hand.readout.removeFromSuperview()
        pictureFirst = nil
        pacePlayheadReports()
    }

    /// The player's menu row for the mode.
    func pictureFirstMenuEntry() -> ContextMenuView.Entry? {
        guard offersPictureFirst, !isMini else { return nil }
        let on = pictureFirst != nil
        return .action(ContextMenuView.Action(PictureFirst.title, detail: PictureFirst.settingsSection, isChecked: on) { [weak self] in
            self?.setPictureFirst(!on)
        })
    }

    // MARK: Layout and what plays

    func layoutPictureFirst() {
        guard let hand = pictureFirst else { return }
        hand.readout.frame = pictureStage
        hand.readout.alpha = isMini ? 0 : 1
        placeReadoutAroundPicture()
    }

    /// Keeps the readout to the black around the picture, whose shape the title settles only once its first frame is
    /// decoded (after the first layout), and gives the first-run hint as soon as there is a picture to put it under.
    private func placeReadoutAroundPicture() {
        guard let hand = pictureFirst else { return }
        hand.readout.picture = shownPicture(in: Rect(origin: .zero, size: pictureStage.size))
        hand.readout.longest = Formatters.timestamp(max(duration, 0))
        hand.readout.stepsAside = card != nil
        guard !hand.hinted, window != nil, hand.readout.picture.width > 0, player?.state.videoWidth ?? 0 > 0 else { return }
        hand.hinted = true
        guard PictureFirst.takeHint() else { return }
        hand.readout.showHint(Theme.current.density == .desk ? PictureFirst.Hint.desk.text : PictureFirst.Hint.pad.text)
    }

    /// Where the picture shows in `room`: the whole of it when the framing fills it, else the title's shape fitted inside.
    private func shownPicture(in room: Rect) -> Rect {
        let framing = tweaks.title.framing
        guard framing != .fill, framing != .stretch, tweaks.title.zoom <= 0, let state = player?.state, state.videoWidth > 0,
              state.videoHeight > 0 else { return room }
        var aspect = Float(state.videoWidth) / Float(state.videoHeight)
        switch framing {
        case .wide: aspect = 16.0 / 9.0
        case .standard: aspect = 4.0 / 3.0
        case .scope: aspect = 2.39
        default: break
        }
        if tweaks.title.rotation % 180 != 0 { aspect = 1 / aspect }
        let width = min(room.width, room.height * aspect)
        let height = width / aspect
        return Rect(x: (room.midX - width / 2).rounded(), y: (room.midY - height / 2).rounded(), width: width.rounded(), height: height.rounded())
    }

    /// The playhead moved or the title paused or played: the readout follows it while no scrub has it, and lingers a
    /// moment before leaving the picture once the title plays on.
    func pictureFirstStateChanged(paused: Bool, wasPaused: Bool) {
        guard let hand = pictureFirst else { return }
        placeReadoutAroundPicture()
        guard scan == nil else { return }
        if hand.readout.isShown || paused { showRestingReadout() }
        if paused {
            hand.linger?.cancel()
            hand.linger = nil
            if keepsPictureClear { hand.readout.setShown(true) }
        } else if wasPaused {
            lingerReadout()
        }
    }

    // MARK: The readout instead of the transport

    /// Where the transport would have come up for a key, a skip, a seek or a pause, the readout shows instead.
    func showReadoutInstead() {
        guard let hand = pictureFirst else { return }
        if scan == nil { showRestingReadout() }
        hand.readout.setShown(true)
        pacePlayheadReports()
        if player?.state.isPaused == false, scan == nil { lingerReadout() }
    }

    private func showRestingReadout() {
        guard let hand = pictureFirst, duration > 0 else { return }
        let at = min(max(playhead, 0), duration)
        hand.readout.show(place: at / duration, time: Formatters.timestamp(at), detail: "−" + Formatters.timestamp(max(duration - at, 0)),
                          origin: nil)
    }

    private func lingerReadout() {
        guard let hand = pictureFirst else { return }
        hand.linger?.cancel()
        hand.linger = Task { [weak self] in
            try? await Task.sleep(for: .seconds(PictureFirst.readoutLinger))
            guard !Task.isCancelled, let self, let hand = self.pictureFirst, self.scan == nil, self.player?.state.isPaused == false else { return }
            hand.linger = nil
            hand.readout.setShown(false)
            self.pacePlayheadReports()
        }
    }

    /// A scan or a scrub shows where it points and how far it has come.
    func showScanInReadout(_ scan: PlayerScan) {
        guard let hand = pictureFirst, duration > 0 else { return }
        hand.linger?.cancel()
        hand.readout.show(place: scan.target / duration, time: Formatters.timestamp(scan.target),
                          detail: PictureFirst.shift(scan.target - scan.origin), origin: scan.origin / duration)
        hand.readout.setShown(true)
        pacePlayheadReports()
    }

    /// A skip landed: a run on one side adds up in the word over the picture.
    func noteQuietSkip(forward: Bool) {
        guard let hand = pictureFirst, keepsPictureClear else { return }
        let now = Window.now()
        let count = hand.run.flatMap { $0.forward == forward && now - $0.at < PictureTaps.runGap ? $0.count + 1 : nil } ?? 1
        hand.run = (forward, count, now)
        let seconds = forward ? Preferences.skipForwardSeconds : -Preferences.skipBackSeconds
        hand.readout.showFlash(PictureFirst.skipped(seconds * count), along: forward ? 5.0 / 6 : 1.0 / 6)
    }

    private func hideChromeForPictureFirst() {
        hideTask?.cancel()
        chrome.set(0, animation: .timed(duration: 0.25, curve: .easeInOut))
        transport.hidesPointer = true
        placeSubtitles()
        startAnimating()
    }

    // MARK: The pointer

    /// The pointer moved over the player. Over the picture it shows itself for a moment and nothing else; on the
    /// transport's band it brings the transport, which then comes and goes as it always does. Returns whether the move is
    /// taken here.
    func pictureFirstPointerMoved(overBar: Bool) -> Bool {
        guard let hand = pictureFirst, keepsPictureClear else { return false }
        if overBar {
            hand.summoned = true
            return false
        }
        hand.pointerAwake = true
        window?.setCursor(.default)
        hand.pointerRest?.cancel()
        hand.pointerRest = Task { [weak self] in
            try? await Task.sleep(for: Self.chromeRest)
            guard !Task.isCancelled, let self, let hand = self.pictureFirst, self.keepsPictureClear, hand.press == nil else { return }
            hand.pointerAwake = false
            self.window?.setCursor(.hidden)
        }
        return true
    }

    /// The primary button went down on the picture: a click or a drag into a scrub, told apart once the hand moves.
    func pictureFirstPressed(at point: Point) -> Bool {
        guard let hand = pictureFirst, keepsPictureClear, player != nil else { return false }
        hand.press = (point, point, Window.now(), false)
        return true
    }

    /// The hand dragged the picture: past a few points across, a scrub, the picture itself the preview.
    func pictureFirstDragged(to point: Point) -> Bool {
        guard let hand = pictureFirst, var press = hand.press else { return false }
        let now = Window.now()
        let dx = point.x - press.last.x
        if !press.scrubbing {
            let across = point.x - press.start.x
            let down = point.y - press.start.y
            guard abs(across) >= Theme.current.metrics.tv(12), abs(across) > abs(down) else {
                hand.press = press
                return true
            }
            press.scrubbing = beginPictureScrub(hand)
        }
        if press.scrubbing { movePictureScrub(hand, by: dx, over: now - press.at) }
        press.last = point
        press.at = now
        hand.press = press
        return true
    }

    /// The button came up: a drag lands its scrub, a click does what a click on the picture does.
    func pictureFirstReleased() -> Bool {
        guard let hand = pictureFirst, let press = hand.press else { return false }
        hand.press = nil
        if press.scrubbing {
            hand.glide = nil
            hand.catches = nil
            endScan()
        } else {
            clickedPicture()
        }
        return true
    }

    private func beginPictureScrub(_ hand: PictureFirstHand) -> Bool {
        guard let started = beginScan(.glide, from: playhead) else { return false }
        hand.glide = ScrubGlide(from: started.origin, duration: duration, width: Double(max(pictureStage.width, 1)))
        hand.catches = ScrubDetents(origin: started.origin, chapters: stream?.chapters ?? [], segments: segments)
        return true
    }

    private func movePictureScrub(_ hand: PictureFirstHand, by points: Float, over seconds: Double) {
        guard var glide = hand.glide, let scan, scan.source == .glide else { return }
        glide.move(by: Double(points), over: max(seconds, 1.0 / 240))
        hand.glide = glide
        let target = hand.catches.map { catches in
            var catches = catches
            let caught = catches.resolve(glide.target, reach: glide.reach(points: Double(Theme.current.metrics.tv(24))))
            hand.catches = catches
            return caught
        } ?? glide.target
        scan.lastInput = Window.now()
        scan.move(to: target, duration: duration)
        showScanTarget(scan)
    }

    // MARK: The gamepad

    /// The right stick turned in circles moves through the title like a jog wheel: a slow turn finely, a quick one
    /// coarsely, clockwise ahead. A stick at rest or nudged moves nothing.
    func pictureFirstTilted(x: Float, y: Float) -> Bool {
        guard let hand = pictureFirst, keepsPictureClear, player != nil, duration > 0 else { return false }
        let now = Window.now()
        let elapsed = hand.lastTilt.map { now - $0 } ?? 1.0 / 60
        hand.lastTilt = now
        let turns = hand.dial.turns(x: Double(x), y: Double(y), over: elapsed)
        guard hand.dial.isEngaged else { return true }
        let scan = self.scan?.source == .jog ? self.scan : beginScan(.jog, from: playhead)
        guard let scan else { return true }
        scan.lastInput = now
        guard turns != 0 else { return true }
        scan.move(to: scan.target + hand.dial.seconds(for: turns), duration: duration)
        showScanTarget(scan)
        return true
    }

    /// X on a gamepad brings the transport, or sends it away again.
    func pictureFirstSummon() -> Bool {
        guard let hand = pictureFirst, !isMini, preroll == nil else { return false }
        if hand.summoned, chromeShown {
            hand.summoned = false
            hideChromeForPictureFirst()
            return true
        }
        hand.summoned = true
        hand.readout.setShown(false)
        showChrome(autoHide: true)
        return true
    }
}
