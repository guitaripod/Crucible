import AVKit
import CrucibleCore
import CrucibleMedia
import MidgarCore
import UIKit

/// Rating and reading what people say while the picture plays on: what is offered over the credits, the screen it opens, and
/// what waits for the viewer meanwhile. The next episode never starts under someone reading: it is offered in the screen
/// instead, and what the title's end asked for happens once the screen has closed.
extension TVPlayerCoordinator {
    /// Everything but a trailer has a rating, so everything but a trailer can open it.
    var canOpenAfterword: Bool { !request.isExtra && !isFinishing && !isAdvancing }

    /// The model behind the screen, made once per title so its comments are there when the screen opens again.
    private func readyAfterword() -> Afterword? {
        if let afterword { return afterword }
        afterword = Afterword(request: request, api: api)
        afterword?.isPastCredits = session?.hasReachedCredits ?? false
        return afterword
    }

    // MARK: - At the credits

    /// Follows the playhead into the credits and back out of them.
    func afterwordFollows(_ position: Double) {
        afterwordScreen?.showPosition(position)
        guard canOpenAfterword, let session, let step = creditsWatch.moved(inCredits: session.hasReachedCredits) else { return }
        afterword?.isPastCredits = creditsWatch.isInCredits
        if step == .entered, Preferences.creditsAfterword != .off {
            readyAfterword()?.load()
            if Preferences.creditsAfterword == .opens, openAfterword() { return }
        }
        refreshOffers()
    }

    /// Rate & Comments over the credits, unless something else is there or the viewer turned it off.
    var afterwordOffer: TVPlayerOffer? {
        guard Preferences.creditsAfterword != .off, canOpenAfterword, creditsWatch.isInCredits, afterwordScreen == nil,
              !isUpNextCardVisible, postPlay == nil else { return nil }
        return TVPlayerOffer(title: AfterwordCopy.open, symbol: AfterwordCopy.symbol) { [weak self] in self?.openAfterword() }
    }

    // MARK: - The screen

    /// Shrinks the picture to make room for the rating and the comments. False when something else is in front of the player.
    @discardableResult
    func openAfterword() -> Bool {
        guard canOpenAfterword, afterwordScreen == nil, !isRevealing, playerVC.presentingViewController != nil,
              let session, let player = session.player, let afterword = readyAfterword() else { return false }
        let host = topmost(from: playerVC)
        guard !(host is UIAlertController), !(host is TVPlayerPrerollViewController), !host.isBeingDismissed else { return false }
        viewerActed()
        let screen = TVAfterwordViewController(afterword: afterword, player: player, duration: request.durationSecs)
        screen.onTogglePlayback = { [weak self] in self?.togglePlayback() }
        screen.onViewerActed = { [weak self] in self?.viewerActed() }
        screen.onClose = { [weak self] in self?.closeAfterword() }
        screen.onPlayNext = { [weak self] offer in self?.playNextFromAfterword(offer) }
        afterwordScreen = screen
        session.isReadingAlong = true
        if isUpNextCardVisible { upNextCard?.hold() }
        if session.hasReachedCredits, let upNextOffer { screen.show(upNext: upNextOffer, preview: upNextPreview) }
        screen.showPosition(session.absolutePosition ?? 0)
        refreshOffers()
        host.present(screen, animated: false)
        MidgarLog.notice("Afterword opened ratingKey=\(request.ratingKey) scope=\(afterword.page.scope.rawValue) credits=\(session.hasReachedCredits)", category: .playback)
        return true
    }

    private func togglePlayback() {
        guard let player = session?.player else { return }
        viewerActed()
        if player.timeControlStatus == .paused { player.play() } else { player.pause() }
    }

    /// Offers the next episode in the screen when its card is due while the viewer reads, or opens the screen in the card's place
    /// for a viewer who has it open by itself. False when the card should come.
    func holdsUpNextForAfterword() -> Bool {
        if afterwordScreen == nil, Preferences.creditsAfterword == .opens { openAfterword() }
        guard let afterwordScreen else { return false }
        if let upNextOffer { afterwordScreen.show(upNext: upNextOffer, preview: upNextPreview) }
        return true
    }

    /// Runs `answer` at once, or once the viewer is done reading.
    func whenAfterwordCloses(_ answer: @escaping @MainActor () -> Void) {
        guard afterwordScreen != nil, postPlay == nil else { return answer() }
        heldEnd = answer
    }

    /// Gives the picture the whole screen back, then what waited: the Up Next card's countdown from the top, or what the title's
    /// end asked for.
    func closeAfterword() {
        guard let screen = forgetScreen() else { return }
        let end = heldEnd
        heldEnd = nil
        screen.close { [weak self] in
            guard let self, !isFinishing else { return }
            MidgarLog.notice("Afterword closed ratingKey=\(request.ratingKey) card=\(isUpNextCardVisible) endWaited=\(end != nil)", category: .playback)
            guard !isUpNextCardVisible else {
                upNextCard?.resume()
                return
            }
            refreshOffers()
            end?()
        }
    }

    /// Plays the next episode from the screen, through the card where one waits underneath, which the system player has to
    /// take down itself.
    private func playNextFromAfterword(_ offer: UpNextOffer) {
        guard let screen = forgetScreen() else { return }
        heldEnd = nil
        screen.leave { [weak self] in
            guard let self else { return }
            if isUpNextCardVisible, let upNextCard { return upNextCard.playNow() }
            advance(to: offer, byViewer: true)
        }
    }

    /// The viewer closed the screen after the title ended: they are there, so the next episode starts where it would have by
    /// itself, and otherwise the player closes.
    func goOn(to offer: UpNextOffer) {
        guard offer.autoplays else {
            Task { await finish(animated: true) }
            return
        }
        advance(to: offer, byViewer: true)
    }

    private func forgetScreen() -> TVAfterwordViewController? {
        guard let screen = afterwordScreen else { return nil }
        afterwordScreen = nil
        session?.isReadingAlong = false
        viewerActed()
        return screen
    }

    /// Lets go of everything the afterword holds, when the title goes or the player does. A player that closes takes the screen
    /// with it; one that starts something else lets it go first.
    func dropAfterword() {
        if !isFinishing { afterwordScreen?.leave {} }
        afterwordScreen = nil
        afterword = nil
        heldEnd = nil
        creditsWatch = CreditsWatch()
        session?.isReadingAlong = false
    }

    // MARK: - Menu

    /// The transport bar's way in, there from the first minute for a viewer who does not wait for the credits.
    func afterwordMenuItem() -> UIMenuElement? {
        guard canOpenAfterword else { return nil }
        return UIAction(title: AfterwordCopy.open, image: UIImage(systemName: AfterwordCopy.symbol)) { [weak self] _ in self?.openAfterword() }
    }
}
