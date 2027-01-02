import AVKit
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
@preconcurrency import UIKit

/// Rating and reading what people say while the picture plays on: the button over the credits, the screen it opens, and what
/// waits for the viewer meanwhile. The next episode never starts under someone reading: it is offered in the screen instead,
/// and its card counts down again once the screen has closed.
extension PlayerCoordinator {
    /// Everything but a trailer has a rating, so everything but a trailer can open it.
    var canOpenAfterword: Bool { !request.isExtra && !isFinishing }

    /// The screen in front of the player, which an alert about the playback is shown on.
    var alertHost: UIViewController? {
        guard !isDocked else { return dock?.presentationHost }
        return (playerVC ?? presentingVC).map(Self.topmost)
    }

    private static func topmost(over base: UIViewController) -> UIViewController {
        var host = base
        while let next = host.presentedViewController, !next.isBeingDismissed, !(next is UIAlertController) { host = next }
        return host
    }

    /// The model behind the screen, made once per title so its comments are there when the screen opens again.
    private func readyAfterword() -> Afterword? {
        if let afterword { return afterword }
        afterword = Afterword(request: request, api: api)
        afterword?.isPastCredits = session.hasReachedCredits
        return afterword
    }

    // MARK: - At the credits

    /// Follows the playhead into the credits and back out of them.
    func afterwordFollows(_ position: Double) {
        afterwordScreen?.showPosition(position)
        guard canOpenAfterword, let step = creditsWatch.moved(inCredits: session.hasReachedCredits) else { return }
        afterword?.isPastCredits = creditsWatch.isInCredits
        switch step {
        case .entered: creditsStarted()
        case .left: removeAfterwordPill()
        }
    }

    /// Gets the comments ready, then opens them or offers them, whichever the viewer chose. The offer waits a moment for the Up
    /// Next card, which carries the same button.
    private func creditsStarted() {
        guard Preferences.creditsAfterword != .off, !isInPiP, !isDocked else { return }
        readyAfterword()?.load()
        if Preferences.creditsAfterword == .opens, openAfterword() { return }
        afterwordTask?.cancel()
        afterwordTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.offerAfterword()
        }
    }

    /// Shows the button that opens the screen, while the credits run with nothing else over them.
    func offerAfterword() {
        guard Preferences.creditsAfterword != .off, canOpenAfterword, creditsWatch.isInCredits, afterwordPill == nil, afterwordScreen == nil,
              upNextOverlay == nil, postPlay == nil, !isInPiP, !isDocked, let host = playerVC?.contentOverlayView else { return }
        let pill = AfterwordPillView { [weak self] in
            Haptics.light()
            self?.openAfterword()
        }
        pill.present(in: host)
        afterwordPill = pill
    }

    func removeAfterwordPill() {
        afterwordTask?.cancel()
        afterwordTask = nil
        afterwordPill?.dismiss(animated: true)
        afterwordPill = nil
    }

    // MARK: - The screen

    /// Shrinks the picture to make room for the rating and the comments. False when something else is in front of the player.
    @discardableResult
    func openAfterword() -> Bool {
        guard canOpenAfterword, afterwordScreen == nil, !isInPiP, !isDocked, !isAdvancing, !isChangingPresentation,
              let playerVC, let player = session.player, let afterword = readyAfterword() else { return false }
        let host = Self.topmost(over: playerVC)
        guard host === playerVC || host === screen || host === postPlay, host.viewIfLoaded?.window != nil, !host.isBeingDismissed else { return false }
        viewerActed()
        removeAfterwordPill()
        removeSkipToast(animated: false)
        let screen = AfterwordViewController(afterword: afterword, api: api, player: player, duration: request.durationSecs)
        screen.onTogglePlayback = { [weak self] in self?.togglePlayback() }
        screen.onViewerActed = { [weak self] in self?.viewerActed() }
        screen.onClose = { [weak self] in self?.closeAfterword() }
        screen.onPlayNext = { [weak self] offer in self?.playNext(offer, byViewer: true) }
        afterwordScreen = screen
        session.isReadingAlong = true
        if let offer = shownUpNext {
            holdUpNext(offer)
            removeUpNextOverlay()
            bringControlsBack()
        }
        screen.showPosition(session.absolutePosition ?? 0)
        host.present(screen, animated: false)
        MidgarLog.notice("Afterword opened ratingKey=\(request.ratingKey) scope=\(afterword.page.scope.rawValue) credits=\(session.hasReachedCredits)", category: .playback)
        return true
    }

    /// The keyboard's R: opens the screen, and closes it again.
    func toggleAfterword() {
        guard afterwordScreen != nil else {
            openAfterword()
            return
        }
        closeAfterword()
    }

    /// Offers the next episode inside the screen instead of over the picture.
    func holdUpNext(_ offer: UpNextOffer) {
        heldUpNext = offer
        afterwordScreen?.show(upNext: offer)
    }

    /// Gives the picture the whole screen back, then what waited: the Up Next card, its countdown from the top, or what follows
    /// the last title. False when there is no screen to close, or something it opened is still in front of it.
    @discardableResult
    func closeAfterword() -> Bool {
        guard let afterwordScreen, afterwordScreen.presentedViewController == nil else { return false }
        self.afterwordScreen = nil
        session.isReadingAlong = false
        viewerActed()
        let (offer, finish) = (heldUpNext, heldFinish)
        (heldUpNext, heldFinish) = (nil, nil)
        afterwordScreen.close { [weak self] in
            guard let self, !isFinishing else { return }
            if let offer { return presentUpNext(offer) }
            if let finish { return offerWhatsNext(after: finish) }
            adoptFoldIfNeeded()
            offerAfterword()
        }
        return true
    }

    /// Lets go of everything the afterword holds, when the title goes or the player does.
    func dropAfterword(dismissing: Bool = true) {
        removeAfterwordPill()
        if dismissing, let afterwordScreen, afterwordScreen.presentingViewController != nil {
            afterwordScreen.presentingViewController?.dismiss(animated: true)
        }
        afterwordScreen = nil
        afterword = nil
        heldUpNext = nil
        heldFinish = nil
        creditsWatch = CreditsWatch()
        session.isReadingAlong = false
    }

    // MARK: - Menu

    /// The player menu's way in, there from the first minute for a viewer who does not wait for the credits.
    func afterwordMenuItem() -> UIMenuElement? {
        guard canOpenAfterword else { return nil }
        return UIAction(title: AfterwordCopy.open, image: UIImage(systemName: AfterwordCopy.symbol)) { [weak self] _ in
            self?.openAfterword()
        }
    }
}
