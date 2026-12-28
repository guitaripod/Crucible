import Foundation

/// How a title's logo is drawn wherever it stands in for the title's name.
package enum TitleLogo {
    /// The pixels a server is asked to fit a logo into, enough for the biggest one on a television.
    package static let pixelWidth = 1000
    package static let pixelHeight = 500

    /// The size of a logo whose width is `aspect` times its height, in a box: wide lettering and a tall emblem get about the
    /// same area, so one title does not shout over the next.
    package static func size(aspect: Double, boxWidth: Double, boxHeight: Double) -> (width: Double, height: Double) {
        guard aspect > 0, boxWidth > 0, boxHeight > 0 else { return (0, 0) }
        let even = (boxWidth * boxHeight * 0.42 * aspect).squareRoot()
        let width = min(even, boxWidth, boxHeight * aspect)
        return (width, width / aspect)
    }

    /// What a logo is made of, read once from its pixels.
    package struct Ink: Equatable, Sendable {
        /// The part of the picture that holds anything, in pixels; servers pass on the empty margins artists leave.
        package let x: Int
        package let y: Int
        package let width: Int
        package let height: Int
        /// How bright the ink is on average, 0 to 1.
        package let luminance: Double

        package enum Tint: Sendable { case light, dark }

        /// The one colour to draw the logo in when its own would be lost on the page: black lettering on a dark page, white on a
        /// light one. Nil keeps its colours.
        package func tint(onDark: Bool) -> Tint? {
            if onDark { return luminance < 0.09 ? .light : nil }
            return luminance > 0.45 ? .dark : nil
        }

        /// Reads `pixels`, four bytes each (red, green, blue, alpha); nil for a picture with nothing on it.
        package init?(pixels: UnsafeRawBufferPointer, width: Int, height: Int, bytesPerRow: Int, premultiplied: Bool = true) {
            guard width > 0, height > 0, pixels.count >= bytesPerRow * (height - 1) + width * 4 else { return nil }
            var left = width, right = -1, top = height, bottom = -1
            var total = 0.0
            var weight = 0.0
            for row in 0..<height {
                for column in 0..<width {
                    let at = row * bytesPerRow + column * 4
                    let alpha = pixels[at + 3]
                    guard alpha > 12 else { continue }
                    left = min(left, column)
                    right = max(right, column)
                    top = min(top, row)
                    bottom = max(bottom, row)
                    guard (row + column) % 3 == 0 else { continue }
                    let share = Double(alpha) / 255
                    let full = premultiplied ? Double(alpha) : 255
                    let shade = TitleLight.Shade(
                        red: min(Double(pixels[at]) / full, 1),
                        green: min(Double(pixels[at + 1]) / full, 1),
                        blue: min(Double(pixels[at + 2]) / full, 1)
                    )
                    total += shade.luminance * share
                    weight += share
                }
            }
            guard right >= left, bottom >= top, weight > 0 else { return nil }
            x = left
            y = top
            self.width = right - left + 1
            self.height = bottom - top + 1
            luminance = total / weight
        }
    }
}
