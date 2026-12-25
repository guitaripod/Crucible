import CrucibleCore
import CrucibleDesign
import UIKit

/// Draws a small Apple TV screen to scale: a shelf of 16:9 stills over shelves of posters, as big and as many across as a tile
/// size makes them, running off the right and bottom edges the way the real shelves do. The pictures are the viewer's own; a
/// tile without one takes a colour.
@MainActor
struct TVTileSizePreview {
    private static let screen = CGSize(width: 1920, height: 1080)
    private static let margin: CGFloat = 80
    private static let firstHeader: CGFloat = 150
    private static let headerHeight: CGFloat = 28
    private static let headerGap: CGFloat = 34
    private static let captionGap: CGFloat = 20
    private static let captionHeight: CGFloat = 18
    private static let shelfGap: CGFloat = 60
    private static let cornerRadius: CGFloat = 44
    private static let ringWidth: CGFloat = 16

    let size: TileSize
    let isSelected: Bool
    let posters: [UIImage]
    let stills: [UIImage]

    /// The preview `width` points wide, its corners cut out so the focus effect takes its shape.
    func image(width: CGFloat, traits: UITraitCollection) -> UIImage {
        let scale = width / Self.screen.width
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(traits.displayScale, 1)
        format.opaque = false
        format.preferredRange = .standard
        var result = UIImage()
        traits.performAsCurrent {
            result = UIGraphicsImageRenderer(size: CGSize(width: width, height: Self.screen.height * scale), format: format).image { context in
                context.cgContext.scaleBy(x: scale, y: scale)
                draw(in: context.cgContext)
            }
        }
        return result
    }

    private func draw(in context: CGContext) {
        let bounds = CGRect(origin: .zero, size: Self.screen)
        context.saveGState()
        UIBezierPath(roundedRect: bounds, cornerRadius: Self.cornerRadius).addClip()
        Theme.Color.surfaceRaised.setFill()
        context.fill(bounds)
        drawTabBar()
        var y = Self.firstHeader
        y = drawShelf(at: y, header: 380, cards: TVMetrics.Card.landscapeSize(at: size), pictures: stills, tint: 2)
        y = drawShelf(at: y, header: 330, cards: TVMetrics.Card.posterSize(at: size), pictures: posters, tint: 5)
        if y < Self.screen.height {
            _ = drawShelf(at: y, header: 420, cards: TVMetrics.Card.posterSize(at: size), pictures: posters.reversed(), tint: 9)
        }
        context.restoreGState()
        drawRing(bounds)
    }

    private func drawTabBar() {
        Theme.Color.label.withAlphaComponent(0.12).setFill()
        UIBezierPath(roundedRect: CGRect(x: 610, y: 42, width: 700, height: 60), cornerRadius: 30).fill()
        Theme.Color.label.withAlphaComponent(0.55).setFill()
        UIBezierPath(roundedRect: CGRect(x: 618, y: 50, width: 150, height: 44), cornerRadius: 22).fill()
    }

    /// One shelf from its header down; returns where the next one starts.
    private func drawShelf(at top: CGFloat, header: CGFloat, cards: CGSize, pictures: [UIImage], tint: Int) -> CGFloat {
        Theme.Color.label.withAlphaComponent(0.8).setFill()
        UIBezierPath(roundedRect: CGRect(x: Self.margin, y: top, width: header, height: Self.headerHeight), cornerRadius: Self.headerHeight / 2).fill()
        let artTop = top + Self.headerHeight + Self.headerGap
        var x = Self.margin
        var index = 0
        while x < Self.screen.width {
            let frame = CGRect(x: x, y: artTop, width: cards.width, height: cards.height)
            drawCard(frame, picture: pictures.isEmpty ? nil : pictures[index % pictures.count], tint: index + tint)
            x += cards.width + TVMetrics.gutter
            index += 1
        }
        return artTop + cards.height + Self.captionGap + Self.captionHeight + Self.shelfGap
    }

    private func drawCard(_ frame: CGRect, picture: UIImage?, tint: Int) {
        let context = UIGraphicsGetCurrentContext()
        context?.saveGState()
        UIBezierPath(roundedRect: frame, cornerRadius: TVMetrics.Card.cornerRadius * 1.4).addClip()
        if let picture, picture.size.width > 0, picture.size.height > 0 {
            let zoom = max(frame.width / picture.size.width, frame.height / picture.size.height)
            let drawn = CGSize(width: picture.size.width * zoom, height: picture.size.height * zoom)
            picture.draw(in: CGRect(x: frame.midX - drawn.width / 2, y: frame.midY - drawn.height / 2, width: drawn.width, height: drawn.height))
        } else {
            TVTileImage.gradient(name: "tile \(tint)", size: CGSize(width: 260, height: 260 * frame.height / frame.width)).draw(in: frame.insetBy(dx: -8, dy: -8))
        }
        context?.restoreGState()
        Theme.Color.label.withAlphaComponent(0.35).setFill()
        let caption = CGRect(x: frame.minX, y: frame.maxY + Self.captionGap, width: frame.width * (tint.isMultiple(of: 2) ? 0.7 : 0.55), height: Self.captionHeight)
        UIBezierPath(roundedRect: caption, cornerRadius: Self.captionHeight / 2).fill()
    }

    /// An ember ring marks the size in use; the others have the hairline of a screen's edge.
    private func drawRing(_ bounds: CGRect) {
        let width = isSelected ? Self.ringWidth : 4
        let ring = UIBezierPath(roundedRect: bounds.insetBy(dx: width / 2, dy: width / 2), cornerRadius: Self.cornerRadius - width / 2)
        ring.lineWidth = width
        (isSelected ? Theme.Color.accent : Theme.Color.label.withAlphaComponent(0.18)).setStroke()
        ring.stroke()
    }
}
