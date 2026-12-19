import AVKit
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
@preconcurrency import UIKit

/// Picture First on iPhone, iPad and Mac (`PictureFirstSurface`): which controls a playback carries, the surface's link to
/// the session, and the switch between it and the player with controls while something plays.
extension PlayerCoordinator {
    /// Puts the controls this playback starts with on the system player: Picture First's surface when the viewer chose it,
    /// else the deck on a phone and the system's own controls everywhere, each with the scrub preview.
    func installControls(on playerVC: AVPlayerViewController) {
        guard !PictureFirst.isEnabled else { return installSurface(on: playerVC) }
        playerVC.showsPlaybackControls = true
        if playerVC.traitCollection.userInterfaceIdiom == .phone {
            installDeck(on: playerVC)
        }
        installScrubPreview(on: playerVC)
    }

    /// Takes off whatever controls are on the player, and the player out of the screen that carried them, before it is given others.
    private func removeControls(from playerVC: AVPlayerViewController) {
        stopDeck()
        moreButton?.remove()
        moreButton = nil
        scrubPreview?.remove()
        scrubPreview = nil
        surface?.tearDown()
        surface = nil
        playerVC.videoGravity = .resizeAspect
        if playerVC.parent != nil {
            playerVC.willMove(toParent: nil)
            playerVC.view.removeFromSuperview()
            playerVC.removeFromParent()
        }
        screen = nil
    }

    private func installSurface(on playerVC: AVPlayerViewController) {
        playerVC.loadViewIfNeeded()
        playerVC.showsPlaybackControls = false
        let surface = PictureFirstSurface()
        surface.onTogglePlayback = { [weak self] in self?.togglePlayback() }
        surface.onSkip = { [weak self] direction in
            self?.viewerActed()
            self?.session.skip(direction)
        }
        surface.onMove = { [weak self] seconds in
            self?.viewerActed()
            self?.session.move(by: seconds, reason: "picture first")
        }
        surface.onScrubbing = { [weak self] scrubbing, landing in
            self?.session.viewerScrubbing(scrubbing, landing: landing)
        }
        surface.onSeek = { [weak self] seconds in
            self?.viewerActed()
            self?.session.seek(toAbsolute: seconds)
        }
        surface.detents = { [weak self] origin in
            ScrubDetents(origin: origin, chapters: self?.session.stream?.chapters ?? [], segments: self?.session.stream?.segments ?? [])
        }
        surface.menu = { [weak self] in self?.pictureFirstMenu() ?? UIMenu() }
        surface.onFill = { [weak self] fills in
            self?.playerVC?.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        }
        surface.onClose = { [weak self] in self?.close() }
        surface.onLeave = { [weak self] in self?.setPictureFirst(false) }
        surface.passThrough = playerVC.contentOverlayView
        self.surface = surface
        startDeck()
        followScrubStills()
        MidgarLog.notice("Picture First on ratingKey=\(request.ratingKey)", category: .playback)
    }

    /// Lets the picture itself follow a scrub where it can do so quickly: a file played as it is, on the device or from the
    /// server. A stream the server converts has its picture covered by stills instead, or by nothing but the time.
    func followChase() {
        guard let surface else { return }
        let follows = request.offline != nil || session.stream?.isDirectPlay == true
        surface.chase = follows ? { [weak self] seconds, done in
            guard let self, let player = session.player else { return done() }
            let clock = CMTime(seconds: max(seconds - session.streamOffset, 0), preferredTimescale: 600)
            player.seek(to: clock, toleranceBefore: .positiveInfinity, toleranceAfter: .positiveInfinity) { _ in
                Task { @MainActor in done() }
            }
        } : nil
    }

    /// Where the title ends on the timeline the surface scrubs: the length the server gave, which the session's own seeks and
    /// skips keep to. A stream the server converts knows only what it has made so far (just after a seek, next to nothing),
    /// so the player's length counts only for a title the server gave none.
    private func titleEnd(of player: AVPlayer) -> Double {
        if request.durationSecs > 0 { return request.durationSecs }
        if let seconds = player.currentItem?.duration.seconds, seconds.isFinite, seconds > 0 {
            return seconds + session.streamOffset
        }
        return 0
    }

    /// Once a frame: where the title is and where its picture sits, for the surface.
    func tickSurface(_ surface: PictureFirstSurface) {
        guard let playerVC, surface.window != nil, let player = session.player else { return }
        let position = session.absolutePosition ?? 0
        let playing = player.rate > 0 || player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        surface.update(
            position: position,
            duration: titleEnd(of: player),
            playing: playing,
            video: surface.convert(playerVC.videoBounds, from: playerVC.view)
        )
        surface.stage.stepsAside = session.isUpNextVisible
    }

    /// The player's menu as Picture First opens it under the finger: the tracks and the rest, then filling the screen, the
    /// player with controls, and closing.
    func pictureFirstMenu() -> UIMenu {
        let fills = surface?.fills == true
        let shape = UIAction(
            title: fills
                ? String(localized: "Fit to Screen", comment: "Picture First menu item that shows the whole picture again")
                : String(localized: "Fill Screen", comment: "Picture First menu item that zooms the picture to fill the screen"),
            image: UIImage(systemName: fills ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
        ) { [weak self] _ in self?.surface?.setFills(!fills) }
        let leave = UIAction(title: PictureFirst.leave, image: UIImage(systemName: "slider.horizontal.below.rectangle")) { [weak self] _ in
            self?.setPictureFirst(false)
        }
        let close = UIAction(title: String(localized: "Close Player"), image: UIImage(systemName: "xmark")) { [weak self] _ in
            Haptics.light()
            self?.close()
        }
        var tail: [UIMenuElement] = [shape, leave]
        if canMinimize {
            tail.append(UIAction(
                title: String(localized: "Minimize", comment: "Accessibility label of the player's minimize button"),
                image: UIImage(systemName: "chevron.down")
            ) { [weak self] _ in self?.minimize() })
        }
        tail.append(close)
        return UIMenu(children: [
            UIMenu(options: .displayInline, children: playerMenu(customizing: false).children),
            UIMenu(options: .displayInline, children: tail),
        ])
    }

    /// Turns Picture First on or off for this playback and the ones after it. The picture and the sound go on: only the
    /// controller that carries the player changes, swapped without animation, and playback that was running runs on.
    func setPictureFirst(_ on: Bool) {
        PictureFirst.isEnabled = on
        viewerActed()
        guard on != (surface != nil), !isDocked, !isFinishing, !isInPiP, let playerVC else { return }
        let shown: UIViewController = screen ?? playerVC
        guard let host = shown.presentingViewController, shown.presentedViewController == nil, !shown.isBeingDismissed else { return }
        let wasPlaying = (session.player?.rate ?? 0) > 0
        MidgarLog.notice("Picture First \(on ? "on" : "off") while playing ratingKey=\(request.ratingKey)", category: .playback)
        isChangingPresentation = true
        shown.dismiss(animated: false) { [weak self] in
            guard let self, !isFinishing else { return }
            removeControls(from: playerVC)
            installControls(on: playerVC)
            let presented = presentation(of: playerVC, in: host)
            if presented === playerVC {
                stopDeckClock()
                installMoreButton(on: playerVC)
            }
            host.present(presented, animated: false) { [weak self] in
                guard let self else { return }
                isChangingPresentation = false
                if presented !== playerVC {
                    handControlsToDeck()
                    startDeck()
                }
                if wasPlaying, session.player?.rate == 0 { session.player?.play() }
            }
        }
    }
}
