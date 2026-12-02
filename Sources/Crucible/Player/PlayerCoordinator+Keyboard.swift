import AVKit
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
@preconcurrency import UIKit

/// What the keyboard and the remote ask the player for: the skip on screen, the next episode it
/// offers, and closing.
extension PlayerCoordinator {

    // MARK: - Keyboard

    /// What the on-screen skip button offers right now ("Skip Intro"), so the keyboard can take it too.
    var skipTitle: String? { shownSkip?.title }

    var offersNextEpisode: Bool { shownUpNext != nil }

    func performShownSkip() {
        guard let shownSkip else { return }
        Haptics.light()
        viewerActed()
        skip(to: shownSkip.target)
    }

    /// Ends playback. The haptic belongs to the control that was touched, not here: the player also closes by itself when a window
    /// closes, when another title starts in its place, and when another device finishes the item.
    func close() {
        Task { await dismissPlayer() }
    }

    func playOfferedNextEpisode() {
        guard let shownUpNext else { return }
        playNext(shownUpNext, byViewer: true)
    }
}
