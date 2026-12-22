import AVKit
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import GameController
import MidgarCore
import UIKit

/// Picture First on Apple TV: the system player runs with no controls of its own, and the Siri Remote moves through the title
/// with nothing over the picture but the hairline and the time while it does (`PictureFirstStage`).
///
/// While the title is paused, a swipe across the clickpad glides through it, finer when slow and coarser when fast, with the
/// picture as the preview; a thumb resting or brushing the clickpad moves nothing until it has travelled a deliberate
/// distance, and while the title plays a swipe scrubs nothing at all. Another swipe soon after carries on the same scrub, and
/// it lands a moment after the thumb lifts, at once on a click, or goes back to where it began on Menu. A thumb circling the clickpad's ring turns it like a jog wheel. A click on
/// the left or right skips, a click in the middle or Play/Pause plays and pauses, and holding a side runs or jumps as
/// Settings says. A long swipe down (or a click at the bottom) brings back the system's controls, with every menu, until they
/// hide again. A skip the title offers (Skip Intro) waits quietly in the corner for a click, a second offer beside it for a
/// click at the top, and Menu outside a scrub closes the player.
@MainActor
final class TVPictureFirst: NSObject, UIGestureRecognizerDelegate {
    private weak var coordinator: TVPlayerCoordinator?
    private let stage = PictureFirstStage(style: .television, flashSize: 44, travel: 40)
    private let offerLabel = UILabel()
    private var recognizers: [UIGestureRecognizer] = []
    private var link: CADisplayLink?
    private var stills: ScrubStillSource?
    private var lastTranslation: CGPoint = .zero
    private var lastMove: CFTimeInterval = 0
    private var swipeIsScrub = false
    /// Where the thumb was when the swipe began, for the travel it must make before it scrubs or calls the controls.
    private var swipeStart: CGPoint = .zero
    /// Whether the swipe under way may still turn into a scrub or a call for the controls.
    private var swipeUndecided = false
    private var landTask: Task<Void, Never>?
    /// What a click takes, then what a click at the top does.
    private var offers: [TVPlayerOffer] = []
    private var takeOffer: ((TVPlayerOffer) -> Void)?
    private var controlsShown = false
    private var run: (direction: SkipRule.Direction, count: Int, at: CFTimeInterval)?
    private var held: (forward: Bool, began: CFTimeInterval)?
    private var jog = JogDial()
    private var jogTurns = 0.0
    private var jogDrives = false
    private var lastJog: CFTimeInterval = 0
    private weak var ringPad: GCMicroGamepad?
    /// Whether the thumb rests on the clickpad's ring, where a swipe down is the wheel turning, not a call for the controls.
    private var ringTouched = false

    /// How long after the thumb lifts a scrub waits for another swipe before it lands.
    private static let landDelay: Duration = .milliseconds(700)
    /// How far round the ring a thumb goes before the ring, not the swipe, moves the scrub.
    private static let jogTakeover = 0.4
    /// The clickpad's swipes are measured in the screen's points; this many cross the picture once, about two swipes right
    /// across the clickpad, so a short swipe moves a few seconds rather than a minute.
    private static let clickpadWidth = 2400.0
    /// How far across the clickpad a thumb travels before a swipe scrubs: a thumb resting or brushing it moves nothing.
    private static let scrubDeadZone = 110.0
    /// How far down the clickpad a swipe travels, mostly straight down, before the system's controls come.
    private static let controlsSwipe = 320.0
    /// The bottom of the screen a television may crop, which the readout stays above.
    private static let overscan: CGFloat = 60

    init(coordinator: TVPlayerCoordinator) {
        self.coordinator = coordinator
        super.init()
        offerLabel.font = UIFont.systemFont(ofSize: 30, weight: .semibold)
        offerLabel.textColor = UIColor.white.withAlphaComponent(0.92)
        offerLabel.alpha = 0
        offerLabel.layer.shadowColor = UIColor.black.cgColor
        offerLabel.layer.shadowOpacity = 0.6
        offerLabel.layer.shadowRadius = 8
        offerLabel.layer.shadowOffset = CGSize(width: 0, height: 2)
    }

    var isScrubbing: Bool { stage.glide != nil }

    // MARK: - On and off

