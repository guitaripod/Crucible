import CrucibleCore
import CrucibleDesign
import UIKit

/// Every tvOS-only number of the design system, in points on the 1920x1080 canvas. Colours, fonts,
/// spacing and radii come from `Theme`; this file adds what only the ten-foot layout needs.
enum TVMetrics {
    static let topInset: CGFloat = 60
    static let gutter: CGFloat = 40
    static let gridRowSpacing: CGFloat = 50

    /// The width a grid divides into columns: the screen inside the 80pt safe margins on either side.
    static let gridWidth: CGFloat = 1760

    /// Room kept above a shelf's cards (between header and artwork) and below them (between the
    /// caption and the next header). The larger bottom gap keeps a header attached to its own shelf,
    /// and both leave room for a focused, enlarged card.
    static let shelfTopInset: CGFloat = 24
    static let shelfBottomInset: CGFloat = 64
    static let shelfVerticalInset: CGFloat = 40
    static let shelfHeaderHeight: CGFloat = 84
    static let sectionSpacing: CGFloat = 24

    /// Distance from the top of the screen to the first line of content on a pushed screen: the tab
    /// bar occupies 46...114pt, so this leaves a 36pt gap below it (`shelfVerticalInset` is 40, the
    /// same rhythm). Every pushed screen starts its first row at this y.
    static let tabBarClearance: CGFloat = 150

    static let imageOversample: CGFloat = 1.1

    /// Widths of centred text and form columns.
    enum Column {
        static let form: CGFloat = 1000
        static let wide: CGFloat = 1100
        static let message: CGFloat = 900
    }

    /// The focus lift of custom focusable surfaces and rows (cards use the system effect).
    enum Focus {
        static let scale: CGFloat = 1.04
        static let pressedScale: CGFloat = 0.98
        static let shadowRadius: CGFloat = 32
        static let shadowOffset = CGSize(width: 0, height: 20)
        static let shadowOpacity: Float = 0.4
    }

    /// SF Symbol point sizes that do not follow Dynamic Type.
    enum Symbol {
        static let row: CGFloat = 30
        static let accessory: CGFloat = 26
        static let tile: CGFloat = 44
        static let badge: CGFloat = 18
        static let state: CGFloat = 80
    }

    enum Dot {
        static let small: CGFloat = 16
        static let large: CGFloat = 24
    }

    enum Duration {
        static let focus: TimeInterval = 0.2
        static let fade: TimeInterval = 0.25
        static let heroText: TimeInterval = 0.25
        static let heroReturn: TimeInterval = 0.35
        static let backdropFade: TimeInterval = 0.35
        static let stageFade: TimeInterval = 0.6
        static let backdropDebounce: TimeInterval = 0.4
        static let skeletonPulse: TimeInterval = 1.2
    }

    enum Card {
        /// Posters, stills and tiles are as big as the viewer's Tile Size makes them.
        static var posterSize: CGSize { posterSize(at: .saved()) }
        static var landscapeSize: CGSize { landscapeSize(at: .saved()) }
        static var libraryTileSize: CGSize { landscapeSize }
        static var genreSize: CGSize {
            let scale = TileSize.saved().scale
            return CGSize(width: (340 * scale).rounded(), height: (190 * scale).rounded())
        }

        static func posterSize(at size: TileSize) -> CGSize {
            CGSize(width: size.posterWidth, height: (size.posterWidth * ArtworkAspect.poster).rounded())
        }

        static func landscapeSize(at size: TileSize) -> CGSize {
            CGSize(width: size.stillWidth, height: (size.stillWidth * 9 / 16).rounded(.down))
        }

        static let personDiameter: CGFloat = 200
        static let captionSpacing: CGFloat = 16
        static let captionLabelSpacing: CGFloat = 2
        static let cornerRadius: CGFloat = Theme.Radius.s
        static let watchedDimming: CGFloat = 0.55
        static let badgeInset: CGFloat = 14
        static let artCaptionSpacing: CGFloat = 8
        static let dotDiameter: CGFloat = 20
        static let checkDiameter: CGFloat = 40
    }

    enum Hero {
        static let height: CGFloat = 420
        static let textColumnWidth: CGFloat = Column.message
        static let synopsisLines = 3
        static let titleLines = 2
        static let blockSpacing: CGFloat = 14
        static let bottomClearance: CGFloat = 36

        /// Where a hero section starts: the backdrop runs under the tab bar, so the hero's text
        /// begins higher than `tabBarClearance`, which would push the first shelf down by 50pt.
        static let topClearance: CGFloat = 100
    }

    /// Home's picture and logo. The picture keeps its own 16:9, so nothing of it is cut away.
    enum Stage {
        static let pictureSize = CGSize(width: 1500, height: 844)
        static let logoBox = CGSize(width: 620, height: 170)
        /// The foot of the dark stage on a light page.
        static let cornerRadius: CGFloat = 44
    }

    enum Control {
        static let primaryHeight: CGFloat = 88
        static let chipHeight: CGFloat = 66
        static let horizontalInset: CGFloat = 40
        static let chipHorizontalInset: CGFloat = 32
        static let plainHeight: CGFloat = 56
        static let plainHorizontalInset: CGFloat = 20
    }

    enum Row {
        static let height: CGFloat = 84
        static let spacing: CGFloat = 6
        static let iconWell: CGFloat = 56
        static let horizontalInset: CGFloat = 28
        /// Kept over and under the text: what a row of the least height leaves a title with one line under it, so a second line
        /// makes the row taller instead of reaching the edges of its plate.
        static let verticalInset: CGFloat = 8

        /// How far a focused row grows past each side (`TVFocusLift.rowScale`), whatever its width.
        static let focusGrowth: CGFloat = 20

        /// Room left after a list's rows, so a focused row's growth stays inside the safe area.
        static let focusRoom: CGFloat = 24
    }

    enum Backdrop {
        static let topScrimHeight: CGFloat = 220
        static let maximumDimming: CGFloat = 0.82
        static let maximumPixelWidth = 1920
        static let maximumPosterPixelWidth = 720
    }

    /// Pixel width to request for an image shown `points` wide, with a margin for the focus enlargement.
    static func pixelWidth(forPoints points: CGFloat, scale: CGFloat) -> Int {
        Int((points * max(scale, 1) * imageOversample).rounded(.up))
    }
}
