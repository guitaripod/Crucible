import Foundation

/// A Gaussian blur of pixels in memory, for text, shapes and pictures that are drawn out of focus: three box passes each way, whose
/// cost does not grow with the radius.
enum SoftBlur {
    /// `pixels` with `channels` bytes a pixel, blurred by `sigma` pixels; past its edges a picture goes on as its edge
    /// (`extendsEdges`) and a mask is empty.
    static func blurred(_ pixels: [UInt8], width: Int, height: Int, channels: Int, sigma: Double, extendsEdges: Bool) -> [UInt8] {
        guard sigma > 0.3, width > 0, height > 0 else { return pixels }
        var current = pixels.map(Float.init)
        var next = current
        for radius in boxRadii(sigma: sigma) where radius > 0 {
            for channel in 0..<channels {
                box(&current, into: &next, lines: height, length: width, lineStep: width * channels, step: channels, offset: channel, radius: radius,
                    extendsEdges: extendsEdges)
            }
            swap(&current, &next)
            for channel in 0..<channels {
                box(&current, into: &next, lines: width, length: height, lineStep: channels, step: width * channels, offset: channel, radius: radius,
                    extendsEdges: extendsEdges)
            }
            swap(&current, &next)
        }
        return current.map { UInt8(min(max($0.rounded(), 0), 255)) }
    }

    /// The room a blur of `sigma` pixels takes around what it blurs, on every side.
    static func margin(sigma: Double) -> Int { sigma > 0 ? Int((sigma * 2.6).rounded(.up)) : 0 }

    /// A mask of coverage blurred, on a canvas with `margin(sigma:)` around it for the blur to run out in.
    static func coverage(_ pixels: [UInt8], size: (width: Int, height: Int, stride: Int),
                         sigma: Double) -> ([UInt8], (width: Int, height: Int, stride: Int)) {
        let margin = margin(sigma: sigma)
        let width = (size.width + margin * 2 + 3) & ~3
        let height = size.height + margin * 2
        var canvas = [UInt8](repeating: 0, count: width * height)
        for row in 0..<size.height {
            let start = (row + margin) * width + margin
            canvas.replaceSubrange(start..<(start + size.width), with: pixels[(row * size.stride)..<(row * size.stride + size.width)])
        }
        return (blurred(canvas, width: width, height: height, channels: 1, sigma: sigma, extendsEdges: false), (width, height, width))
    }

    /// The half widths of the three boxes that together come closest to a Gaussian of `sigma`.
    private static func boxRadii(sigma: Double) -> [Int] {
        let ideal = (4 * sigma * sigma + 1).squareRoot()
        var lower = Int(ideal)
        if lower % 2 == 0 { lower -= 1 }
        let width = Double(lower)
        let small = Int(((12 * sigma * sigma - 3 * width * width - 12 * width - 9) / (-4 * width - 4)).rounded())
        return (0..<3).map { ($0 < small ? lower : lower + 2) / 2 }
    }

    /// One running average along every line.
    private static func box(_ source: inout [Float], into target: inout [Float], lines: Int, length: Int, lineStep: Int, step: Int, offset: Int,
                            radius: Int, extendsEdges: Bool) {
        let scale = 1 / Float(2 * radius + 1)
        source.withUnsafeBufferPointer { source in
            target.withUnsafeMutableBufferPointer { target in
                for line in 0..<lines {
                    let start = line * lineStep + offset
                    let first = extendsEdges ? source[start] : 0
                    let last = extendsEdges ? source[start + (length - 1) * step] : 0
                    var sum = first * Float(radius)
                    for index in 0...radius { sum += index < length ? source[start + index * step] : last }
                    for index in 0..<length {
                        target[start + index * step] = sum * scale
                        let entering = index + radius + 1
                        let leaving = index - radius
                        sum += entering < length ? source[start + entering * step] : last
                        sum -= leaving >= 0 ? source[start + leaving * step] : first
                    }
                }
            }
        }
    }
}

extension DecodedImage {
    /// The picture past recognition: its colours and light where they were and nothing else, small, since nothing sharp is
    /// left to lose when it is drawn large.
    func outOfFocus() -> DecodedImage {
        let step = max(width / 96, 1)
        let smallWidth = max(width / step, 1)
        let smallHeight = max(height / step, 1)
        var small = [UInt8](repeating: 0, count: smallWidth * smallHeight * 4)
        for y in 0..<smallHeight {
            for x in 0..<smallWidth {
                for channel in 0..<4 {
                    var sum = 0
                    for row in 0..<step {
                        for column in 0..<step { sum += Int(pixels[((y * step + row) * width + x * step + column) * 4 + channel]) }
                    }
                    small[(y * smallWidth + x) * 4 + channel] = UInt8(sum / (step * step))
                }
            }
        }
        let soft = SoftBlur.blurred(small, width: smallWidth, height: smallHeight, channels: 4, sigma: Double(smallWidth) / 14, extendsEdges: true)
        return DecodedImage(width: smallWidth, height: smallHeight, pixels: soft)
    }
}
