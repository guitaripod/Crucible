import Foundation

/// What a light multiplies linear red, green and blue by.
public struct LightColor: Equatable, Sendable {
    public var red: Float
    public var green: Float
    public var blue: Float

    public init(red: Float, green: Float, blue: Float) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public static let white = LightColor(red: 1, green: 1, blue: 1)

    fileprivate var strength: Float { red + green + blue }
}

/// A coloured light over a window's finished picture, video included: every pixel is multiplied by its colour as the window
/// presents, so black stays black. A heavier light spreads from a point over the one before it, a lighter one lets it draw
/// back to that point, and a change on the way turns it around where it is.
struct ScreenLight {
    /// The light as the swapchain applies it, in pixels of the presented picture.
    struct Shine: Equatable {
        var inner: LightColor
        var outer: LightColor
        var x: Float
        var y: Float
        var reach: Float
        /// How far the inner light's edge has come, from 0 (nowhere) past 1 (the farthest corner) by the edge's own width.
        var front: Float
        var edge: Float
    }

    /// One of the two lights: its colour, moving from an old one to a new one.
    private struct Lamp {
        var from = LightColor.white
        var to = LightColor.white
        var mix = Animated(1)

        var color: LightColor {
            let t = mix.value
            guard t < 1 else { return to }
            return LightColor(red: from.red + (to.red - from.red) * t, green: from.green + (to.green - from.green) * t, blue: from.blue + (to.blue - from.blue) * t)
        }

        init(_ color: LightColor = .white) {
            from = color
            to = color
        }

        mutating func turn(to color: LightColor, animation: Animation?) {
            from = self.color
            to = color
            mix = Animated(animation == nil ? 1 : 0)
            mix.set(1, animation: animation)
        }
    }

    /// How wide the soft edge between the two lights is, as a part of the way to the farthest corner.
    static let edge: Float = 0.35

    private var inner = Lamp()
    private var outer = Lamp()
    private var spread = Animated(0)
    private var spreadsOut = false
    private var origin = Point(x: 0, y: 0)

    var isAnimating: Bool { spread.isAnimating || inner.mix.isAnimating || outer.mix.isAnimating }

    /// Shines `color` over everything, and says whether that changes anything.
    mutating func set(_ color: LightColor, from point: Point, spreads: Bool, animation: Animation?) -> Bool {
        let current = spreadsOut ? inner : outer
        guard color != current.to else { return false }
        guard animation != nil else {
            outer = Lamp(color)
            spread = Animated(0)
            spreadsOut = false
            return true
        }
        if !spreads {
            recolour(color, animation: animation)
        } else if spread.isAnimating {
            let left = spreadsOut ? outer : inner
            if left.to == color {
                spreadsOut.toggle()
                spread.set(spreadsOut ? 1 : 0, animation: animation)
            } else {
                recolour(color, animation: animation)
            }
        } else {
            origin = point
            spreadsOut = color.strength < current.to.strength
            inner = spreadsOut ? Lamp(color) : current
            outer = spreadsOut ? current : Lamp(color)
            spread = Animated(spreadsOut ? 0 : 1)
            spread.set(spreadsOut ? 1 : 0, animation: animation)
        }
        return true
    }

    /// Turns the light everything is heading for into `color`, wherever the edge stands.
    private mutating func recolour(_ color: LightColor, animation: Animation?) {
        if spreadsOut { inner.turn(to: color, animation: animation) } else { outer.turn(to: color, animation: animation) }
    }

    mutating func advance(_ dt: Float) {
        spread.advance(dt)
        inner.mix.advance(dt)
        outer.mix.advance(dt)
    }

    /// The light over a picture of `size` points at `scale`; nil while it is plain white, so nothing is multiplied.
    func shine(size: Size, scale: Float, edge: Float) -> Shine? {
        let current = spreadsOut ? inner : outer
        guard isAnimating || current.color != .white else { return nil }
        let across = max(origin.x, size.width - origin.x)
        let down = max(origin.y, size.height - origin.y)
        let reach = max((across * across + down * down).squareRoot(), 1)
        return Shine(inner: inner.color, outer: outer.color, x: origin.x * scale, y: origin.y * scale, reach: reach * scale,
                     front: spread.value * (1 + edge), edge: edge)
    }
}
