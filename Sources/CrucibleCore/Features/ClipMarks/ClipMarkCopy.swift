import Foundation

/// The words of marking a moment on one device to make a clip of it on another.
package enum ClipMarkCopy {
    package static var mark: String { String(localized: "Mark for a Clip", comment: "Player button on Apple TV and Linux: remembers this moment so the viewer can make a clip of it on their iPhone or iPad") }
    package static let symbol = "scissors"
    package static var hint: String { String(localized: "Make the clip on your iPhone or iPad. It waits on Home in Crucible.", comment: "Shown on a TV after a moment was marked for a clip") }
    package static var failed: String { String(localized: "The moment could not be marked", comment: "Shown on a TV when the server did not take a moment marked for a clip") }
    package static var row: String { String(localized: "Clips to Make", comment: "Home row, and name of the playlist, of moments marked on a TV to make clips of") }
    package static var playlist: String { row }
    package static var playlistSummary: String { String(localized: "Moments I marked in Crucible to make clips of.", comment: "Description of the playlist that keeps moments marked on a TV, seen in other Plex apps") }
    package static var remove: String { String(localized: "Remove", comment: "Menu item that takes a marked moment off the list of clips to make") }
    package static var open: String { ClipStudioCopy.make }
    package static var gone: String { String(localized: "This title could not be opened", comment: "Alert when a moment marked for a clip is in a title the server does not hand over") }

    /// "Marked at 42:10".
    package static func marked(at seconds: Double) -> String {
        String(localized: "Marked at \(clock(seconds))", comment: "Shown on a TV after a moment was marked for a clip, with the time into the film")
    }

    package static func clock(_ seconds: Double) -> String {
        let whole = Int(max(seconds, 0))
        return whole >= 3600 ? String(format: "%d:%02d:%02d", whole / 3600, whole / 60 % 60, whole % 60) : String(format: "%d:%02d", whole / 60, whole % 60)
    }
}
