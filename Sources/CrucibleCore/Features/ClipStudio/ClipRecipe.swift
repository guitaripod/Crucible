import Foundation

/// The shape of a clip's picture, each one a place it is going to.
package enum ClipShape: String, CaseIterable, Sendable {
    case original
    /// What TikTok, Reels, Shorts and stories fill their screen with.
    case tall
    /// A phone's own screen from edge to edge, taller than any of those apps play.
    case phone
    /// The tallest a picture stands in a feed that scrolls.
    case feed
    case square
    /// A television's or a computer's screen.
    case wide

    /// Width over height; nil keeps the title's own.
    package var aspect: Double? {
        switch self {
        case .original: nil
        case .tall: 9.0 / 16
        case .phone: 9 / 19.5
        case .feed: 4.0 / 5
        case .square: 1
        case .wide: 16.0 / 9
        }
    }

    /// The shape as numbers, the way the apps it is for name it.
    package var ratio: String? {
        switch self {
        case .original: nil
        case .tall: "9:16"
        case .phone: "9:19.5"
        case .feed: "4:5"
        case .square: "1:1"
        case .wide: "16:9"
        }
    }

    /// The shapes worth offering for a picture of `aspect`: its own, and every other that would look different.
    package static func offered(for aspect: Double) -> [ClipShape] {
        allCases.filter { shape in shape.aspect.map { abs($0 / aspect - 1) > 0.03 } ?? true }
    }
}

/// How a clip's picture is graded.
package enum ClipLook: String, CaseIterable, Sendable {
    case original
    case vivid
    case golden
    case midnight
    case noir
    case film
    case tape
}

package enum ClipSpeed: Double, CaseIterable, Sendable {
    case half = 0.5
    case normal = 1
    case oneAndAHalf = 1.5
    case double = 2

    package var label: String { "\(rawValue.formatted(.number.precision(.fractionLength(0...1))))×" }
}

/// Everything chosen about a clip but the stretch it covers. The preview and the file are drawn from the same recipe, so what was
/// seen is what is sent.
package struct ClipRecipe: Equatable, Hashable, Sendable {
    package var shape = ClipShape.original
    package var placement = ClipPlacement()
    package var look = ClipLook.original
    package var speed = ClipSpeed.normal
    /// A slow push in from the first frame to the last.
    package var zooms = false
    package var showsSubtitles = false
    package var showsTitle = false
    package var words = ""

    package init() {}

    package static let longestWords = 80
}

/// The part of a frame that holds the picture, from 0 to 1, past the black bars a wide film carries in its file.
package struct ClipPicture: Equatable, Sendable {
    package var left = 0.0
    package var top = 0.0
    package var width = 1.0
    package var height = 1.0

    package init() {}

    package init(left: Double, top: Double, width: Double, height: Double) {
        self.left = left
        self.top = top
        self.width = width
        self.height = height
    }
}

/// How a frame of a title is laid into a clip: what is cut out of it and how large the clip is drawn.
package struct ClipLayout: Equatable, Sendable {
    package struct Box: Equatable, Sendable {
        package let x: Double
        package let y: Double
        package let width: Double
        package let height: Double
    }

    /// The clip's size in pixels, always even, as an encoder needs.
    package let width: Int
    package let height: Int
    /// What of the frame shows, in its pixels from the top left.
    package let crop: Box
    /// Where that goes in the clip, in its pixels from the top left.
    package let place: Box
    /// Whether the clip shows more than the picture covers, which a blurred copy of it fills.
    package let hasBackdrop: Bool

    /// The shortest side a finished clip is drawn with; the longest is as much longer as on a television.
    package static let shortSide = 1080.0

    /// `shortSide` is the most the clip's shorter side may measure: less than the finished clip's for a picture that only has to keep
    /// up with a finger.
    package init(recipe: ClipRecipe, frameWidth: Double, frameHeight: Double, picture: ClipPicture = ClipPicture(), shortSide: Double = Self.shortSide) {
        let content = Box(
            x: picture.left * frameWidth, y: picture.top * frameHeight,
            width: max(picture.width * frameWidth, 2), height: max(picture.height * frameHeight, 2)
        )
        let size = Self.size(of: recipe.shape, content: content, shortSide: shortSide)
        (width, height) = (Self.even(size.width), Self.even(size.height))
        let canvas = (width: Double(width), height: Double(height))
        let fill = max(canvas.width / content.width, canvas.height / content.height)
        let scale = fill * recipe.placement.zoom(in: canvas.width / canvas.height, of: content.width / content.height)
        let across = Self.lay(content.width, along: canvas.width, scale: scale, pan: recipe.placement.x)
        let down = Self.lay(content.height, along: canvas.height, scale: scale, pan: recipe.placement.y)
        crop = Box(x: content.x + across.from, y: content.y + down.from, width: across.length, height: down.length)
        place = Box(x: across.place, y: down.place, width: across.room, height: down.room)
        hasBackdrop = across.room < canvas.width || down.room < canvas.height
    }

    private static func size(of shape: ClipShape, content: Box, shortSide: Double) -> (width: Double, height: Double) {
        guard let wanted = shape.aspect else {
            let scale = min(1, shortSide * 16 / 9 / max(content.width, content.height), shortSide / min(content.width, content.height))
            return (content.width * scale, content.height * scale)
        }
        return wanted <= 1 ? (shortSide, shortSide / wanted) : (shortSide * wanted, shortSide)
    }

    /// Lays `length` pixels of picture, drawn at `scale`, along a side of the clip: what of them shows, and where. A gap too thin to
    /// be meant is closed.
    private static func lay(_ length: Double, along side: Double, scale: Double, pan: Double) -> (from: Double, length: Double, place: Double, room: Double) {
        let drawn = length * scale
        guard drawn < side - 2 else {
            let shown = min(side / scale, length)
            return ((length - shown) * min(max(pan, 0), 1), shown, 0, side)
        }
        return (0, length, (side - drawn) / 2, drawn)
    }

    private static func even(_ value: Double) -> Int { max(Int((value / 2).rounded()) * 2, 2) }

    /// How many bits a second a clip of this size is given at `frameRate`: enough that a share sheet's own squeeze is the only one seen.
    package func bitrate(frameRate: Double) -> Int {
        let pixels = Double(width * height) * min(max(frameRate, 24), 60)
        return Int(min(max(pixels * 0.22, 3_000_000), 20_000_000))
    }
}
