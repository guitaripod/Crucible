#if canImport(ImageIO)
import CoreGraphics
import Foundation
import ImageIO

extension StillSheets {
    package static func decoded(_ sheet: Data) -> CGImage? {
        CGImageSourceCreateWithData(sheet as CFData, nil).flatMap {
            CGImageSourceCreateImageAtIndex($0, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }
    }

    /// The still at `place` of a decoded sheet, in memory of its own so that it does not keep the whole sheet.
    package func cut(_ place: Place, from sheet: CGImage) -> CGImage? {
        let size = CGSize(width: CGFloat(sheet.width) / CGFloat(columns), height: CGFloat(sheet.height) / CGFloat(rows(on: sheet)))
        let frame = CGRect(x: CGFloat(place.column) * size.width, y: CGFloat(place.row) * size.height, width: size.width, height: size.height)
        return sheet.cropping(to: frame).flatMap(Self.copy)
    }

    /// The last sheet of a title may be cut off below its last row.
    private func rows(on sheet: CGImage) -> Int {
        let height = CGFloat(sheet.width) / CGFloat(columns) * CGFloat(self.height) / CGFloat(width)
        return max(Int((CGFloat(sheet.height) / height).rounded()), 1)
    }

    private static func copy(_ image: CGImage) -> CGImage? {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context?.makeImage()
    }
}
#endif
