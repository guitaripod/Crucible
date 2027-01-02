import Foundation

/// The shape of a clip's picture.
package enum ClipShape: String, CaseIterable, Sendable {
    case original
    case tall
    case square

    /// Width over height; nil keeps the title's own.
    package var aspect: Double? {
        switch self {
        case .original: nil
        case .tall: 9.0 / 16
        case .square: 1
        }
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
    /// Whether the picture fills a shape narrower than its own; off, all of it shows over a blurred copy of itself.
    package var fills = true
    /// Which part of the picture a narrower shape shows, from its left edge (0) to its right (1).
    package var pan = 0.5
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
        let longSide = shortSide * 16 / 9
        let content = Box(
            x: picture.left * frameWidth, y: picture.top * frameHeight,
            width: max(picture.width * frameWidth, 2), height: max(picture.height * frameHeight, 2)
        )
        let aspect = content.width / content.height
        guard let wanted = recipe.shape.aspect else {
            let scale = min(1, longSide / max(content.width, content.height), shortSide / min(content.width, content.height))
            width = Self.even(content.width * scale)
            height = Self.even(content.height * scale)
            crop = content
            place = Box(x: 0, y: 0, width: Double(width), height: Double(height))
            hasBackdrop = false
            return
        }
        width = Self.even(wanted <= 1 ? shortSide : shortSide * wanted)
        height = Self.even(Double(width) / wanted)
        if recipe.fills {
            let cropWidth = aspect > wanted ? content.height * wanted : content.width
            let cropHeight = aspect > wanted ? content.height : content.width / wanted
            let pan = min(max(recipe.pan, 0), 1)
            crop = Box(
                x: content.x + (content.width - cropWidth) * pan, y: content.y + (content.height - cropHeight) / 2,
                width: cropWidth, height: cropHeight
            )
            place = Box(x: 0, y: 0, width: Double(width), height: Double(height))
            hasBackdrop = false
        } else {
            crop = content
            let scale = min(Double(width) / content.width, Double(height) / content.height)
            let size = (width: content.width * scale, height: content.height * scale)
            place = Box(x: (Double(width) - size.width) / 2, y: (Double(height) - size.height) / 2, width: size.width, height: size.height)
            hasBackdrop = abs(aspect - wanted) > 0.01
        }
    }

    private static func even(_ value: Double) -> Int { max(Int((value / 2).rounded()) * 2, 2) }

    /// How many bits a second a clip of this size is given at `frameRate`: enough that a share sheet's own squeeze is the only one seen.
    package func bitrate(frameRate: Double) -> Int {
        let pixels = Double(width * height) * min(max(frameRate, 24), 60)
        return Int(min(max(pixels * 0.22, 3_000_000), 20_000_000))
    }

    /// How many points of pan one pixel of a drag over the clip stands for.
    package static func pan(_ pan: Double, draggedBy points: Double, across width: Double, recipe: ClipRecipe, aspect: Double) -> Double {
        guard recipe.fills, let wanted = recipe.shape.aspect, aspect > wanted, width > 0 else { return pan }
        let hidden = aspect / wanted - 1
        return min(max(pan - points / (width * hidden), 0), 1)
    }
}
