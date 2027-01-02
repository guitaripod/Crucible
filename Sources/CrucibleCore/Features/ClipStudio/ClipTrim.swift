import Foundation

/// The stretch of a title a clip is cut from while the viewer moves its ends, always inside what is loaded (`bounds`) and never
/// shorter or longer than a clip may be. Every place is in seconds into the title.
package struct ClipTrim: Equatable, Sendable {
    /// What a move ran into, which the handle under the finger answers with a tap.
    package enum Stop: Equatable, Sendable {
        case edge
        case shortest
        case longest
    }

    package static let shortest = 1.0
    package static let longest = 60.0
    /// How much of what was just watched a fresh clip takes.
    package static let usual = 15.0

    package private(set) var start: Double
    package private(set) var end: Double
    package private(set) var bounds: ClosedRange<Double>

    package var length: Double { end - start }
    package var range: ClosedRange<Double> { start...end }

    /// The clip a pause at `moment` starts with: what was on screen just before it, or what follows when the title has hardly begun.
    package init(pausedAt moment: Double, in bounds: ClosedRange<Double>) {
        self.bounds = bounds
        let stop = min(max(moment, bounds.lowerBound), bounds.upperBound)
        start = max(bounds.lowerBound, stop - Self.usual)
        end = stop
        if length < Self.usual { end = min(bounds.upperBound, start + Self.usual) }
        if length < Self.usual { start = max(bounds.lowerBound, end - Self.usual) }
    }

    @discardableResult
    package mutating func moveStart(to place: Double) -> Stop? {
        let lowest = max(bounds.lowerBound, end - Self.longest)
        let highest = max(end - Self.shortest, lowest)
        start = min(max(place, lowest), highest)
        if place > highest { return .shortest }
        if place < lowest { return lowest > bounds.lowerBound ? .longest : .edge }
        return nil
    }

    @discardableResult
    package mutating func moveEnd(to place: Double) -> Stop? {
        let highest = min(bounds.upperBound, start + Self.longest)
        let lowest = min(start + Self.shortest, highest)
        end = min(max(place, lowest), highest)
        if place < lowest { return .shortest }
        if place > highest { return highest < bounds.upperBound ? .longest : .edge }
        return nil
    }

    /// Slides the whole clip so it begins at `place`, its length kept.
    @discardableResult
    package mutating func slide(to place: Double) -> Stop? {
        let length = length
        let highest = max(bounds.upperBound - length, bounds.lowerBound)
        start = min(max(place, bounds.lowerBound), highest)
        end = min(start + length, bounds.upperBound)
        return place < bounds.lowerBound || place > highest ? .edge : nil
    }

    /// Takes up what is loaded now, keeping the clip where it was as far as that reaches.
    package mutating func reach(_ newBounds: ClosedRange<Double>) {
        bounds = newBounds
        let length = min(length, newBounds.upperBound - newBounds.lowerBound)
        start = min(max(start, newBounds.lowerBound), newBounds.upperBound - length)
        end = start + length
    }
}

/// The stretch of a title that is loaded to cut a clip from.
package enum ClipWindow {
    package enum Direction: Sendable {
        case earlier
        case later
    }

    package static let before = 45.0
    package static let after = 15.0
    /// How far one step to another part of the title goes, which leaves some of the stretch before in view.
    package static let step = 40.0

    /// Around a pause at `moment`: mostly what was just watched, since that is what someone stops to keep. A title whose length
    /// nobody knows (`duration` zero) is taken to go on.
    package static func around(_ moment: Double, duration: Double) -> ClosedRange<Double> {
        placed(at: moment - before, duration: duration)
    }

    package static func moved(_ window: ClosedRange<Double>, _ direction: Direction, duration: Double) -> ClosedRange<Double> {
        placed(at: window.lowerBound + (direction == .earlier ? -step : step), duration: duration)
    }

    package static func canMove(_ window: ClosedRange<Double>, _ direction: Direction, duration: Double) -> Bool {
        let next = moved(window, direction, duration: duration)
        return abs(next.lowerBound - window.lowerBound) >= 1
    }

    private static func placed(at start: Double, duration: Double) -> ClosedRange<Double> {
        let length = before + after
        let end = duration > 0 ? duration : .infinity
        let lower = max(min(start, end - length), 0)
        return lower...max(min(lower + length, end), lower)
    }
}
