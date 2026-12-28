import Foundation

/// When a playback on Apple TV shrinks into the corner on its own (Picture in Picture). The player's own button for it is
/// always there, whatever this says.
package enum CornerPlayback: Int, CaseIterable, Sendable {
    /// Only the player's Picture in Picture button shrinks it.
    case button
    /// Back shrinks it instead of closing it.
    case back
    /// Back shrinks it, and so does leaving Crucible for the Home Screen or another app.
    case backAndLeaving

    package var shrinksOnBack: Bool { self != .button }
    package var shrinksOnLeaving: Bool { self == .backAndLeaving }

    package var title: String {
        switch self {
        case .button: return String(localized: "Only with Its Button", comment: "Picture in Picture setting on Apple TV: only the player's own button starts it")
        case .back: return String(localized: "When I Press Back", comment: "Picture in Picture setting on Apple TV: Back shrinks the player into a corner instead of closing it")
        case .backAndLeaving: return String(localized: "Back or Leaving Crucible", comment: "Picture in Picture setting on Apple TV: Back, or going to the Home Screen, shrinks the player into a corner")
        }
    }

    /// The setting's name, which is what Apple calls the feature.
    package static let settingTitle = String(localized: "Picture in Picture", comment: "Setting on Apple TV, Apple's own name for a video playing in a small window")

    package static let explanation = String(
        localized: "What you watch shrinks into a corner and plays on while you browse Crucible or use other apps. Press the TV button on the remote to move it, bring it back or close it.",
        comment: "Explanation of the Picture in Picture setting on Apple TV"
    )

    package static let symbol = "pip.enter"

    package static let keywords = String(
        localized: "pip, corner, mini player, small window, background, multitask, browse while watching",
        comment: "Search keywords for the Picture in Picture setting on Apple TV, comma separated"
    )
}

extension Preferences {
    private static let cornerPlaybackKey = "player.cornerPlayback"

    /// What shrinks the Apple TV's player into the corner besides its button.
    package static var cornerPlayback: CornerPlayback {
        get { CornerPlayback(rawValue: UserDefaults.standard.integer(forKey: cornerPlaybackKey)) ?? .button }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: cornerPlaybackKey) }
    }
}
