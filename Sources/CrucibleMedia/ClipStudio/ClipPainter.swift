import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import CrucibleCore
import Foundation

/// Words drawn on a clip, ready to be laid over its frames between two moments of the title.
struct ClipOverlay: @unchecked Sendable {
    let start: Double
    let end: Double
    let image: CIImage
}

/// Draws one frame of a clip from one frame of the title: cut to its shape, moved closer, graded, and written on. The preview, the
/// picture under a finger and the finished file all come from here.
struct ClipPainter: @unchecked Sendable {
    let layout: ClipLayout
    let recipe: ClipRecipe
    /// What the clip covers, which a slow zoom runs over.
    let range: ClosedRange<Double>
    let overlays: [ClipOverlay]
    /// The moment of the title the timeline being drawn begins at, and how many seconds of the title one of its own takes.
    let begins: Double
    let pace: Double

    private static let closest = 1.16

    /// No colour is managed on the way: a frame arrives and leaves as standard video, and costs nothing to convert.
    static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false, .name: "ClipPainter"])

    var size: CGSize { CGSize(width: layout.width, height: layout.height) }

    func picture(of frame: CIImage, at time: Double) -> CIImage {
        let moment = begins + time * pace
        let canvas = CGRect(origin: .zero, size: size)
        let cut = cut(frame)
        var picture = placed(cut, closeness: closeness(at: moment))
        if layout.hasBackdrop { picture = picture.composited(over: backdrop(of: cut, filling: canvas)) }
        picture = ClipGrade.apply(recipe.look, to: picture.cropped(to: canvas), canvas: canvas, moment: moment)
        for overlay in overlays where overlay.start <= moment && moment < overlay.end { picture = overlay.image.composited(over: picture) }
        return picture.cropped(to: canvas)
    }

    /// The part of the frame the clip shows, moved to the corner Core Image counts from.
    private func cut(_ frame: CIImage) -> CIImage {
        let crop = CGRect(x: layout.crop.x, y: frame.extent.height - layout.crop.y - layout.crop.height, width: layout.crop.width, height: layout.crop.height)
        return frame.cropped(to: crop).transformed(by: CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
    }

    private func placed(_ cut: CIImage, closeness: Double) -> CIImage {
        let place = CGRect(x: layout.place.x, y: size.height - layout.place.y - layout.place.height, width: layout.place.width, height: layout.place.height)
        let scale = CGAffineTransform(scaleX: place.width / layout.crop.width, y: place.height / layout.crop.height)
        let closer = CGAffineTransform(translationX: place.width / 2, y: place.height / 2).scaledBy(x: closeness, y: closeness)
            .translatedBy(x: -place.width / 2, y: -place.height / 2)
        return cut.clampedToExtent().transformed(by: scale.concatenating(closer), highQualityDownsample: scale.a < 0.7)
            .cropped(to: CGRect(origin: .zero, size: place.size))
            .transformed(by: CGAffineTransform(translationX: place.minX, y: place.minY))
    }

    /// How much closer than life the picture is `moment` seconds into the title, easing in and out.
    private func closeness(at moment: Double) -> Double {
        guard recipe.zooms, range.upperBound > range.lowerBound else { return 1 }
        let along = min(max((moment - range.lowerBound) / (range.upperBound - range.lowerBound), 0), 1)
        return 1 + (Self.closest - 1) * along * along * (3 - 2 * along)
    }

    /// The picture itself, filling the clip behind its sharp copy. It is blurred very small, where that is all but free.
    private func backdrop(of cut: CIImage, filling canvas: CGRect) -> CIImage {
        let small = 1.0 / 12
        let fill = max(canvas.width / cut.extent.width, canvas.height / cut.extent.height) * small
        let target = CGSize(width: canvas.width * small, height: canvas.height * small)
        let shrunk = cut.transformed(by: CGAffineTransform(scaleX: fill, y: fill), highQualityDownsample: true)
        let centred = shrunk.transformed(by: CGAffineTransform(
            translationX: (target.width - shrunk.extent.width) / 2 - shrunk.extent.minX, y: (target.height - shrunk.extent.height) / 2 - shrunk.extent.minY
        ))
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = centred.clampedToExtent()
        blur.radius = Float(target.width / 22)
        let dim = CIFilter.colorControls()
        dim.inputImage = blur.outputImage?.cropped(to: CGRect(origin: .zero, size: target).insetBy(dx: -2, dy: -2))
        dim.brightness = -0.14
        dim.saturation = 1.15
        dim.contrast = 0.9
        return (dim.outputImage ?? centred).transformed(by: CGAffineTransform(scaleX: 1 / small, y: 1 / small)).cropped(to: canvas)
    }
}

