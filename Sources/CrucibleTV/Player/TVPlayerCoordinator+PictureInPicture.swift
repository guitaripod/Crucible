import AVKit
import CrucibleCore
import CrucibleMedia
import MidgarCore
import UIKit

/// Where the picture is: over the whole screen, or in the system's small window in a corner.
enum TVPictureWindow {
    case fullScreen
    case corner
    /// On its way back from the corner to the whole screen.
    case returning
}

/// The last change of the player's rate.
struct TVRateChange {
    var from: Float = 0
    var to: Float = 0
    var at = ContinuousClock.now

    var isRecent: Bool { at.duration(to: .now) < .milliseconds(300) }
}

/// Picture in Picture on Apple TV. One window serves inside Crucible and outside it: the picture shrinks into a corner, the
/// player leaves the screen underneath free to browse, and pressing the TV button takes the same window over the Home Screen
/// and other apps. The playback is the same one throughout, so its position, its timeline, its sleep timer and the next
/// episode go on as they do on the whole screen; only what would be drawn over the picture stays away until it is back.
///
/// The system player has a button for it in its transport bar. Picture First has no transport bar, and Back can shrink the
/// player too (`Preferences.cornerPlayback`); both start it on the layer the picture is drawn in.
extension TVPlayerCoordinator {
    var isInCorner: Bool { window != .fullScreen }

    /// Whether this playback can shrink into the corner now: nothing else is over it and its picture is up.
    var canShrink: Bool {
        !isInCorner && !isFinishing && !isRevealing && !isShowingAlert && preroll == nil && afterwordScreen == nil && postPlay == nil
            && !isUpNextCardVisible && AVPictureInPictureController.isPictureInPictureSupported()
    }

    /// Shrinks the picture into the corner. False when it cannot, and the caller does what it would have done without it.
    @discardableResult
    func shrinkToCorner() -> Bool {
        guard canShrink, let controller = controllerForPicture() else { return false }
        pictureController = controller
        MidgarLog.notice("Picture in Picture asked for ratingKey=\(request.ratingKey) possible=\(controller.isPictureInPicturePossible)", category: .playback)
        guard controller.isPictureInPicturePossible else {
            startWhenPossible(controller)
            return true
        }
        controller.startPictureInPicture()
        return true
    }

    /// Shrinks the picture as the app stops being active, which is the last moment the system starts one: only a controller made
    /// before then can (`prepareToLeave`). Siri and Control Center take the app's activity too, so `settleLeaving` brings the
    /// picture back when the viewer never left.
    func shrinkOnLeaving() {
        guard Preferences.cornerPlayback.shrinksOnLeaving, canShrink, rateBeforeLeaving > 0,
              let controller = pictureController, controller.isPictureInPicturePossible else { return }
        shrankOnLeaving = shrinkToCorner()
    }

    /// The app is active again: a picture that shrank for an overlay goes back over the whole screen.
    func settleLeaving() {
        guard shrankOnLeaving else { return }
        shrankOnLeaving = false
        guard window == .corner else { return }
        pictureController?.stopPictureInPicture()
    }

    /// Has a controller ready for a viewer who wants the picture to shrink when they leave.
    func prepareToLeave() {
        guard Preferences.cornerPlayback.shrinksOnLeaving, !isInCorner, !isFinishing else { return }
        pictureController = controllerForPicture()
    }

    /// The controller for the layer the picture is drawn in now, kept while that layer stays.
    private func controllerForPicture() -> AVPictureInPictureController? {
        guard let player = session?.player, let layer = Self.pictureLayer(in: playerVC.view.layer, of: player) else { return nil }
        if let pictureController, pictureController.playerLayer === layer { return pictureController }
        let controller = AVPictureInPictureController(playerLayer: layer)
        controller?.delegate = self
        return controller
    }

    /// Waits for a controller made this moment; one that never becomes able leaves the player as it was.
    private func startWhenPossible(_ controller: AVPictureInPictureController) {
        pictureTask?.cancel()
        pictureTask = Task { [weak self] in
            let isPossible = await controller.becomesPossible()
            guard !Task.isCancelled, let self, !isFinishing, !isInCorner else { return }
            guard isPossible else { return shrinkingFailed(nil) }
            controller.startPictureInPicture()
        }
    }

