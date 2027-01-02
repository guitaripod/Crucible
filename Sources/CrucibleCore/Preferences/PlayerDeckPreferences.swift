import Foundation

/// A control the player's deck can carry in its second row: the one-press row under the transport.
package enum PlayerDeckControl: String, CaseIterable, Sendable {
    case volume

    /// The controls a person chooses between. Volume is not one of them: it is the deck's own slider,
    /// always on the deck, so it is never behind a tap.
    package static var selectable: [PlayerDeckControl] { allCases.filter { $0 != .volume } }
    case subtitles
    case audio
    case speed
    case quality
    case pictureInPicture
    case eyeComfort
    case clip

    package var title: String {
        switch self {
        case .volume: return String(localized: "Volume", comment: "Player control that opens the volume slider")
        case .subtitles: return String(localized: "Subtitles", comment: "Player control listing the subtitle tracks")
        case .audio: return String(localized: "Audio", comment: "Player control listing the audio tracks")
        case .speed: return String(localized: "Speed", comment: "Player control setting the playback speed")
        case .quality: return String(localized: "Quality", comment: "Player control setting the streaming quality")
        case .pictureInPicture: return String(localized: "Picture in Picture", comment: "Player control shrinking the picture into the system's floating window")
        case .eyeComfort: return EyeComfortCopy.title
        case .clip: return ClipStudioCopy.make
        }
    }

    /// The word a chip carries when it has room for one.
    package var shortTitle: String {
        switch self {
        case .pictureInPicture: return String(localized: "PiP", comment: "Short name of Picture in Picture on the player's control chip")
        case .clip: return ClipStudioCopy.short
        case .volume, .subtitles, .audio, .speed, .quality, .eyeComfort: return title
        }
    }

    package var symbol: String {
        switch self {
        case .volume: return "speaker.wave.2.fill"
        case .subtitles: return "captions.bubble"
        case .audio: return "speaker.wave.3"
        case .speed: return "gauge.with.dots.needle.67percent"
        case .quality: return "4k.tv"
        case .pictureInPicture: return "pip.enter"
        case .eyeComfort: return "sunset"
        case .clip: return ClipStudioCopy.symbol
        }
    }

    /// The row a player starts with: the ones a person reaches for while watching.
    package static let standard: [PlayerDeckControl] = [.volume, .subtitles, .speed, .clip, .eyeComfort, .pictureInPicture]
}

extension Preferences {
    private static let deckControlsKey = "player.deck.controls"

    /// The controls in the player's second row, in the order they are shown; a control taken out of it is still
    /// offered in the player's menu.
    package static var playerDeckControls: [PlayerDeckControl] {
        get {
            guard let stored = UserDefaults.standard.stringArray(forKey: deckControlsKey) else { return PlayerDeckControl.standard }
            return stored.compactMap(PlayerDeckControl.init(rawValue:))
        }
        set {
            UserDefaults.standard.set(newValue.map(\.rawValue), forKey: deckControlsKey)
        }
    }
}
