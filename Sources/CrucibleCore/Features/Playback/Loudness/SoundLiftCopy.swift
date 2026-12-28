import Foundation

/// The words of Boost Quiet Sound, in Settings and in the players.
package enum SoundLiftCopy {
    package static let symbol = "speaker.plus"

    package static var title: String {
        String(localized: "Boost Quiet Sound", comment: "Setting and player menu switch: quiet movies and shows play louder than full volume")
    }

    /// Before iOS and tvOS 27 a converted stream's sound is out of an app's reach, which the last sentence says.
    package static var explanation: String {
        if #available(iOS 27.0, tvOS 27.0, macOS 27.0, *) { return everywhere }
        return [everywhere, filesOnly].joined(separator: " ")
    }

    package static var keywords: String {
        String(localized: "volume, loud, louder, loudness, quiet, normalize, dialogue, voices, amplify", comment: "Search keywords for the Boost Quiet Sound setting, comma separated")
    }

    private static var everywhere: String {
        String(localized: "Plays quiet movies and shows louder than full volume. Holds back the loudest moments so nothing distorts. Dolby Atmos stays untouched on surround speakers.", comment: "Explanation of the Boost Quiet Sound setting")
    }

    private static var filesOnly: String {
        String(localized: "On this version of the system, only titles that play without conversion are boosted.", comment: "Added to the explanation of Boost Quiet Sound before iOS 27 and tvOS 27")
    }
}
