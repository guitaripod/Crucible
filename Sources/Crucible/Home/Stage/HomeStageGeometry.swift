import CrucibleDesign
import UIKit

/// How the stage at the top of Home fills a window, read from the window's own size and never from the device: a tall narrow
/// one gets the picture above centred words, any other the picture across its whole width with the words at its leading side.
struct HomeStageGeometry: Equatable {
    let window: CGSize
    let isUpright: Bool
    /// Too short for more than the stage and the row of times under it, as a phone on its side is.
    let isShort: Bool
    /// From the top of the window, under the bars, to the bottom of the stage.
    let height: CGFloat

    /// What a short window keeps under the stage: the row of times, or the head of the first row.
    private static let shortWindowPeek: CGFloat = 106

    /// `bottomBar` is what the bar at the bottom covers: the stage of a short window ends above it.
    init(window: CGSize, bottomBar: CGFloat = 0) {
        self.window = window
        isShort = window.height < 500 && window.width > window.height
        isUpright = Theme.Room(width: window.width, height: window.height) == .compact && window.height > window.width
        if isUpright {
            height = min(window.height * 0.63, window.width * 1.4).rounded()
        } else if isShort {
            height = (window.height - bottomBar - Self.shortWindowPeek).rounded()
        } else {
            height = min(window.height * 0.68, window.width * 0.7).rounded()
        }
    }

    var pictureLook: StagePicture.Look {
        let picture = CGSize(width: window.width, height: isUpright ? min(height, (window.width * 1.16).rounded()) : height)
        var look = StagePicture.Look(size: picture, scale: 2, bottomFade: isUpright ? 0.42 : 0.5)
        look.leadingShade = isUpright ? 0 : 0.6
        return look
    }

    /// The width a server is asked for: the picture fills the room, so an upright window needs more of it than it shows.
    var pixelWidth: Int { isUpright || window.width > 700 ? 1920 : 1280 }

    var logoBox: CGSize {
        isUpright ? CGSize(width: min(window.width * 0.74, 340), height: 120) : CGSize(width: min(window.width * 0.42, 460), height: isShort ? 58 : 150)
    }
}
