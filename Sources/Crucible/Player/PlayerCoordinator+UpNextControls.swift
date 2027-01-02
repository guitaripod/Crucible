import AVKit
@preconcurrency import UIKit

/// The system player draws its controls over everything the app puts on the picture, and brings them up by itself when an item ends. They leave
/// the Up Next card to itself: the card already says all there is to do, and its buttons have to take the first tap. They go once, as they
/// would by themselves a few seconds later, so a tap on the picture brings them up as always, for someone who wants a scene again.
extension PlayerCoordinator {
    /// As long as the controls take to fade, and the system to bring them up at the end of an item.
    private static let timeToGo: Duration = .milliseconds(400)
    /// As long as the system takes to put them up again when it is allowed to and wants to.
    private static let timeToCome: Duration = .milliseconds(50)

    /// Puts the system's controls away as the card comes up, and again as the item ends under it. The deck and Picture First draw their own,
    /// which leave the card its place.
    func putControlsAway() {
        guard surface == nil, deck?.window == nil, let playerVC else { return }
        stopHoldingControls()
        playerVC.showsPlaybackControls = false
        controlsReturn = Task { [weak self] in
            try? await Task.sleep(for: Self.timeToGo)
            guard !Task.isCancelled else { return }
            self?.showControls()
            try? await Task.sleep(for: Self.timeToCome)
            guard !Task.isCancelled else { return }
            self?.controlsReturn = nil
            self?.keepControlsAwayIfTheyCameBack()
        }
    }

    /// Lets the system's controls come up again before their time.
    @objc func allowControls() {
        guard controlsReturn != nil || controlsTap != nil else { return }
        stopHoldingControls()
        showControls()
    }

    /// A film that was opened past its end never ran, and gets the controls back the moment they are allowed. There they wait for a tap on the
    /// picture; the system takes that one to allow them and the next to show them.
    private func keepControlsAwayIfTheyCameBack() {
        guard upNextOverlay != nil, let playerVC, Self.showsControl(in: playerVC.view, except: playerVC.contentOverlayView) else { return }
        playerVC.showsPlaybackControls = false
        let tap = UITapGestureRecognizer(target: self, action: #selector(allowControls))
        tap.cancelsTouchesInView = false
        playerVC.view.addGestureRecognizer(tap)
        controlsTap = tap
    }

    /// The system's buttons are ordinary controls in its view; the app's own stand in the overlay.
    private static func showsControl(in view: UIView, except overlay: UIView?) -> Bool {
        guard view !== overlay, !view.isHidden, view.alpha > 0 else { return false }
        return view is UIControl || view.subviews.contains { showsControl(in: $0, except: overlay) }
    }

    /// Unless Crucible's own controls took over in the meantime.
    private func showControls() {
        guard surface == nil, deck?.window == nil else { return }
        playerVC?.showsPlaybackControls = true
    }

    private func stopHoldingControls() {
        controlsReturn?.cancel()
        controlsReturn = nil
        if let controlsTap { controlsTap.view?.removeGestureRecognizer(controlsTap) }
        controlsTap = nil
    }

    /// Whether the system may put its button for the text in the picture over it. The button comes up whenever a film stands still, and at the end
    /// of an item it would stick out from under the card.
    func offerTextInPicture(_ offers: Bool) {
        playerVC?.allowsVideoFrameAnalysis = offers
    }
}