    /// Takes the player's controls away and puts the stage over the picture, or points it at a new session's title.
    func install() {
        guard let coordinator else { return }
        let playerVC = coordinator.playerVC
        playerVC.loadViewIfNeeded()
        playerVC.showsPlaybackControls = false
        controlsShown = false
        if stage.superview == nil, let overlay = playerVC.contentOverlayView {
            stage.frame = overlay.bounds
            stage.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            overlay.addSubview(stage)
            offerLabel.translatesAutoresizingMaskIntoConstraints = false
            overlay.addSubview(offerLabel)
            NSLayoutConstraint.activate([
                offerLabel.trailingAnchor.constraint(equalTo: overlay.safeAreaLayoutGuide.trailingAnchor),
                offerLabel.bottomAnchor.constraint(equalTo: overlay.safeAreaLayoutGuide.bottomAnchor, constant: -70),
            ])
            stage.bottomInset = Self.overscan
            stage.showHintOnce(PictureFirst.Hint.remote.text)
        }
        if recognizers.isEmpty { installRecognizers(on: playerVC.view) }
        wire()
        startTicking()
        watchRing()
        MidgarLog.notice("Picture First on ratingKey=\(coordinator.request.ratingKey) (tvOS)", category: .playback)
    }

    /// Gives the player its own controls back for good: Picture First was turned off, or the player is going away.
    func remove() {
        landTask?.cancel()
        stage.endScrub(landing: false)
        link?.invalidate()
        link = nil
        stopWatchingRing()
        for recognizer in recognizers { recognizer.view?.removeGestureRecognizer(recognizer) }
        recognizers = []
        stills?.onChange = nil
        stills = nil
        offerLabel.removeFromSuperview()
        stage.tearDown()
        coordinator?.playerVC.showsPlaybackControls = true
    }

    /// The session on screen is going away (the next episode follows, or the player closes): a scrub under way is dropped.
    func sessionEnded() {
        landTask?.cancel()
        landTask = nil
        stage.endScrub(landing: false)
        clearOffers()
    }

    private func wire() {
        guard let coordinator, let session = coordinator.session else { return }
        stage.onScrubbing = { [weak session] scrubbing, landing in
            session?.viewerScrubbing(scrubbing, landing: landing)
        }
        stage.onSeek = { [weak self, weak session] seconds in
            self?.coordinator?.viewerActed()
            session?.viewerNavigated()
            session?.seek(toAbsolute: seconds)
        }
        stage.detents = { [weak session] origin in
            ScrubDetents(origin: origin, chapters: session?.stream?.chapters ?? [], segments: session?.stream?.segments ?? [])
        }
        stage.chase = session.stream?.isDirectPlay == true ? { [weak session] seconds, done in
            guard let session, let player = session.player else { return done() }
            let clock = CMTime(seconds: max(seconds - session.streamOffset, 0), preferredTimescale: 600)
            player.seek(to: clock, toleranceBefore: .positiveInfinity, toleranceAfter: .positiveInfinity) { _ in
                Task { @MainActor in done() }
            }
        } : nil
        followStills(of: session)
    }

    /// The server's stills of the file being played, when it made them; a title without them is covered by nothing but the time.
    private func followStills(of session: PlaybackSession) {
        guard let part = ScrubStills.part(of: session.stream?.media) else {
            stills = nil
            stage.stills = nil
            return
        }
        if (stills as? ServerScrubStills)?.partID == part.id { return }
        stills?.onChange = nil
        guard let api = coordinator?.api else { return }
        let server = ServerScrubStills(api: api, partID: part.id)
        server.isStreamStarved = { [weak session] in
            session?.player?.timeControlStatus == .waitingToPlayAtSpecifiedRate
        }
        server.onChange = { [weak self] in self?.stage.stillsChanged() }
        stills = server
        stage.stills = PictureFirstStage.Stills(
            offered: { [weak server] in server?.offersStills == true },
            image: { [weak server] seconds in server?.still(at: seconds)?.image }
        )
    }

    // MARK: - What plays

