import Foundation

/// Where Picture First puts the hairline and the time: in the black around the picture whenever there is black to put them
/// in, and on the picture's foot only when the picture fills the room. A phone held upright has a band of black under the
/// picture, so nothing ever crosses the picture there; a phone held flat with a film narrower than its screen has bars at its
/// sides, which take the times; a picture that fills the room gets a hairline at its foot and the time just above it.
package enum QuietReadout {
    /// A rectangle in points, y down.
    package struct Box: Equatable, Sendable {
        package var x: Double
        package var y: Double
        package var width: Double
        package var height: Double

        package init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }

        package var maxX: Double { x + width }
        package var maxY: Double { y + height }
    }

    package enum Spot: Equatable, Sendable {
        /// In the black under the picture: the hairline at `line`, the time beneath it.
        case under(line: Double)
        /// On the picture's foot at `line`, the times in the bars either side, each `bar` points wide.
        case beside(line: Double, bar: Double)
        /// On the picture's foot at `line`, the time just above it.
        case over(line: Double)

        package var line: Double {
            switch self {
            case .under(let line), .beside(let line, _), .over(let line): return line
            }
        }
    }

    /// How much room the readout takes around its hairline, measured in the type it is drawn in: `beneath`, how far the
    /// time hangs under the line (the gap and the time's height); `aside`, how wide a bar beside the picture has to be for
    /// the title's longest time to fit with its margins.
    package struct Reach: Equatable, Sendable {
        package var beneath: Double
        package var aside: Double

        package init(beneath: Double, aside: Double) {
            self.beneath = beneath
            self.aside = aside
        }
    }

    /// How far above the bottom of what can be seen a hairline on the picture sits.
    package static let lift = 14.0
    /// How far under the picture's edge a hairline in the black sits.
    package static let drop = 12.0

    /// The spot for a `picture` letterboxed in `room`, whose bottom `bottomInset` points are kept clear (a home indicator, a
    /// screen's overscan), for a readout that takes `reach` around its line: the black under the picture only when the whole
    /// time fits there, the bars beside it only when they hold the longest time.
    package static func spot(room: Box, picture: Box, bottomInset: Double, reach: Reach) -> Spot {
        let floor = room.maxY - max(bottomInset, 0)
        if floor - picture.maxY >= drop + reach.beneath {
            return .under(line: picture.maxY + drop)
        }
        let line = min(picture.maxY, floor) - lift
        let sides = min(picture.x - room.x, room.maxX - picture.maxX)
        if sides >= reach.aside {
            return .beside(line: line, bar: sides)
        }
        return .over(line: line)
    }
}

/// Turns a stick or a touch going round in circles into travel through the title, the way a jog wheel on an editing deck
/// does: clockwise is ahead, a slow turn moves finely (a few seconds a turn) and a quick one coarsely (a minute and a half a
/// turn). Only a stick held out near its edge turns the wheel, so a stick at rest, a nudge or a flick through the middle
/// moves nothing.
package struct JogDial: Sendable {
    /// How far from the middle (0 to 1) the stick has to be held before its angle counts.
    package static let reach = 0.55
    /// The most of a turn one reading may make; more is a flick across the middle, not a turn.
    package static let longestStep = 0.3
    /// Seconds of the title a turn moves at a crawl and at speed.
    package static let fineTurn = 5.0
    package static let coarseTurn = 90.0
    /// Turns a second below which the wheel moves at its finest, and above which at its coarsest.
    package static let slowTurns = 0.6
    package static let fastTurns = 3.0

    private var lastAngle: Double?
    /// How fast the wheel turns, in turns a second, smoothed.
    package private(set) var speed: Double = 0

    package init() {}

    /// Whether the stick is held out far enough to be turning the wheel.
    package var isEngaged: Bool { lastAngle != nil }

    /// A reading of the stick, `x` and `y` from -1 to 1 with y down, `seconds` after the one before. Returns the turns made
    /// since the reading before, clockwise positive.
    package mutating func turns(x: Double, y: Double, over seconds: Double) -> Double {
        guard (x * x + y * y).squareRoot() >= Self.reach else {
            lastAngle = nil
            speed = 0
            return 0
        }
        let angle = atan2(y, x)
        defer { lastAngle = angle }
        guard let lastAngle else { return 0 }
        var delta = angle - lastAngle
        if delta > .pi { delta -= 2 * .pi }
        if delta < -.pi { delta += 2 * .pi }
        let turned = delta / (2 * .pi)
        guard abs(turned) <= Self.longestStep else { return 0 }
        let elapsed = seconds > 0 ? seconds : 1.0 / 60
        speed += (abs(turned) / elapsed - speed) * 0.3
        return turned
    }

    /// The seconds of the title `turns` move at the wheel's speed now.
    package func seconds(for turns: Double) -> Double {
        let eased = min(max((speed - Self.slowTurns) / (Self.fastTurns - Self.slowTurns), 0), 1)
        let smooth = eased * eased * (3 - 2 * eased)
        return turns * (Self.fineTurn + (Self.coarseTurn - Self.fineTurn) * smooth)
    }
}
