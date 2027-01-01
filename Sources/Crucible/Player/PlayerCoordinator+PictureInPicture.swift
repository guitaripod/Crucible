import AVKit
import CrucibleCore
import MidgarCore
@preconcurrency import UIKit

extension PlayerCoordinator: @preconcurrency AVPlayerViewControllerDelegate {
    func playerViewControllerShouldAutomaticallyDismissAtPictureInPictureStart(
        _ playerViewController: AVPlayerViewController
    ) -> Bool {
        false
    }

    func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
        isInPiP = true
    }

    func playerViewController(
        _ playerViewController: AVPlayerViewController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(comesBackFromPicture())
    }

    /// Whether the player is there for the picture to go back into, opened again from the bar when it is there.
    private func comesBackFromPicture() -> Bool {
        let shown = isDocked || screen?.presentingViewController != nil || playerVC?.presentingViewController != nil
        guard shown else {
            MidgarLog.notice("Picture in Picture stays up: nothing is on screen to restore into", category: .playback)
            return false
        }
        pipRestoreInProgress = true
        if isDocked {
            expand()
        }
        return true
    }

    func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
        isInPiP = false
        if pipRestoreInProgress {
            pipRestoreInProgress = false
            flushPendingUpNext()
            return
        }
        pendingUpNext = nil
        guard !isFinishing else { return }
        Task { @MainActor in await self.dismissPlayer() }
    }
}

/// The app's own Picture in Picture button, in the deck and in Picture First: the system player's is part of the controls they
/// replace.
extension PlayerCoordinator {
    /// Whether the picture can go into a window, which it never can in the simulator.
    var canFloatPicture: Bool {
        !isInPiP && session.player != nil && AVPictureInPictureController.isPictureInPictureSupported()
    }

    /// Opens the window and leaves the player on screen underneath it, as the system's own button does.
    func startPictureInPicture() {
        guard canFloatPicture, floatingPicture == nil, let player = session.player, let playerVC,
              let picture = FloatingPicture(of: player, over: playerVC, delegate: self) else { return }
        MidgarLog.notice("Picture in Picture asked for ratingKey=\(request.ratingKey)", category: .playback)
        floatingPicture = picture
        Task { [weak self] in
            guard await !picture.open(), let self, floatingPicture === picture else { return }
            MidgarLog.error("Picture in Picture never became possible ratingKey=\(request.ratingKey)", category: .playback)
            dropFloatingPicture()
        }
    }

    /// Gives the film back to the system player, unless the bar has it or it is over.
    func dropFloatingPicture() {
        guard let picture = floatingPicture else { return }
        floatingPicture = nil
        if !isDocked, !isFinishing { playerVC?.player = session.player }
        picture.remove()
    }
}

extension PlayerCoordinator: @preconcurrency AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        MidgarLog.notice("Picture in Picture opens ratingKey=\(request.ratingKey)", category: .playback)
        isInPiP = true
        refreshDeck()
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: any Error
    ) {
        MidgarLog.error("Picture in Picture failed: \(error.localizedDescription)", category: .playback)
        isInPiP = false
        dropFloatingPicture()
        refreshDeck()
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(comesBackFromPicture())
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        MidgarLog.notice("Picture in Picture closed ratingKey=\(request.ratingKey) restoring=\(pipRestoreInProgress)", category: .playback)
        dropFloatingPicture()
        guard !pipRestoreInProgress else {
            pipRestoreInProgress = false
            isInPiP = false
            refreshDeck()
            flushPendingUpNext()
            return
        }
        isInPiP = false
        pendingUpNext = nil
        guard !isFinishing else { return }
        Task { @MainActor in await self.dismissPlayer() }
    }
}
