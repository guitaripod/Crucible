import CrucibleCore
import MidgarCore
import UIKit

extension TitleLight.Shade {
    package var color: UIColor { UIColor(red: red, green: green, blue: blue, alpha: 1) }

    /// `color` as this shade, in the given appearance.
    package init(_ color: UIColor, traits: UITraitCollection) {
        var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        color.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: nil)
        self.init(red: red, green: green, blue: blue)
    }
}

/// A page lit by a title (`TitleLight`), or the plain canvas when none lights it. The four corners are the four pixels of a
/// picture the GPU stretches over the page, so it costs a scroll nothing.
package final class TitleLightView: UIView {
    private let near = CALayer()
    private let far = CALayer()
    private var lights: (near: TitleLight?, far: TitleLight?) = (nil, nil)
    private var amount: CGFloat = 0
    /// Lights the page as a dark one whatever the appearance, for the ground under a picture.
    private let alwaysDark: Bool

    package init(alwaysDark: Bool = false) {
        self.alwaysDark = alwaysDark
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        for layer in [near, far] {
            layer.magnificationFilter = .linear
            layer.contentsRect = CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
            self.layer.addSublayer(layer)
        }
        far.opacity = 0
        redraw()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: TitleLightView, _: UITraitCollection) in view.redraw() }
    }

    @available(*, unavailable)
    package required init?(coder: NSCoder) { fatalError() }

    package override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        near.frame = bounds
        far.frame = bounds
        CATransaction.commit()
    }

    /// Turns the page to `light`, over `duration` seconds.
    package func show(_ light: TitleLight?, duration: TimeInterval) {
        guard light != lights.near || amount > 0 else { return }
        let previous = amount > 0.5 ? lights.far : lights.near
        lights = (light, previous)
        amount = 0
        redraw()
        guard duration > 0, window != nil else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = duration
        fade.preferredFrameRateRange = MidgarFrameRate.motion.range()
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        far.add(fade, forKey: "turn")
    }

    /// Lights the page part of the way from one title to the next, for a page turned by a finger.
    package func mix(_ near: TitleLight?, _ far: TitleLight?, _ amount: CGFloat) {
        self.far.removeAnimation(forKey: "turn")
        self.amount = amount
        if lights.near != near || lights.far != far {
            lights = (near, far)
            redraw()
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.far.opacity = Float(amount)
        CATransaction.commit()
    }

    private func redraw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        near.contents = picture(lights.near)
        far.contents = picture(lights.far)
        far.opacity = Float(amount)
        CATransaction.commit()
    }

    private func picture(_ light: TitleLight?) -> CGImage? {
        let dark = alwaysDark || traitCollection.userInterfaceStyle != .light
        let canvas = TitleLight.Shade(Theme.Color.canvas, traits: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        let wash = light?.wash(dark: dark) ?? .plain(canvas)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let bytes = [wash.topLeft, wash.topRight, wash.bottomLeft, wash.bottomRight].flatMap { shade in
            [shade.red, shade.green, shade.blue].map { UInt8((min(max($0, 0), 1) * 255).rounded()) } + [255]
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(
            width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
            shouldInterpolate: true, intent: .defaultIntent
        )
    }
}
