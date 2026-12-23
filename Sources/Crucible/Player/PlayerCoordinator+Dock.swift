import AVKit
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
@preconcurrency import UIKit

extension PlayerCoordinator {
    /// What the bar shows for the item playing now.
    var nowPlayingMetadata: PlaybackMetadata? { request.metadata }

    /// Where the item playing now is, on the title's own clock.
    var currentPosition: Double? { session.absolutePosition }

    /// The item this player plays, so starting the same title again opens this player instead of a second one.
    var playingRatingKey: String { request.ratingKey }

    /// Whether this window has a bar that would take the player if it were minimized now. The bar's own view is out of the window
    /// while the full player is presented over it, so the window is not asked: a dock at all means the window it belongs to has one.
    var canMinimize: Bool {
        guard !isFinishing, let dock else { return false }
        return dock.active === self
    }

    /// The system player's full screen is going away. Swiping it down shrinks it into the bar above the tab bar and it plays on;
    /// its close button stops playback there and then, so nothing is left playing to close a second time.
    nonisolated func playerViewController(
        _ playerViewController: AVPlayerViewController,
        willEndFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator
    ) {
        MainActor.assumeIsolated {
            let wasPlaying = (session.player?.rate ?? 0) > 0
            let swipedDown = coordinator.initiallyInteractive
            noteFullScreenEnding(swipedDown: swipedDown)
            MidgarLog.notice("Player full screen ending swipedDown=\(swipedDown) playing=\(wasPlaying)", category: .playback)
            if !isInPiP, swipedDown {
                coordinator.notifyWhenInteractionChanges { [weak self] context in
                    guard !context.isCancelled else { return }
                    MainActor.assumeIsolated { self?.revealDock() }
                }
            } else if !isInPiP {
                session.player?.pause()
            }
            _ = coordinator.animate(alongsideTransition: nil) { [weak self] context in
                guard !context.isCancelled else { return }
                Task { @MainActor [weak self] in
                    guard let self, !self.isFinishing, !self.isChangingPresentation else { return }
                    guard !self.isInPiP else { return self.withdrawDock() }
                    if swipedDown, self.dockAfterDismissal(resuming: wasPlaying) { return }
                    await self.finishAfterDismissal()
                }
            }
        }
    }

    /// Tells the screens under the player where it is before they are uncovered: the title it was closed on, or the one it
    /// plays on with in the bar or in Picture in Picture.
    private func noteFullScreenEnding(swipedDown: Bool) {
        guard !isFinishing, !isDocked, !isChangingPresentation else { return }
        if isInPiP || (swipedDown && canMinimize) {
            noteShrank()
        } else if !swipedDown {
            noteLeft()
        }
    }

    /// Brings the screens under the player to the title it plays on with.
    private func noteShrank() {
        session.noteShrank()
        (presentingVC as? any PlaybackOrigin)?.playerMovedOn(self)
    }

    /// The bar a swipe's own reveal was bringing up has to go when the swipe changed its mind, or it would be left over a player
    /// that is still full screen with nothing to open.
    private func withdrawDock() {
        guard !isDocked else { return }
        dock?.withdraw(self)
    }

    /// Shrinks the player into the bar above the tab bar after its full screen was swiped down, instead of ending playback. It
    /// plays on if it was playing; the system player may pause it on the way out. False when this window has no bar to dock in (a
    /// player opened outside the main app), so the caller ends playback as before.
    func dockAfterDismissal(resuming wasPlaying: Bool) -> Bool {
        guard canMinimize, let player = session.player, let playerVC, screen?.presentingViewController == nil else {
            return false
        }
        isDocked = true
        playerVC.player = nil
        dock?.dock(self, player: player)
        stopDeckClock()
        if wasPlaying, player.rate == 0 { player.play() }
        MidgarLog.notice("Player docked ratingKey=\(request.ratingKey) playing=\(wasPlaying)", category: .playback)
        return true
    }

    /// Brings the bar up while a swipe is still on the screen, so the shrinking picture slides down into a bar that is already
    /// there instead of vanishing before the bar appears.
    private func revealDock() {
        guard canMinimize, let player = session.player else { return }
        dock?.dock(self, player: player)
        MidgarLog.notice("Player dock revealed ratingKey=\(request.ratingKey)", category: .playback)
    }

    /// Shrinks the full player into the bar without ending playback, for a screen of the app's own that UIKit will not dismiss by a
    /// drag. The bar takes the picture first, so playback never stops for the journey, and the screen goes once it has it.
    @discardableResult
    func minimize(animated: Bool = true) -> Bool {
        guard canMinimize, let player = session.player else { return false }
        let shown = screen ?? playerVC
        let wasPlaying = player.rate > 0
        Haptics.light()
        noteShrank()
        isDocked = true
        dock?.dock(self, player: player)
        stopDeckClock()
        if wasPlaying, player.rate == 0 { player.play() }
        MidgarLog.notice("Player minimized ratingKey=\(request.ratingKey) playing=\(wasPlaying)", category: .playback)
        guard let shown, shown.presentingViewController != nil else {
            playerVC?.player = nil
            return true
        }
        shown.dismiss(animated: animated) { [weak self] in
            guard let self, self.isDocked else { return }
            self.playerVC?.player = nil
        }
        return true
    }