    private func startTicking() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(ticked))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 60, preferred: 30)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func ticked() {
        scanTicked()
        if ringPad == nil { watchRing() }
        guard let coordinator, let session = coordinator.session, let player = session.player, stage.window != nil else { return }
        var end = coordinator.request.durationSecs
        if end <= 0, let seconds = player.currentItem?.duration.seconds, seconds.isFinite, seconds > 0 {
            end = seconds + session.streamOffset
        }
        let position = session.absolutePosition ?? 0
        let playing = player.rate > 0 || player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        stage.update(position: position, duration: end, playing: playing, video: Self.picture(of: player.currentItem, in: stage.bounds))
        stage.stepsAside = session.isUpNextVisible
        stills?.playheadMoved(to: position)
    }

    /// Where the picture sits on the screen, fitted as the player fits it; tvOS does not say, so it is worked out from the
    /// picture's own shape.
    private static func picture(of item: AVPlayerItem?, in bounds: CGRect) -> CGRect {
        guard let size = item?.presentationSize, size.width > 0, size.height > 0 else { return .zero }
        return AVMakeRect(aspectRatio: size, insideRect: bounds)
    }

    // MARK: - The remote

    private func installRecognizers(on view: UIView) {
        let pan = UIPanGestureRecognizer(target: self, action: #selector(swiped(_:)))
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        add(pan, to: view)
        press(.select, #selector(selectPressed), on: view)
        press(.playPause, #selector(playPausePressed), on: view)
        press(.menu, #selector(menuPressed), on: view)
        press(.downArrow, #selector(downPressed), on: view)
        press(.upArrow, #selector(upPressed), on: view)
        let left = press(.leftArrow, #selector(leftPressed), on: view)
        let right = press(.rightArrow, #selector(rightPressed), on: view)
        for (tap, arrow, forward) in [(left, UIPress.PressType.leftArrow, false), (right, .rightArrow, true)] {
            let action = forward ? Preferences.holdRightAction : Preferences.holdLeftAction
            if let hold = coordinator?.holdRecognizers.first(where: { $0.allowedPressTypes.contains(NSNumber(value: arrow.rawValue)) }) {
                tap.require(toFail: hold)
            } else if action == .scan {
                let scan = UILongPressGestureRecognizer(target: self, action: forward ? #selector(scanAhead(_:)) : #selector(scanBack(_:)))
                scan.allowedPressTypes = [NSNumber(value: arrow.rawValue)]
                scan.minimumPressDuration = TVPlayerCoordinator.holdDuration
                add(scan, to: view)
                tap.require(toFail: scan)
            }
        }
    }

    @discardableResult
    private func press(_ type: UIPress.PressType, _ action: Selector, on view: UIView) -> UITapGestureRecognizer {
        let tap = UITapGestureRecognizer(target: self, action: action)
        tap.allowedPressTypes = [NSNumber(value: type.rawValue)]
        add(tap, to: view)
        return tap
    }

    private func add(_ recognizer: UIGestureRecognizer, to view: UIView) {
        recognizer.delegate = self
        view.addGestureRecognizer(recognizer)
        recognizers.append(recognizer)
    }

    /// The remote is Picture First's only while the system's controls are away and no card or alert holds the focus.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        !controlsShown && coordinator?.isUpNextCardVisible == false
    }

    /// Whether the title stands paused, the only time a swipe scrubs; buffering counts as playing.
    private var isPaused: Bool {
        guard let player = coordinator?.session?.player else { return false }
        return player.rate == 0 && player.timeControlStatus != .waitingToPlayAtSpecifiedRate
    }

    @objc private func swiped(_ pan: UIPanGestureRecognizer) {
        let translation = pan.translation(in: pan.view)
        switch pan.state {
        case .began:
            swipeStart = translation
            swipeIsScrub = false
            swipeUndecided = true
            landTask?.cancel()
            landTask = nil
        case .changed:
            if swipeUndecided { decideSwipe(at: translation) }
            guard swipeIsScrub, !jogDrives else { return }
            let now = CACurrentMediaTime()
            let points = Double(translation.x - lastTranslation.x) * stage.scrubWidth / Self.clickpadWidth
            lastTranslation = translation
            stage.moveScrub(by: points, over: now - lastMove)
            lastMove = now
        case .ended, .cancelled, .failed:
            swipeUndecided = false
            guard swipeIsScrub || isScrubbing else { return }
            swipeIsScrub = false
            landSoon()
        default:
            break
        }
    }

    /// Settles what a swipe is once it has gone far enough: a long one straight down calls the controls, and one across (or
    /// round the ring) scrubs while the title is paused or a scrub is under way. Until then the thumb moves nothing.
    private func decideSwipe(at translation: CGPoint) {
        let across = Double(translation.x - swipeStart.x)
        let down = Double(translation.y - swipeStart.y)
        if down >= Self.controlsSwipe, down > abs(across) * 2 {
            swipeUndecided = false
            showControls()
            return
        }
        guard isScrubbing || isPaused else { return }
        let turnsRing = ringTouched && hypot(across, down) >= Self.scrubDeadZone && abs(across) >= Self.scrubDeadZone / 2
        guard abs(across) >= Self.scrubDeadZone || turnsRing else { return }
        swipeUndecided = false
        swipeIsScrub = true
        if !isScrubbing {
            coordinator?.viewerActed()
            stage.beginScrub()
        }
        lastTranslation = translation
        lastMove = CACurrentMediaTime()
        jogTurns = 0
        jogDrives = false
    }

    /// The thumb lifted: the scrub lands in a moment, unless another swipe carries it on first.
    private func landSoon() {
        landTask?.cancel()
        landTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.landDelay)
            guard !Task.isCancelled, let self else { return }
            landTask = nil
            stage.endScrub(landing: true)
        }
    }

    private func landNow() {
        landTask?.cancel()
        landTask = nil
        stage.endScrub(landing: true)
    }

    @objc private func selectPressed() {
        if isScrubbing { return landNow() }
        if offers.isEmpty { return togglePlayback() }
        take(at: 0)
    }

    @objc private func upPressed() {
        guard !isScrubbing, offers.count > 1 else { return }
        take(at: 1)
    }

    private func take(at index: Int) {
        let offer = offers[index]
        let take = takeOffer
        clearOffers()
        take?(offer)
    }

    @objc private func playPausePressed() {
        if isScrubbing { landNow() }
        togglePlayback()
    }

    /// Menu calls off a scrub; otherwise it closes the player as the system's controls would, which never see the press
    /// while they are away, so it would leave the app instead.
    @objc private func menuPressed() {
        guard isScrubbing || landTask != nil else {
            coordinator?.closeOnMenu()
            return
        }
        callOffScrub()
    }

    private func callOffScrub() {
        landTask?.cancel()
        landTask = nil
        stage.endScrub(landing: false)
    }

    @objc private func downPressed() {
        showControls()
    }

    @objc private func leftPressed() { skip(.back) }

    @objc private func rightPressed() { skip(.forward) }

    private func togglePlayback() {
        guard let coordinator, let player = coordinator.session?.player else { return }
        coordinator.viewerActed()
        if player.rate > 0 || player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            player.pause()
        } else {
            player.play()
        }
    }

    /// A click on a side skips the distance Settings chose; clicks close together add up in one "+30 s".
    private func skip(_ direction: SkipRule.Direction) {
        guard let coordinator, let session = coordinator.session else { return }
        if isScrubbing { landNow() }
        coordinator.viewerActed()
        session.viewerNavigated()
        session.skip(direction)
        let now = CACurrentMediaTime()
        let count = run.flatMap { $0.direction == direction && now - $0.at < PictureTaps.runGap ? $0.count + 1 : nil } ?? 1
        run = (direction, count, now)
        let seconds = direction == .back ? -Preferences.skipBackSeconds : Preferences.skipForwardSeconds
        stage.showFlash(PictureFirst.skipped(seconds * count), along: direction == .back ? 1.0 / 6 : 5.0 / 6)
        stage.showBriefly()
    }

    @objc private func scanBack(_ hold: UILongPressGestureRecognizer) { scan(hold, forward: false) }

    @objc private func scanAhead(_ hold: UILongPressGestureRecognizer) { scan(hold, forward: true) }

    /// A side held while Settings leaves it to scan: the scrub runs on its own, slowly at first and then faster, and lands
    /// when the click comes up.
    private func scan(_ hold: UILongPressGestureRecognizer, forward: Bool) {
        switch hold.state {
        case .began:
            landTask?.cancel()
            landTask = nil
            coordinator?.viewerActed()
            stage.beginScrub()
            held = (forward, CACurrentMediaTime())
            lastMove = CACurrentMediaTime()
        case .changed:
            break
        case .ended:
            held = nil
            landNow()
        default:
            held = nil
            callOffScrub()
        }
    }

    /// Moves a held scan along, once a frame while a side is held.
    private func scanTicked() {
        guard let held, let target = stage.glide?.target else { return }
        let now = CACurrentMediaTime()
        let speed = ScrubGlide.holdSpeed(held: now - held.began, duration: stage.duration)
        stage.placeScrub(at: target + (held.forward ? speed : -speed) * (now - lastMove))
        lastMove = now
    }

    // MARK: - The ring

    /// The Siri Remote's clickpad as a jog wheel: a thumb circling its ring moves the scrub by turns, a few seconds a turn
    /// when slow and a minute and a half when fast (`JogDial`).
    private func watchRing() {
        guard let pad = GCController.controllers().compactMap(\.microGamepad).first else { return }
        pad.reportsAbsoluteDpadValues = true
        pad.dpad.valueChangedHandler = { [weak self] _, x, y in
            Task { @MainActor in self?.ringMoved(x: Double(x), y: Double(-y)) }
        }
        ringPad = pad
    }

    private func stopWatchingRing() {
        ringPad?.dpad.valueChangedHandler = nil
        ringPad?.reportsAbsoluteDpadValues = false
        ringPad = nil
    }

    private func ringMoved(x: Double, y: Double) {
        let now = CACurrentMediaTime()
        defer { lastJog = now }
        ringTouched = (x * x + y * y).squareRoot() >= JogDial.reach
        guard isScrubbing, swipeIsScrub || jogDrives else {
            jog = JogDial()
            return
        }
        let turns = jog.turns(x: x, y: y, over: lastJog == 0 ? 1.0 / 60 : now - lastJog)
        guard jog.isEngaged, turns != 0 else { return }
        jogTurns += turns
        if !jogDrives, abs(jogTurns) >= Self.jogTakeover { jogDrives = true }
        guard jogDrives, let target = stage.scrubTarget else { return }
        stage.placeScrub(at: target + jog.seconds(for: turns))
    }

    // MARK: - The system's controls

    /// Brings back the player's own transport bar and menus; Picture First takes the remote again once they hide.
    func showControls() {
        guard let coordinator, !controlsShown else { return }
        if isScrubbing { landNow() }
        controlsShown = true
        stage.alpha = 0
        offerLabel.alpha = 0
        coordinator.playerVC.showsPlaybackControls = true
        MidgarLog.notice("Picture First lent the remote to the controls ratingKey=\(coordinator.request.ratingKey)", category: .playback)
    }

    /// The transport bar has gone: the remote is Picture First's again.
    func transportBarHid() {
        guard controlsShown, let coordinator else { return }
        controlsShown = false
        coordinator.playerVC.showsPlaybackControls = false
        MidgarLog.notice("Picture First took the remote back ratingKey=\(coordinator.request.ratingKey)", category: .playback)
        UIView.animate(withDuration: 0.25) {
            self.stage.alpha = 1
            if !self.offers.isEmpty { self.offerLabel.alpha = 1 }
        }
    }

    /// A jump a held side made, said in the middle of the picture the way a skip is.
    func showJump(_ text: String) {
        stage.showFlash(text, along: 0.5)
        stage.showBriefly()
    }

    // MARK: - Offers

    /// What the title offers (Skip Intro, Undo Skip, Rate & Comments), waiting in the corner for a click instead of a button over
    /// the picture. The first of two is the click's; the other says it takes one at the top.
    func showOffers(_ next: [TVPlayerOffer], take: @escaping (TVPlayerOffer) -> Void) {
        takeOffer = take
        guard next.map(\.title) != offers.map(\.title) else { return }
        offers = Array(next.prefix(2))
        let text = NSMutableAttributedString()
        for (index, offer) in offers.enumerated().reversed() {
            if index == 1 { text.append(Self.glyph("chevron.up", color: UIColor.white.withAlphaComponent(0.6))) }
            text.append(Self.glyph(offer.symbol, color: .white))
            text.append(NSAttributedString(string: offer.title + (index == 0 ? "" : "        ")))
        }
        offerLabel.attributedText = text
        guard !controlsShown else { return }
        UIView.animate(withDuration: 0.25) { self.offerLabel.alpha = 1 }
    }

    private static func glyph(_ symbol: String, color: UIColor) -> NSAttributedString {
        let text = NSMutableAttributedString(attachment: NSTextAttachment(image: UIImage(systemName: symbol)?.withTintColor(color, renderingMode: .alwaysOriginal) ?? UIImage()))
        text.append(NSAttributedString(string: "  "))
        return text
    }

    func clearOffers() {
        offers = []
        takeOffer = nil
        UIView.animate(withDuration: 0.25) { self.offerLabel.alpha = 0 }
    }

    #if DEBUG
    /// A swipe with no thumb, for a debug walk: `points` across the screen over `seconds`, then lifted.
    func debugGlide(points: Double, over seconds: Double) async {
        coordinator?.viewerActed()
        stage.beginScrub()
        let steps = max(Int(seconds * 60), 1)
        for _ in 0..<steps {
            stage.moveScrub(by: points / Double(steps), over: seconds / Double(steps))
            try? await Task.sleep(for: .milliseconds(16))
        }
        landSoon()
    }

    /// A press of the remote, for a debug walk.
    func debugPress(_ name: String) -> Bool {
        switch name {
        case "select": selectPressed()
        case "playpause": playPausePressed()
        case "menu": menuPressed()
        case "down": downPressed()
        case "up": upPressed()
        case "left": leftPressed()
        case "right": rightPressed()
        default: return false
        }
        return true
    }
    #endif
}
