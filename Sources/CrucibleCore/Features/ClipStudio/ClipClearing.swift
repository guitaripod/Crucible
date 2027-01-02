import Foundation

/// The part of a clip that stays clear where it is watched, as shares of its sides. TikTok, Reels and Shorts lay a name and a caption
/// over the bottom of an upright video, their buttons down its right and a bar over its top; everywhere else only a margin is kept.
package struct ClipClearing: Equatable, Sendable {
    package let left: Double
    package let top: Double
    package let right: Double
    package let bottom: Double

    package init(for shape: ClipShape) {
        switch shape {
        case .tall: (left, top, right, bottom) = (0.055, 0.11, 0.13, 0.2)
        case .phone: (left, top, right, bottom) = (0.055, 0.1, 0.055, 0.1)
        case .original, .feed, .square, .wide: (left, top, right, bottom) = (0.055, 0.05, 0.055, 0.055)
        }
    }

    /// Whether anything is laid over the clip where it goes.
    package static func isCovered(_ shape: ClipShape) -> Bool { shape == .tall }
}
