import AVKit
import CrucibleCore
import MidgarCore
import UIKit

/// Picture First on Apple TV (`TVPictureFirst`): which controls a playback carries, and the switch between Picture First and
/// the system's controls from the transport bar while something plays.
extension TVPlayerCoordinator {
    /// Gives the playback on screen the controls the viewer chose: Picture First, or the system player's own.
    func installControls() {
        guard PictureFirst.isEnabled else {
            playerVC.showsPlaybackControls = true
            return
        }
        let pictureFirst = pictureFirst ?? TVPictureFirst(coordinator: self)
        self.pictureFirst = pictureFirst
        pictureFirst.install()
    }

    /// Turns Picture First on or off for this playback and the ones after it; the picture and the sound go on.
    func setPictureFirst(_ on: Bool) {
        PictureFirst.isEnabled = on
        MidgarLog.notice("Picture First \(on ? "on" : "off") while playing ratingKey=\(request.ratingKey) (tvOS)", category: .playback)
        if on {
            playerVC.contextualActions = []
            installControls()
        } else {
            pictureFirst?.remove()
            pictureFirst = nil
            playerVC.showsPlaybackControls = true
        }
        refreshOffers()
        refreshTrackMenus()
    }

    /// Menu on Picture First's remote: the playback finishes as it does when the system's controls ask to close, since
    /// with them away the press would otherwise dismiss the player behind the engine's back.
    func closeOnMenu() {
        if Preferences.cornerPlayback.shrinksOnBack, shrinkToCorner() { return }
        MidgarLog.notice("Picture First closing the player on Menu ratingKey=\(request.ratingKey)", category: .playback)
        Task { await finish(animated: true) }
    }

    /// The transport bar's switch for Picture First: on, the controls step away for the picture.
    func pictureFirstMenuItem() -> UIAction {
        let on = pictureFirst != nil
        return UIAction(
            title: PictureFirst.title,
            subtitle: String(localized: "Beta", comment: "Marks a player mode still being tried out"),
            image: UIImage(systemName: "arrow.up.left.and.arrow.down.right"),
            state: on ? .on : .off
        ) { [weak self] _ in
            self?.setPictureFirst(!on)
        }
    }

    func playerViewController(
        _ playerViewController: AVPlayerViewController,
        willTransitionToVisibilityOfTransportBar visible: Bool,
        with coordinator: any AVPlayerViewControllerAnimationCoordinator
    ) {
        guard !visible, pictureFirst != nil else { return }
        coordinator.addCoordinatedAnimations(nil) { [weak self] _ in
            self?.pictureFirst?.transportBarHid()
        }
    }
}