    private static func pictureLayer(in layer: CALayer, of player: AVPlayer) -> AVPlayerLayer? {
        if let picture = layer as? AVPlayerLayer, picture.player === player, !picture.isHidden { return picture }
        let found = (layer.sublayers ?? []).compactMap { pictureLayer(in: $0, of: player) }
        return found.max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
    }

    // MARK: - Into the corner

    /// The picture is leaving the whole screen: the screens under the player move on to the title it plays, then the player
    /// goes from over them. The coordinator keeps the player, which has nothing presenting it until it comes back.
    private func pictureLeaves() {
        guard window == .fullScreen else { return }
        window = .corner
        session?.player?.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        session?.noteShrank()
        clearContextualActions()
        MidgarLog.notice("Picture in Picture ratingKey=\(request.ratingKey) position=\(Int(session?.absolutePosition ?? -1))", category: .playback)
        origin = nil
        guard let root = rootPresenter else { return }
        rootPresenter = nil
        guard root.presentedViewController != nil else { return }
        let page = pageUnderCorner
        pageUnderCorner = nil
        root.dismiss(animated: TVMotion.animationsEnabled) { [openPage] in
            guard let page else { return }
            openPage?(page, root)
        }
    }

    private func shrinkingFailed(_ error: (any Error)?) {
        MidgarLog.error("Picture in Picture did not start ratingKey=\(request.ratingKey): \(error?.localizedDescription ?? "not possible here")", category: .playback)
        pictureController = nil
        if let page = pageUnderCorner {
            pageUnderCorner = nil
            return close(for: page)
        }
        guard window == .corner else { return }
        window = .fullScreen
        guard !isFinishing, playerVC.presentingViewController == nil else { return }
        presentPlayerAgain { _ in }
    }

    // MARK: - Out of the corner

    /// Puts the player back over whatever the viewer is looking at, at once: the system waits for it only a moment.
    private func pictureReturns(_ done: @escaping (Bool) -> Void) {
        guard !isFinishing else { return done(false) }
        window = .returning
        presentPlayerAgain(done)
    }

    private func presentPlayerAgain(_ done: @escaping (Bool) -> Void) {
        guard playerVC.presentingViewController == nil else { return done(true) }
        guard let root = TVNavigation.frontRoot else {
            MidgarLog.error("Picture in Picture has no window to return to ratingKey=\(request.ratingKey)", category: .playback)
            return done(false)
        }
        let top = TVNavigation.topmost(over: root)
        rootPresenter = top
        origin = TVNavigation.visibleScreen(under: root)
        top.present(playerVC, animated: false) { done(true) }
    }

    /// The small window has gone: the picture is over the whole screen again, or the viewer closed it, which ends the
    /// playback like closing the player does.
    private func pictureLeftCorner() {
        pictureController = nil
        guard !isFinishing else { return }
        guard window == .returning else {
            MidgarLog.notice("Picture in Picture closed ratingKey=\(request.ratingKey)", category: .playback)
            endFromCorner()
            return
        }
        window = .fullScreen
        MidgarLog.notice("Picture in Picture back on the whole screen ratingKey=\(request.ratingKey)", category: .playback)
        installControls()
        refreshOffers()
        refreshTrackMenus()
        prepareToLeave()
    }

    /// The window can be closed from another app, where the system suspends Crucible as soon as nothing plays, so the report
    /// of where the viewer stopped leaves inside a background task.
    private func endFromCorner() {
        let application = UIApplication.shared
        let task = application.beginBackgroundTask(withName: "picture-in-picture-end")
        Task {
            await finish(animated: false)
            await stopTask?.value
            if task != .invalid { application.endBackgroundTask(task) }
        }
    }

    // MARK: - While it is there

