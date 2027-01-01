import AVKit
import CrucibleMedia
@preconcurrency import UIKit

/// The Picture in Picture window the app's own button opens. The system player opens one of its own as the viewer leaves the
/// app, but has no call to open it with, and a window opened from its layer does not outlive the app's screen: the system player
/// pauses the film in the background, which closes the window and ends the film. So the film moves to a layer of its own for as
/// long as the window is open, over the system player's empty picture and under everything the app draws.
@MainActor
final class FloatingPicture {
    private let controller: AVPictureInPictureController
    private let view: PictureView
    private weak var playerVC: AVPlayerViewController?

    /// Nil where the system has no Picture in Picture, as the simulator has not.
    init?(of player: AVPlayer, over playerVC: AVPlayerViewController, delegate: any AVPictureInPictureControllerDelegate) {
        guard AVPictureInPictureController.isPictureInPictureSupported(), let host = playerVC.contentOverlayView else { return nil }
        let view = PictureView(frame: host.bounds)
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.isUserInteractionEnabled = false
        view.picture.videoGravity = playerVC.videoGravity
        view.picture.player = player
        guard let controller = AVPictureInPictureController(playerLayer: view.picture) else { return nil }
        controller.delegate = delegate
        host.insertSubview(view, at: 0)
        self.view = view
        self.controller = controller
        self.playerVC = playerVC
    }

    /// Opens the window once its layer has drawn the film. False when it never could.
    func open() async -> Bool {
        for _ in 0..<40 where !view.picture.isReadyForDisplay {
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard view.picture.isReadyForDisplay, await controller.becomesPossible() else { return false }
        playerVC?.player = nil
        controller.startPictureInPicture()
        return true
    }

    /// The next film takes the window over.
    func follow(_ player: AVPlayer) {
        view.picture.player = player
    }

    func close() {
        controller.stopPictureInPicture()
    }

    func remove() {
        view.picture.player = nil
        view.removeFromSuperview()
    }
}

private final class PictureView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }

    /// The layer UIKit made from `layerClass`.
    var picture: AVPlayerLayer { layer as! AVPlayerLayer }
}
