import CrucibleDesign
import UIKit

/// Where the picture and what is beside it go in a window of any shape: the picture on top of a tall window, to the side of a
/// wide one, and on its own side of a crease where the window has one.
struct AfterwordLayout: Equatable {
    /// The picture's own shape, at its real proportions.
    var picture: CGRect
    /// The comments, with their bar and the next episode under them.
    var panel: CGRect
    /// Room under a wide window's picture for the rating and the numbers, which then leave the panel to the comments.
    var overview: CGRect?
    /// The picture sits beside the panel rather than above it.
    var isWide: Bool

    private static let widePanel: ClosedRange<CGFloat> = 330...480
    private static let widePanelShare: CGFloat = 0.4
    /// How tall the picture may grow over the panel, so a square film still leaves most of the window to read in.
    private static let tallPictureShare: CGFloat = 0.42
    private static let leastOverviewHeight: CGFloat = 300

    init(bounds: CGRect, safe: UIEdgeInsets, aspect: CGFloat, crease: CGRect?) {
        let margin = Theme.Space.m
        if let crease, crease.width >= crease.height, crease.midY > bounds.height * 0.25, crease.midY < bounds.height * 0.75 {
            let top = CGRect(x: 0, y: safe.top, width: bounds.width, height: max(crease.minY - safe.top, 0))
            picture = Self.fit(aspect, in: top)
            panel = CGRect(x: 0, y: crease.maxY, width: bounds.width, height: bounds.height - crease.maxY)
            isWide = false
            return
        }
        guard bounds.width > bounds.height else {
            let height = min(bounds.width / aspect, bounds.height * Self.tallPictureShare)
            let strip = CGRect(x: 0, y: safe.top, width: bounds.width, height: height)
            picture = Self.fit(aspect, in: strip)
            panel = CGRect(x: 0, y: strip.maxY, width: bounds.width, height: bounds.height - strip.maxY)
            isWide = false
            return
        }
        isWide = true
        let split: CGFloat
        if let crease, crease.height > crease.width, crease.midX > bounds.width * 0.25, crease.midX < bounds.width * 0.75 {
            split = crease.midX
        } else {
            split = bounds.width - safe.right - min(max(bounds.width * Self.widePanelShare, Self.widePanel.lowerBound), Self.widePanel.upperBound)
        }
        panel = CGRect(x: split, y: 0, width: bounds.width - split, height: bounds.height)
        let leading = max(safe.left, margin)
        let column = CGRect(x: leading, y: max(safe.top, margin), width: split - leading - margin, height: 0)
        let height = column.width / aspect
        let bottom = bounds.height - max(safe.bottom, margin)
        let left = bottom - column.minY - height - margin
        if left >= Self.leastOverviewHeight {
            picture = CGRect(x: column.minX, y: column.minY, width: column.width, height: height)
            overview = CGRect(x: column.minX, y: picture.maxY, width: column.width, height: bounds.height - picture.maxY)
        } else {
            picture = Self.fit(aspect, in: CGRect(x: column.minX, y: column.minY, width: column.width, height: bottom - column.minY))
        }
    }

    /// The largest rectangle of `aspect` in the middle of `box`.
    static func fit(_ aspect: CGFloat, in box: CGRect) -> CGRect {
        guard box.width > 0, box.height > 0, aspect > 0 else { return box }
        let width = min(box.width, box.height * aspect)
        let height = width / aspect
        return CGRect(x: box.midX - width / 2, y: box.midY - height / 2, width: width, height: height)
    }
}
