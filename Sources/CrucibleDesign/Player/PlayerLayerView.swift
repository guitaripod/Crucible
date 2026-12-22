import AVFoundation
import UIKit

/// A view whose own layer draws a player's picture.
package final class PlayerLayerView: UIView {
    package override class var layerClass: AnyClass { AVPlayerLayer.self }

    package var playerLayer: AVPlayerLayer {
        guard let layer = layer as? AVPlayerLayer else { fatalError("PlayerLayerView is backed by an AVPlayerLayer") }
        return layer
    }

    private var wake: Task<Void, Never>?

    /// Draws `player`'s picture from now on, beside whatever else draws it. A layer that joins a player standing still, or one that
    /// just reached its end, can wait for a frame that never comes: one with nothing to show after a moment has the player seek to
    /// where it already is, which hands every layer that frame.
    package func draw(_ player: AVPlayer?) {
        wake?.cancel()
        playerLayer.player = player
        guard let player else { return }
        wake = Task { [weak self] in
            for _ in 0..<4 {
                try? await Task.sleep(for: .seconds(0.5))
                guard !Task.isCancelled, let self, !playerLayer.isReadyForDisplay else { return }
                guard player.timeControlStatus == .paused, player.currentItem?.status == .readyToPlay else { continue }
                await player.seek(to: player.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }
    }
}

extension AVPlayer {
    /// Standing still with something left to play. A title that ran to its end stands still too, with nothing to press play for.
    package var isWaitingForPlay: Bool {
        guard timeControlStatus == .paused, let item = currentItem else { return false }
        let left = item.duration - item.currentTime()
        return !left.isNumeric || left.seconds > 0.5
    }
}
