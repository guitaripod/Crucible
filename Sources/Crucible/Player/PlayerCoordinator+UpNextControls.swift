import AVKit
@preconcurrency import UIKit

/// The system player brings its controls up by itself when an item ends, and draws them over everything the app puts on the
/// picture. Under the Up Next card they step aside: the card already says all there is to do by then, and its buttons have to
/// take the first tap. A tap on the picture brings them back, for someone who wants a scene again.
extension PlayerCoordinator {
    /// Hides the system's controls under a card shown at the end of an item. The deck and Picture First draw their own, which
    /// leave the card its place.
    func stepControlsAside() {
        guard surface == nil, controlsReturn == nil, let playerVC, playerVC.showsPlaybackControls else { return }
        playerVC.showsPlaybackControls = false
        let tap = UITapGestureRecognizer(target: self, action: #selector(bringControlsBack))
        tap.cancelsTouchesInView = false
        playerVC.view.addGestureRecognizer(tap)
        controlsReturn = tap
    }

    /// Gives the system's controls back, unless Crucible's own took over in the meantime.
    @objc func bringControlsBack() {
        guard let tap = controlsReturn else { return }
        controlsReturn = nil
        tap.view?.removeGestureRecognizer(tap)
        guard surface == nil, deck?.window == nil else { return }
        playerVC?.showsPlaybackControls = true
    }
}
