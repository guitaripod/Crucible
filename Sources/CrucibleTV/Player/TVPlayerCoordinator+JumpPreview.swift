import CrucibleCore
import CrucibleMedia
import UIKit

/// What the viewer sees while a jump's picture is late. A server busy with other work, or one that has to encode the picture, can
/// leave the old place playing for a second or more; the still of the place they are going to then shows above the total, follows
/// further clicks and gives way to the picture itself. A jump that lands at once, as nearly every one does, never shows it.
extension TVPlayerCoordinator {
    /// How long a picture may take before its still stands in for it.
    private static let lateAfter: Duration = .milliseconds(500)
    /// How often the wait is looked at.
    private static let glance: Duration = .milliseconds(50)

    /// Follows the jump just made until its picture is there. One follower serves a whole run of clicks.
    func previewLateLanding() {
        guard pictureFirst == nil, jumpPreviewTask == nil, let stills = stillsOfTitle() else { return }
        jumpPreviewTask = Task { [weak self] in
            while !Task.isCancelled, let self, let session, let wait = session.pictureWait {
                if wait > Self.lateAfter, let place = session.absolutePosition {
                    jumpIndicator?.showStill(stills.still(at: place)?.image)
                }
                try? await Task.sleep(for: Self.glance)
            }
            guard !Task.isCancelled, let self else { return }
            jumpIndicator?.showStill(nil)
            jumpPreviewTask = nil
        }
    }

    /// Lets go of the title's stills, for the next title or a player going away.
    func dropJumpPreview() {
        jumpPreviewTask?.cancel()
        jumpPreviewTask = nil
        jumpStills = nil
        jumpIndicator?.showStill(nil)
    }

    /// The stills of the file on screen, made on the first jump: the index is small and read at once, and nothing more of it is
    /// fetched until a still is wanted.
    private func stillsOfTitle() -> (any ServerStills)? {
        guard request.offline == nil, let part = ScrubStills.part(of: session?.stream?.media) else { return nil }
        if let jumpStills, jumpStills.partID == part.id { return jumpStills }
        let stills = ServerStillSource.stills(of: part, api: api)
        jumpStills = stills
        return stills
    }
}
