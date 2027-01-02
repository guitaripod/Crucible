import AVKit
@preconcurrency import UIKit

/// The system player draws its controls over everything the app puts on the picture, and brings them up by itself when an item ends. They leave
/// the Up Next card to itself: the card already says all there is to do, and its buttons have to take the first tap. They go once, as they
/// would by themselves a few seconds later, so a tap on the picture brings them up as always, for someone who wants a scene again.
extension PlayerCoordinator {
    /// As long as the controls take to fade, and the system to bring them up at the end of an item.
    private static let timeToGo: Duration = .milliseconds(400)

    /// Puts the system's controls away as the card comes up, and again as the item ends under it. The deck and Picture First draw their own,
    /// which leave the card its place.
    func putControlsAway() {
        guard surface == nil, deck?.window == nil, let playerVC else { return }
        playerVC.showsPlaybackControls = false
        controlsReturn?.cancel()
        controlsReturn = Task { [weak self] in
            try? await Task.sleep(for: Self.timeToGo)
            guard !Task.isCancelled else { return }
            self?.allowControls()
        }
    }

    /// Lets the system's controls come up again, unless Crucible's own took over in the meantime.
    func allowControls() {
        guard let pending = controlsReturn else { return }
        pending.cancel()
        controlsReturn = nil
        guard surface == nil, deck?.window == nil else { return }
        playerVC?.showsPlaybackControls = true
    }

    /// Whether the system may put its button for the text in the picture over it. The button comes up whenever a film stands still, and at the end
    /// of an item it would stick out from under the card.
    func offerTextInPicture(_ offers: Bool) {
        playerVC?.allowsVideoFrameAnalysis = offers
    }
}