/// The looks a clip can be given. Each is a handful of Core Image's own filters, joined into one pass on the graphics chip.
enum ClipGrade {
    static func apply(_ look: ClipLook, to image: CIImage, canvas: CGRect, moment: Double) -> CIImage {
        switch look {
        case .original:
            return image
        case .vivid:
            let vibrance = CIFilter.vibrance()
            vibrance.inputImage = toned(image, saturation: 1.12, contrast: 1.1, brightness: 0.01)
            vibrance.amount = 0.55
            return vibrance.outputImage ?? image
        case .golden:
            let warm = balanced(image, red: 1.1, green: 1.0, blue: 0.8, lift: (0.025, 0.012, -0.005))
            return vignetted(toned(warm, saturation: 1.08, contrast: 1.04, brightness: 0.01), canvas: canvas, strength: 0.35)
        case .midnight:
            let cold = balanced(toned(image, saturation: 0.72, contrast: 1.06, brightness: -0.02), red: 0.74, green: 0.93, blue: 1.16, lift: (0, 0.008, 0.035))
            return vignetted(cold, canvas: canvas, strength: 0.6)
        case .noir:
            let grey = toned(image, saturation: 0, contrast: 1.2, brightness: 0.02)
            return grained(vignetted(grey, canvas: canvas, strength: 0.75), canvas: canvas, moment: moment, strength: 0.16)
        case .film:
            return grained(vignetted(faded(image), canvas: canvas, strength: 0.7), canvas: canvas, moment: moment, strength: 0.22)
        case .tape:
            return taped(image, canvas: canvas, moment: moment)
        }
    }

    private static func toned(_ image: CIImage, saturation: Float, contrast: Float, brightness: Float) -> CIImage {
        let filter = CIFilter.colorControls()
        filter.inputImage = image
        filter.saturation = saturation
        filter.contrast = contrast
        filter.brightness = brightness
        return filter.outputImage ?? image
    }

    private static func balanced(_ image: CIImage, red: CGFloat, green: CGFloat, blue: CGFloat, lift: (CGFloat, CGFloat, CGFloat) = (0, 0, 0)) -> CIImage {
        let filter = CIFilter.colorMatrix()
        filter.inputImage = image
        filter.rVector = CIVector(x: red, y: 0, z: 0, w: 0)
        filter.gVector = CIVector(x: 0, y: green, z: 0, w: 0)
        filter.bVector = CIVector(x: 0, y: 0, z: blue, w: 0)
        filter.biasVector = CIVector(x: lift.0, y: lift.1, z: lift.2, w: 0)
        return filter.outputImage ?? image
    }

    private static func vignetted(_ image: CIImage, canvas: CGRect, strength: Float) -> CIImage {
        let filter = CIFilter.vignetteEffect()
        filter.inputImage = image
        filter.center = CGPoint(x: canvas.midX, y: canvas.midY)
        filter.radius = Float(hypot(canvas.width, canvas.height) * 0.52)
        filter.intensity = strength
        filter.falloff = 0.55
        return filter.outputImage ?? image
    }

    /// Prints left in the sun: black turns to brown, white to cream.
    private static func faded(_ image: CIImage) -> CIImage {
        let curve = CIFilter.toneCurve()
        curve.inputImage = toned(image, saturation: 0.62, contrast: 1.02, brightness: 0)
        curve.point0 = CGPoint(x: 0, y: 0.07)
        curve.point1 = CGPoint(x: 0.25, y: 0.25)
        curve.point2 = CGPoint(x: 0.5, y: 0.53)
        curve.point3 = CGPoint(x: 0.75, y: 0.77)
        curve.point4 = CGPoint(x: 1, y: 0.94)
        return balanced(curve.outputImage ?? image, red: 1.05, green: 0.99, blue: 0.84, lift: (0.02, 0.008, 0))
    }

