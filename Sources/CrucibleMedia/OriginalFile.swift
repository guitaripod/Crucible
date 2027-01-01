import AVFoundation
import CrucibleCore
import Foundation

/// A file the engine that comes with the app has open (`OriginalFiles`): it repackages the file as it plays and hands it to a player
/// of its own, which stays the same for as long as the file is open. The item in that player may change under it, for another sound
/// track or after the app was away.
///
/// The player's clock is the title's own, so to the rest of Crucible this is a file played as it is. Whoever holds the player may play,
/// pause and seek it directly; `play` and `seek` here also wait for what the engine has to do first.
@MainActor
package protocol OriginalFile: AnyObject {
    var player: AVPlayer { get }
    /// Told what happens to the file, until it is closed.
    var tell: (@MainActor (OriginalFileEvent) -> Void)? { get set }
    /// Where the picture is. Outside the app's own screen nothing can be drawn over it, so the subtitle then travels with the picture.
    var screen: PictureScreen { get set }

    func play()
    func seek(to position: Double) async
    /// Plays the sound track the server knows as `id`, from where the viewer is. False when the engine finds no such track.
    func choose(sound id: Int) -> Bool
    /// Reads the subtitle the server knows as `id`, or none. False when the engine finds no such track.
    func choose(subtitle id: Int?) -> Bool
    /// What to draw over the picture when the player's clock reads `position`.
    func subtitles(at position: Double) -> DrawnSubtitles
    /// Opens the same title from another address or in another version, in the same player. Throws when it cannot.
    func reopen(_ request: OriginalFileRequest) async throws
    /// Lets go of the file and empties the player. `resetsDisplay` gives a television its own picture mode back.
    func close(resetsDisplay: Bool)
}

/// Where the picture of a playing film is seen.
package enum PictureScreen: Sendable {
    case app
    /// Picture in Picture.
    case window
    /// A television or a display the device sends the picture to.
    case other
}

package enum OriginalFileEvent: Sendable {
    /// Another item is in the player, which starts where the viewer was.
    case itemChanged
    /// What there is to draw may have changed.
    case subtitlesChanged
    /// The viewer chose a subtitle, or none, in the system's own controls or through Siri.
    case subtitleAsked(Int?)
    case ended
    case failed(OriginalFileFailure)
}

/// Why a file could not be opened or stopped playing. `isTheFile` is false when the file is not to blame, as when the server went away.
package struct OriginalFileFailure: Error, Sendable {
    package let message: String
    package let isTheFile: Bool

    package init(message: String, isTheFile: Bool) {
        self.message = message
        self.isTheFile = isTheFile
    }
}

/// The subtitles to draw and how long they stay the same, on the player's clock.
package struct DrawnSubtitles {
    package let shown: [DrawnSubtitle]
    package let span: Range<Double>

    package init(shown: [DrawnSubtitle], span: Range<Double>) {
        self.shown = shown
        self.span = span
    }
}

/// One subtitle the app draws over the film itself.
package struct DrawnSubtitle: Equatable {
    package struct Run: Equatable, Sendable {
        package let text: String
        package let isBold: Bool
        package let isItalic: Bool
        package let isUnderlined: Bool
        /// Red, green and blue, 0 to 1, when the subtitle brings a colour of its own.
        package let colour: SIMD3<Double>?

        package init(text: String, isBold: Bool = false, isItalic: Bool = false, isUnderlined: Bool = false, colour: SIMD3<Double>? = nil) {
            self.text = text
            self.isBold = isBold
            self.isItalic = isItalic
            self.isUnderlined = isUnderlined
            self.colour = colour
        }
    }

    package enum Body: Equatable {
        /// `corner` is where on the picture the text stands, as on a number pad: 2 is the bottom, 8 the top. With an `anchor`, in parts
        /// of the picture, that corner of the text stands there instead.
        case text([Run], corner: Int, anchor: CGPoint?)
        /// A picture of the text, at a place given in parts of the film's picture, which it may reach out of.
        case picture(CGImage, place: CGRect)
    }

    package let id: Int
    package let body: Body

    package init(id: Int, body: Body) {
        self.id = id
        self.body = body
    }
}

/// How the app opens files with the engine it carries, set once at launch.
@MainActor
package enum OriginalFileOpener {
    package typealias Open = @MainActor (OriginalFileRequest) async throws -> any OriginalFile

    private(set) static var open: Open?

    package static func install(_ open: @escaping Open) {
        self.open = open
        OriginalFiles.install()
    }
}

/// Follows a player and says what subtitle belongs on its picture, for the surface to draw. It looks twenty times a second and only asks
/// again once the time it was given runs out.
@MainActor
final class SubtitleFeed {
    private static let pace = CMTime(value: 1, timescale: 20)

    var draw: (@MainActor ([DrawnSubtitle]) -> Void)? {
        didSet { draw?(shown) }
    }
    /// Told when the picture goes to another screen over AirPlay or a cable, and when it is back.
    var screenChanged: (@MainActor () -> Void)?
    /// Whether nothing is drawn, since the picture is in a window of the system's.
    var isHeld = false {
        didSet { if isHeld != oldValue { refresh() } }
    }

    private var player: AVPlayer?
    private var observer: Any?
    private var read: (@MainActor (Double) -> DrawnSubtitles)?
    private var span = 0.0..<0.0
    private var isElsewhere = false
    private(set) var shown: [DrawnSubtitle] = []

    func start(on player: AVPlayer, reading read: @escaping @MainActor (Double) -> DrawnSubtitles) {
        stop()
        self.player = player
        self.read = read
        observer = player.addPeriodicTimeObserver(forInterval: Self.pace, queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.look(at: time.seconds) }
        }
        refresh()
    }

    func stop() {
        if let observer { player?.removeTimeObserver(observer) }
        observer = nil
        player = nil
        read = nil
        show([])
    }

    /// Looks again at once, for a subtitle that arrived or was changed.
    func refresh() {
        span = 0..<0
        guard let player else { return }
        look(at: player.currentTime().seconds)
    }

    private func look(at seconds: Double) {
        guard let player, let read else { return }
        if player.isExternalPlaybackActive != isElsewhere {
            isElsewhere.toggle()
            span = 0..<0
            screenChanged?()
        }
        guard !isHeld, !isElsewhere else { return show([]) }
        guard seconds.isFinite else { return }
        guard !span.contains(seconds) else { return draw?(shown) ?? () }
        let next = read(seconds)
        span = next.span
        show(next.shown)
    }

    private func show(_ subtitles: [DrawnSubtitle]) {
        guard subtitles != shown else { return }
        shown = subtitles
        draw?(subtitles)
    }
}