    /// Follows the player's rate. While the app leaves with its picture in the corner, a pause is the system's and is taken back.
    func noteRate() {
        guard let rate = playerVC.player?.rate, rate != rateChange.to else { return }
        rateChange = TVRateChange(from: rateChange.to, to: rate, at: .now)
        guard rate == 0, isInCorner, let playsThroughUntil, ContinuousClock.now < playsThroughUntil else { return }
        DispatchQueue.main.async { [weak self] in self?.playThrough() }
    }

    /// The system player pauses as the app leaves, and may again while the picture shrinks, unless its own button put the
    /// picture in the corner. One Crucible put there plays on over the Home Screen and other apps when it was playing.
    func playThroughLeaving() {
        guard isInCorner, rateBeforeLeaving > 0 else { return }
        playsThroughUntil = .now + .seconds(1)
        playThrough()
    }

    private func playThrough() {
        guard isInCorner, !isFinishing, let player = playerVC.player, player.rate == 0 else { return }
        player.play()
    }

    /// The system player plays again as the app returns, also a picture the viewer paused in the corner; that one stays paused.
    func undoPlayOnReturn() {
        guard isInCorner, let player = playerVC.player, player.rate > 0, rateChange.from == 0, rateChange.isRecent else { return }
        player.pause()
    }

    /// What the player played at until the system paused it, if it has just done so.
    private var rateBeforeLeaving: Float {
        let rate = playerVC.player?.rate ?? 0
        return rate == 0 && rateChange.to == 0 && rateChange.isRecent ? rateChange.from : rate
    }

    /// What Play does with a title that is in the corner already: the picture comes back, and nil is returned. Only the
    /// controller that shrank it can bring it back, so one the system player's own button shrank starts again on the whole
    /// screen at the moment it had reached. Playing from the beginning always starts anew.
    static func continuing(_ other: PlaybackRequest) -> PlaybackRequest? {
        guard let active, active.window == .corner, active.request.ratingKey == other.ratingKey,
              other.serverStart != nil || other.resumePosition > 0 else { return other }
        MidgarLog.notice("Play on the title in the corner brings it back ratingKey=\(other.ratingKey)", category: .playback)
        guard let controller = active.pictureController, controller.isPictureInPictureActive else {
            return other.resuming(at: active.session?.absolutePosition ?? other.resumePosition)
        }
        controller.stopPictureInPicture()
        return nil
    }

    /// A playback in the corner that cannot go on closes its window, and says why where the viewer can read it.
    func cornerFailed(_ message: String) {
        let api = api
        let request = request.resuming(at: session?.absolutePosition ?? request.resumePosition)
        let openPage = openPage
        Task {
            await finish(animated: false)
            guard UIApplication.shared.applicationState == .active, let root = TVNavigation.frontRoot else { return }
            let presenter = TVNavigation.topmost(over: root)
            let alert = UIAlertController(
                title: String(localized: "Playback Error"),
                message: String(localized: "This video couldn't be played.\n\(message)"),
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: String(localized: "Retry"), style: .default) { [weak presenter] _ in
                guard let presenter else { return }
                Self.start(api: api, request: request, from: presenter, openPage: openPage)
            })
            alert.addAction(UIAlertAction(title: String(localized: "Close", comment: "Alert button that dismisses the error"), style: .cancel))
            presenter.present(alert, animated: true)
        }
    }
}

// MARK: - What the system says

extension TVPlayerCoordinator: @preconcurrency AVPictureInPictureControllerDelegate {
    func playerViewControllerShouldAutomaticallyDismissAtPictureInPictureStart(_ playerViewController: AVPlayerViewController) -> Bool { false }

    func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
        pictureLeaves()
    }

    func playerViewController(_ playerViewController: AVPlayerViewController, failedToStartPictureInPictureWithError error: any Error) {
        shrinkingFailed(error)
    }

    func playerViewController(
        _ playerViewController: AVPlayerViewController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        pictureReturns(completionHandler)
    }

    func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
        pictureLeftCorner()
    }

    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        pictureLeaves()
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: any Error
    ) {
        shrinkingFailed(error)
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        pictureReturns(completionHandler)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        pictureLeftCorner()
    }
}
