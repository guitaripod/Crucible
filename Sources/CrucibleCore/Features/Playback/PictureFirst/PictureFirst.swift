import Foundation

/// Picture First (Beta): a player with nothing over the picture. The title is moved through by the hand on it, not by a
/// control drawn on it: a slide across the picture (a clickpad, a touchpad, the wheel, a stick) scrubs, and the only marks
/// on screen while it does are a hairline under the picture and the time. Everything else (tracks, speed, the sleep timer,
/// closing) waits in the player's menu until asked for.
package enum PictureFirst {
    private static let enabledKey = "player.pictureFirst"

    /// Whether the player starts as Picture First. Off until the viewer turns it on.
    package static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// How long the hairline and the time stay after a scrub or a skip lands, before the picture is left alone again.
    package static let readoutLinger = 1.4

    /// The section of Playback settings the mode is offered in, which says what it is.
    package static let settingsSection = String(localized: "Beta", comment: "Settings section holding features still being tried out")

    package static let title = String(localized: "Picture First", comment: "Player mode with no controls over the picture, scrubbed by sliding across it")

    package static let leave = String(localized: "Show Controls", comment: "Player menu item that leaves Picture First for the player with controls")

    package static let enter = String(localized: "Picture First (Beta)", comment: "Player menu item that switches to Picture First, the player with nothing over the picture")

    package static let explanation = String(
        localized: "Nothing covers the picture while it plays. Scrubbing shows only a thin line and the time, and the player’s menu waits until you ask for it.",
        comment: "Explanation of the Picture First player setting"
    )

    /// The one line that says how the hand moves through the title here, shown under the picture the first few times.
    package enum Hint {
        case touch
        case remote
        case desk
        case pad

        package var text: String {
            switch self {
            case .touch:
                return String(localized: "Slide to scrub · Double-tap a side to skip · Touch and hold for the menu", comment: "Picture First hint on iPhone and iPad")
            case .remote:
                return String(localized: "Pause, then swipe the clickpad to scrub · Click a side to skip · Swipe down for the controls", comment: "Picture First hint on Apple TV")
            case .desk:
                return String(localized: "Scroll or drag to scrub · Arrows skip · Right-click for the menu", comment: "Picture First hint on the Linux desktop")
            case .pad:
                return String(localized: "Turn the right stick to scrub · The d-pad skips · X for the controls", comment: "Picture First hint on the Steam Deck and other gamepads")
            }
        }
    }

    private static let hintsShownKey = "player.pictureFirst.hints"
    /// How many times the hint is shown before the viewer is trusted to remember it.
    private static let hintShows = 3

    /// Whether the hint is due, counting this showing when it is.
    package static func takeHint() -> Bool {
        let shown = UserDefaults.standard.integer(forKey: hintsShownKey)
        guard shown < hintShows else { return false }
        UserDefaults.standard.set(shown + 1, forKey: hintsShownKey)
        return true
    }

    package static let keywords = String(
        localized: "minimal, clean, immersive, fullscreen, gestures, swipe, scrub, seek, no controls, overlay, beta, experimental",
        comment: "Search keywords for the Picture First player setting, comma separated"
    )

    /// "+2:30" or "−0:45": how far a scrub has moved from where it began.
    package static func shift(_ seconds: Double) -> String {
        let sign = seconds < 0 ? "−" : "+"
        return sign + Formatters.timestamp(abs(seconds).rounded())
    }

    /// "+10 s" or "−30 s": what a run of skips has added up to.
    package static func skipped(_ seconds: Int) -> String {
        let sign = seconds < 0 ? "−" : "+"
        let amount = abs(seconds)
        guard amount >= 60, amount % 60 == 0 else {
            return sign + String(localized: "\(amount) s", comment: "A skip of some seconds in the Picture First player, as in “+10 s”")
        }
        return sign + String(localized: "\(amount / 60) min", comment: "A skip of whole minutes in the Picture First player, as in “+2 min”")
    }
}
