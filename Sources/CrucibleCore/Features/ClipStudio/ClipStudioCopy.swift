import Foundation

/// The words of cutting a clip out of what plays.
package enum ClipStudioCopy {
    package static var make: String { String(localized: "Make a Clip", comment: "Player button and menu item that opens the clip editor at the moment on screen") }
    package static var short: String { String(localized: "Clip", comment: "Short name of Make a Clip on the player's control chip") }
    package static let symbol = "scissors"

    package static var loading: String { String(localized: "Getting the scene", comment: "Clip editor while the stretch of the title around the pause is fetched from the server") }
    package static var making: String { String(localized: "Making your clip", comment: "Clip editor while the finished video file is written") }
    package static var saved: String { String(localized: "Saved to Photos", comment: "Shown after a clip was added to the photo library") }
    package static var saveFailed: String { String(localized: "The clip could not be saved", comment: "Title of the alert shown when a clip could not be added to the photo library") }
    package static var saveFailedHint: String { String(localized: "Photos did not take the clip. Share it instead, or free up some space and try again.", comment: "Message of the alert shown when a clip could not be added to the photo library") }
    package static var makeFailed: String { String(localized: "The clip could not be made", comment: "Title of the alert shown when writing the clip's video file failed") }
    package static var loadFailed: String { String(localized: "This scene could not be opened", comment: "Clip editor when the server did not deliver the stretch of the title to cut from") }
    package static var olderDownload: String { String(localized: "This download is from an older version of Crucible. Download the title again to make clips of it offline.", comment: "Clip editor for a downloaded title stored in a format clips cannot be cut from, while the server is out of reach") }
    package static var allowPhotos: String { String(localized: "To save your clips, allow Crucible to add to your photo library in Settings.", comment: "Message of the alert shown when Crucible may not save a clip to the photo library") }
    package static var discard: String { String(localized: "Discard This Clip?", comment: "Title of the question asked when the clip editor is closed after changes") }

    package static var start: String { String(localized: "Start of the clip", comment: "Accessibility label of the handle that moves where a clip begins") }
    package static var end: String { String(localized: "End of the clip", comment: "Accessibility label of the handle that moves where a clip ends") }
    package static var expand: String { String(localized: "See It Full Screen", comment: "Clip editor button: shows the clip alone on the whole screen") }
    package static var whole: String { String(localized: "Clip position", comment: "Accessibility label of the clip itself on the timeline, which can be moved earlier or later with its length kept") }
    package static var earlier: String { String(localized: "Earlier Scene", comment: "Clip editor button that loads an earlier part of the title to cut from") }
    package static var later: String { String(localized: "Later Scene", comment: "Clip editor button that loads a later part of the title to cut from") }

    package static var shape: String { String(localized: "Format", comment: "Clip editor tab: the clip's picture format, such as square or vertical") }
    package static var look: String { String(localized: "Look", comment: "Clip editor tab: the colour filters for a clip") }
    package static var motion: String { String(localized: "Motion", comment: "Clip editor tab: playback speed and slow zoom of a clip") }
    package static var text: String { String(localized: "Text", comment: "Clip editor tab: subtitles, the title and the viewer's own words drawn on a clip") }

    package static var fits: String { String(localized: "Whole Picture", comment: "Clip editor switch: show the whole picture over a blurred background instead of filling the format") }
    package static var zooms: String { String(localized: "Slow Zoom", comment: "Clip editor effect: the picture slowly moves closer through the clip") }
    package static var subtitles: String { String(localized: "Subtitles") }
    package static var title: String { String(localized: "Title and Episode", comment: "Clip editor switch: write the name of the film or show and the episode on the clip") }
    package static var words: String { String(localized: "Add your own words", comment: "Placeholder of the field for a caption drawn on a clip") }
    package static var moveHint: String { String(localized: "Drag or pinch the picture to place it", comment: "Hint in the clip editor: the picture can be moved and zoomed inside the clip's format") }
    package static var fills: String { String(localized: "Fill the Format", comment: "Clip editor button: the picture fills the whole format and its sides are cut off") }

    package static func name(of shape: ClipShape) -> String {
        switch shape {
        case .original: String(localized: "Original")
        case .tall: String(localized: "Vertical", comment: "Clip editor: a 9:16 video for phones")
        case .phone: String(localized: "Full Phone", comment: "Clip editor format: a video as tall as a phone's own screen, 9:19.5")
        case .feed: String(localized: "Feed Post", comment: "Clip editor format: an upright 4:5 video for posts in a social feed")
        case .square: String(localized: "Square")
        case .wide: String(localized: "Widescreen", comment: "Clip editor format: a 16:9 video for televisions and computers")
        }
    }

    /// What a shape is for, in one line under the picture.
    package static func purpose(of shape: ClipShape) -> String? {
        switch shape {
        case .original: nil
        case .tall: String(localized: "Fills the screen in TikTok, Reels and Shorts", comment: "Clip editor: what the vertical 9:16 format is for")
        case .phone: String(localized: "Fills a whole phone, edge to edge", comment: "Clip editor: what the 9:19.5 format is for")
        case .feed: String(localized: "As tall as a feed shows", comment: "Clip editor: what the 4:5 format is for, posts in a scrolling social feed")
        case .square: String(localized: "Looks the same in every feed", comment: "Clip editor: what the square format is for")
        case .wide: String(localized: "Fills a TV or a computer", comment: "Clip editor: what the 16:9 format is for")
        }
    }

    package static func name(of look: ClipLook) -> String {
        switch look {
        case .original: String(localized: "Original")
        case .vivid: String(localized: "Vivid", comment: "Clip filter: stronger colours")
        case .golden: String(localized: "Golden", comment: "Clip filter: warm evening light")
        case .midnight: String(localized: "Midnight", comment: "Clip filter: cold blue night")
        case .noir: String(localized: "Noir", comment: "Clip filter: black and white with deep shadows")
        case .film: String(localized: "Old Film", comment: "Clip filter: faded colours with grain")
        case .tape: String(localized: "VHS", comment: "Clip filter: worn video tape")
        }
    }

    /// A length as the editor shows it while it is trimmed: tenths of a second, since a frame is less than one.
    package static func length(_ seconds: Double) -> String {
        let tenths = Int((max(seconds, 0) * 10).rounded())
        return String(format: "%d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }

    /// How a clip's file is called, for whoever it is sent to.
    package static func fileName(title: String, show: String?, season: Int?, episode: Int?, at seconds: Double) -> String {
        let code = Formatters.episodeCode(season, episode)
        let name = show.map { [$0, code].compactMap { $0 }.joined(separator: " ") } ?? title
        let clean = name.components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|\n")).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let whole = Int(max(seconds, 0))
        let clock = whole >= 3600 ? String(format: "%d.%02d.%02d", whole / 3600, whole / 60 % 60, whole % 60) : String(format: "%d.%02d", whole / 60, whole % 60)
        return "\(clean.isEmpty ? "Clip" : String(clean.prefix(80))) \(clock).mp4"
    }
}
