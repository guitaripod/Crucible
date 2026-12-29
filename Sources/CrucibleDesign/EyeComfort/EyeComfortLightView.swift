import CrucibleCore
import MidgarCore
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Eye Comfort's light over one window: a layer above everything in it, video and presented screens included, that
/// multiplies what is under it by the light's colour. It is hidden while there is no light, so it costs nothing then. A
/// heavier light spreads over the one before it from the last thing touched (the focused item on Apple TV) as a radial
/// gradient the render server moves by itself, and a lighter one lets it draw back there; a press on the way turns it
/// around where it is, and a slider turns the light into its new colour in place.
@MainActor
package final class EyeComfortLightView: UIView {
    package override class var layerClass: AnyClass { CAGradientLayer.self }

    private var gradient: CAGradientLayer { layer as! CAGradientLayer }
    /// The light inside the gradient's edge and the one outside it; the edge heads out or in, and what it heads for is the light
    /// that is on.
    private var inner = EyeComfort.Light.none
    private var outer = EyeComfort.Light.none
    private var spreadsOut = false
    private var origin: CGPoint?
    private var moves = 0
    private weak var touches: TouchPlaceRecognizer?
    private var watch: EyeComfortWatch?

    /// Keeps `window` in the light Preferences ask for, from now on.
    package static func install(in window: UIWindow) {
        guard !window.subviews.contains(where: { $0 is EyeComfortLightView }) else { return }
        let light = EyeComfortLightView(frame: window.bounds)
        let touches = TouchPlaceRecognizer()
        window.addGestureRecognizer(touches)
        light.touches = touches
        window.addSubview(light)
        light.follow()
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        gradient.type = .radial
        gradient.compositingFilter = "multiplyBlendMode"
        gradient.zPosition = 100_000
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func follow() {
        watch = EyeComfortWatch { [weak self] in self?.show(EyeComfort.light, change: EyeComfort.lastChange, animated: true) }
        show(EyeComfort.light, change: .switched, animated: false)
    }

    package override func layoutSubviews() {
        super.layoutSubviews()
        aim()
    }

    /// Points the gradient from the light's origin to the farthest corner, plus the soft edge that has to pass it.
    private func aim() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let from = origin ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let reach = hypot(max(from.x, bounds.width - from.x), max(from.y, bounds.height - from.y))
        let start = CGPoint(x: from.x / bounds.width, y: from.y / bounds.height)
        gradient.startPoint = start
        gradient.endPoint = CGPoint(x: start.x + reach / bounds.width, y: start.y + reach / bounds.height)
    }

    private var current: EyeComfort.Light { spreadsOut ? inner : outer }

    private func show(_ light: EyeComfort.Light, change: EyeComfort.Change, animated: Bool) {
        guard light != current else { return }
        let isMoving = gradient.animation(forKey: Self.key) != nil
        let from = isMoving ? gradient.presentation() ?? gradient : gradient
        var start = (colors: from.colors, locations: from.locations)
        let spreads = change == .switched && !UIAccessibility.isReduceMotionEnabled && animated

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if isMoving, spreads, light == (spreadsOut ? outer : inner) {
            spreadsOut.toggle()
        } else if isMoving || !spreads {
            if spreadsOut { inner = light } else { outer = light }
        } else {
            origin = touches?.recentPlace(in: self) ?? focusedPlace
            aim()
            let last = current
            spreadsOut = light.strength < last.strength
            (inner, outer) = spreadsOut ? (light, last) : (last, light)
            start = (Self.colors(inner, outer), Self.locations(at: spreadsOut ? 0 : 1))
        }
        isHidden = false
        gradient.colors = Self.colors(inner, outer)
        gradient.locations = Self.locations(at: spreadsOut ? 1 : 0)
        moves += 1
        let move = moves
        if animated, window != nil {
            CATransaction.setCompletionBlock { [weak self] in
                MainActor.assumeIsolated { self?.settle(move) }
            }
            gradient.add(Self.move(from: start, to: (gradient.colors, gradient.locations), duration: change.duration), forKey: Self.key)
        } else {
            gradient.removeAnimation(forKey: Self.key)
            settle(move)
        }
        CATransaction.commit()
    }

    /// The light's last move ended: one that went out leaves nothing over the window.
    private func settle(_ move: Int) {
        guard move == moves else { return }
        isHidden = current == .none
    }

    /// Where Apple TV's focus is, which is what was pressed there.
    private var focusedPlace: CGPoint? {
        guard let window, let item = UIFocusSystem.focusSystem(for: window)?.focusedItem as? UIView, item.window === window else { return nil }
        return item.convert(CGPoint(x: item.bounds.midX, y: item.bounds.midY), to: self)
    }

    private static let key = "eyeComfort"

    /// The gradient's stops with the inner light's edge `progress` of the way out: 0 has it nowhere, 1 has the edge past the last corner.
    private static func locations(at progress: Double) -> [NSNumber] {
        let front = progress * (1 + EyeComfort.sweepEdge)
        return [NSNumber(value: front - EyeComfort.sweepEdge), NSNumber(value: front)]
    }

    private static func colors(_ inner: EyeComfort.Light, _ outer: EyeComfort.Light) -> [Any] {
        [inner, outer].map { UIColor(red: $0.red, green: $0.green, blue: $0.blue, alpha: 1).cgColor }
    }

    private static func move(
        from: (colors: [Any]?, locations: [NSNumber]?),
        to: (colors: [Any]?, locations: [NSNumber]?),
        duration: TimeInterval
    ) -> CAAnimation {
        let colors = CABasicAnimation(keyPath: "colors")
        colors.fromValue = from.colors
        colors.toValue = to.colors
        let locations = CABasicAnimation(keyPath: "locations")
        locations.fromValue = from.locations
        locations.toValue = to.locations
        let group = CAAnimationGroup()
        group.animations = [colors, locations]
        group.duration = duration
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        group.preferredFrameRateRange = MidgarFrameRate.motion.range()
        return group
    }
}

/// Remembers where the window was last touched and leaves the touch to everything else: it fails as soon as it has looked.
private final class TouchPlaceRecognizer: UIGestureRecognizer {
    private var place: (point: CGPoint, at: TimeInterval)?
    /// A touch older than this is not what switched the light: a key or a shortcut was.
    private static let freshness: TimeInterval = 2

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if let touch = touches.first { place = (touch.location(in: view), ProcessInfo.processInfo.systemUptime) }
        state = .failed
    }

    func recentPlace(in target: UIView) -> CGPoint? {
        guard let place, ProcessInfo.processInfo.systemUptime - place.at < Self.freshness else { return nil }
        return target.convert(place.point, from: view)
    }
}