    /// Specks that are somewhere else on every frame, as large for a small picture as for a large one.
    private static func grained(_ image: CIImage, canvas: CGRect, moment: Double, strength: CGFloat) -> CIImage {
        guard let noise = CIFilter.randomGenerator().outputImage else { return image }
        let frame = Int((moment * 24).rounded())
        let speck = max(min(canvas.width, canvas.height) / 620, 1)
        let moved = noise.transformed(by: CGAffineTransform(scaleX: speck, y: speck).translatedBy(x: -CGFloat(frame * 137 % 1800), y: -CGFloat(frame * 251 % 1800)))
        let grey = CIFilter.colorMatrix()
        grey.inputImage = moved
        grey.rVector = CIVector(x: 1, y: 0, z: 0, w: 0)
        grey.gVector = CIVector(x: 1, y: 0, z: 0, w: 0)
        grey.bVector = CIVector(x: 1, y: 0, z: 0, w: 0)
        grey.aVector = CIVector(x: 0, y: 0, z: 0, w: 0)
        grey.biasVector = CIVector(x: 0, y: 0, z: 0, w: 1)
        let light = CIFilter.softLightBlendMode()
        light.inputImage = grey.outputImage?.cropped(to: canvas)
        light.backgroundImage = image
        let mix = CIFilter.dissolveTransition()
        mix.inputImage = image
        mix.targetImage = light.outputImage
        mix.time = Float(strength)
        return mix.outputImage ?? image
    }

    /// A tape played once too often: colours that slip sideways off their edges, soft detail, lines across the screen and a band of
    /// noise that wanders up it.
    private static func taped(_ image: CIImage, canvas: CGRect, moment: Double) -> CIImage {
        let unit = canvas.width / 480
        let wobble = CGFloat(sin(moment * 7.3) + sin(moment * 17.1) * 0.5) * unit * 0.35
        let soft = CIFilter.motionBlur()
        soft.inputImage = image.clampedToExtent()
        soft.radius = Float(unit * 0.9)
        soft.angle = 0
        let base = toned((soft.outputImage ?? image).cropped(to: canvas), saturation: 1.3, contrast: 0.94, brightness: 0.025)
        let red = channel(base, x: 1, y: 0, z: 0).clampedToExtent().transformed(by: CGAffineTransform(translationX: unit * 1.5 + wobble, y: 0))
        let green = channel(base, x: 0, y: 1, z: 0)
        let blue = channel(base, x: 0, y: 0, z: 1).clampedToExtent().transformed(by: CGAffineTransform(translationX: -unit * 1.5 + wobble, y: 0))
        let whole = joined(joined(red, green), blue).cropped(to: canvas)
        let lines = CIFilter.stripesGenerator()
        lines.color0 = CIColor(red: 1, green: 1, blue: 1)
        lines.color1 = CIColor(red: 0.84, green: 0.84, blue: 0.88)
        lines.width = Float(max(canvas.height / 480, 1))
        lines.sharpness = 0.6
        let across = lines.outputImage?.transformed(by: CGAffineTransform(rotationAngle: .pi / 2)).cropped(to: canvas)
        let multiply = CIFilter.multiplyCompositing()
        multiply.inputImage = across
        multiply.backgroundImage = whole
        let noisy = grained(multiply.outputImage ?? whole, canvas: canvas, moment: moment, strength: 0.14)
        return banded(noisy, canvas: canvas, moment: moment, unit: unit)
    }

    private static func banded(_ image: CIImage, canvas: CGRect, moment: Double, unit: CGFloat) -> CIImage {
        let height = canvas.height * 0.045
        let along = CGFloat((moment / 5.5).truncatingRemainder(dividingBy: 1))
        let band = CGRect(x: 0, y: along * (canvas.height + height * 2) - height, width: canvas.width, height: height).intersection(canvas)
        guard !band.isEmpty else { return image }
        let torn = image.clampedToExtent().transformed(by: CGAffineTransform(translationX: unit * 7, y: 0)).cropped(to: band)
        return toned(torn, saturation: 0.4, contrast: 1, brightness: 0.09).cropped(to: band).composited(over: image)
    }

    private static func channel(_ image: CIImage, x: CGFloat, y: CGFloat, z: CGFloat) -> CIImage {
        balanced(image, red: x, green: y, blue: z)
    }

    /// Puts two images of different colours together: the brighter of each colour wins, and neither covers the other.
    private static func joined(_ image: CIImage, _ other: CIImage) -> CIImage {
        let filter = CIFilter.maximumCompositing()
        filter.inputImage = image
        filter.backgroundImage = other
        return filter.outputImage ?? image
    }
}
