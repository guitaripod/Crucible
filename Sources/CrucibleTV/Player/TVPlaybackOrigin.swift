import UIKit

/// A screen a playback was started from that moves on with the viewer: it hears that the player is about to go while the
/// player still covers it, with everything the viewer watched already in `RecentPlayback`.
@MainActor
protocol TVPlaybackOrigin: UIViewController {
    /// Gets ready to be seen again and returns the screen the player leaves to: this one, or the one it put in its place.
    func playerWillLeave() -> UIViewController
}
