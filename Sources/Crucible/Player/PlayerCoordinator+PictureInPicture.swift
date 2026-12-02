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
        let shown = isDocked || screen?.presentingViewController != nil || playerVC?.presentingViewController != nil
        guard shown else {
            MidgarLog.notice("Picture in Picture stays up: nothing is on screen to restore into", category: .playback)
            return completionHandler(false)
        }
        pipRestoreInProgress = true
        if isDocked {
            expand()
        }
        completionHandler(true)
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

/// The deck's own Picture in Picture button: the system player's button is part of the controls the deck replaces, so the
/// deck starts Picture in Picture on the layer the picture is drawn in.
extension PlayerCoordinator {
    /// The layer the player draws its picture in, which is what a Picture in Picture controller takes. Nil where the
    /// system does not support it, as the simulator does not.
    func pictureInPictureLayer() -> AVPlayerLayer? {
        guard AVPictureInPictureController.isPictureInPictureSupported(), let playerVC, let player = session.player else { return nil }
        return Self.playerLayer(in: playerVC.view.layer, playing: player)
    }

    /// Starts Picture in Picture from the deck's button, and leaves the player on screen underneath it, as the system's
    /// own button does.
    func startPictureInPicture() {
        guard !isInPiP, let layer = pictureInPictureLayer() else { return }
        guard let controller = AVPictureInPictureController(playerLayer: layer) else { return }
        controller.delegate = self
        pipController = controller
        controller.startPictureInPicture()
    }

    private static func playerLayer(in layer: CALayer, playing player: AVPlayer) -> AVPlayerLayer? {
        if let playerLayer = layer as? AVPlayerLayer, playerLayer.player === player, !playerLayer.isHidden {
            return playerLayer
        }
        let children = (layer.sublayers ?? []).compactMap { playerLayer(in: $0, playing: player) }
        return children.max { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
    }
}

extension PlayerCoordinator: @preconcurrency AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        isInPiP = true
        refreshDeck()
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: any Error
    ) {
        MidgarLog.error("Picture in Picture failed: \(error.localizedDescription)", category: .playback)
        isInPiP = false
        pipController = nil
        refreshDeck()
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        pipController = nil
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