    /// Opens the docked player full screen again, where Up Next waiting for the viewer is shown.
    func expand() {
        guard isDocked, let dock, let playerVC, !isFinishing else { return }
        let host = dock.presentationHost
        guard host.view.window != nil, host.presentedViewController == nil,
              screen?.presentingViewController == nil, screen?.isBeingDismissed != true else { return }
        let presented = presentation(of: playerVC, in: host)
        isDocked = false
        dock.expanding(self)
        playerVC.player = session.player
        if presented !== playerVC {
            handControlsToDeck()
            startDeck()
        }
        MidgarLog.notice("Player expanded ratingKey=\(request.ratingKey)", category: .playback)
        host.present(presented, animated: !UIAccessibility.isReduceMotionEnabled) { [weak self] in
            MidgarSignals.noteScreen("player", feature: true)
            self?.flushPendingUpNext()
        }
    }

    /// Hands the player from the system player to the screen that lays the deck under a fold, for a window that has just been folded
    /// open while something plays. The picture and the sound never stop: only which controller carries them changes, and the deck takes
    /// the controls as soon as the screen is up.
    func adoptFoldIfNeeded() {
        guard screen == nil, afterwordScreen == nil, !isFinishing, !isDocked, let playerVC,
              let host = playerVC.presentingViewController else { return }
        let presented = presentation(of: playerVC, in: host)
        guard presented !== playerVC else { return }
        isChangingPresentation = true
        MidgarLog.notice("Player folded open ratingKey=\(request.ratingKey)", category: .playback)
        playerVC.dismiss(animated: false) { [weak self] in
            guard let self, !self.isFinishing else { return }
            host.present(presented, animated: false) { [weak self] in
                self?.isChangingPresentation = false
                self?.handControlsToDeck()
                self?.startDeck()
                self?.flushPendingUpNext()
            }
        }
    }

    /// The screen left the window without the app asking it to, which the system player's own controls can do. Playback ends cleanly
    /// rather than leaving sound playing over nothing, and the window finds its bar again.
    func screenWentAway() {
        guard !isFinishing, !isDocked, !isChangingPresentation else { return }
        MidgarLog.notice("Player screen went away ratingKey=\(request.ratingKey)", category: .playback)
        Task { @MainActor in await self.finishAfterDismissal() }
    }

    /// What carries the player in `host`: the screen under Picture First's surface whenever the viewer chose it, the screen that
    /// lays the deck under a fold when the window is a phone with a crease to lay it under, and the system player on its own
    /// everywhere else, where UIKit's own swipe down and close button shrink it
    /// into the bar. A screen made once keeps the player for the rest of its life, so a window that folds back flat hands the
    /// picture back to the deck inside the same screen rather than moving it between two.
    func presentation(of playerVC: AVPlayerViewController, in host: UIViewController) -> UIViewController {
        if let screen { return screen }
        if let surface { return makeScreen(for: playerVC, over: surface, quiet: true) }
        guard playerVC.traitCollection.userInterfaceIdiom == .phone, let deck, hasFold(host) else { return playerVC }
        return makeScreen(for: playerVC, over: deck, quiet: false)
    }

    /// The screen of the app's own that carries the player with `controls` over it: the deck under a fold, or Picture First's
    /// surface, which takes the whole screen and lets a downward drag anywhere on the picture shrink the player.
    private func makeScreen(for playerVC: AVPlayerViewController, over controls: UIView, quiet: Bool) -> PlayerScreenViewController {
        let screen = PlayerScreenViewController(player: playerVC, deck: controls, quiet: quiet)
        screen.canMinimize = { [weak self] in self?.canMinimize ?? false }
        screen.onMinimize = { [weak self] in self?.minimize(animated: false) ?? false }
        screen.onGone = { [weak self] in self?.screenWentAway() }
        self.screen = screen
        return screen
    }

    private func hasFold(_ host: UIViewController) -> Bool {
        FoldRegion.division(in: host.view).map { FoldRegion.isHorizontal($0) } ?? false
    }

    /// The player docked in the window of `viewController` when it plays the same title as `request`, which then opens it instead
    /// of starting the title a second time from an older position.
    static func docked(playing request: PlaybackRequest, near viewController: UIViewController) -> PlayerCoordinator? {
        guard let docked = MiniPlayerDock.of(viewController)?.docked, docked.playingRatingKey == request.ratingKey else { return nil }
        return docked
    }
}
