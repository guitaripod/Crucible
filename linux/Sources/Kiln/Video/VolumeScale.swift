import Foundation

/// Where a volume sits on the desk's slider, whose track carries two ranges rather than one: the first half is the 0 to
/// 100% a sound plays at its own level, the second the boost above it. A boost that reached 300% on a single range would
/// squeeze the levels a title is normally watched at into a third of the row, so the ordinary range keeps half of it
/// however far the boost goes, and the boost's own reach is what the other half divides.
public struct VolumeScale: Equatable, Sendable {
    /// The loudest volume the track offers, in percent: 100 plays a sound at its own level, and what it may reach past
    /// that is Volume Boost's ceiling.
    public var ceiling: Double

    public init(ceiling: Double) {
        self.ceiling = max(ceiling, 100)
    }

    /// Where 100% sits along the track: the middle while the boost reaches past it, the end when it does not.
    public var unity: Float { ceiling > 100 ? 0.5 : 1 }

    /// Where `level` sits along the track, from 0 at its start to 1 at its end.
    public func fraction(of level: Double) -> Float {
        let value = min(max(level, 0), ceiling)
        guard value > 100 else { return Float(value / 100 * Double(unity)) }
        return Float(Double(unity) + (value - 100) / (ceiling - 100) * (1 - Double(unity)))
    }

    /// The volume a point along the track asks for, the inverse of `fraction(of:)`, so a press or a drag lands on the
    /// level it points at.
    public func volume(at fraction: Float) -> Double {
        let place = Double(min(max(fraction, 0), 1))
        guard place > Double(unity) else { return place / Double(unity) * 100 }
        return 100 + (place - Double(unity)) / (1 - Double(unity)) * (ceiling - 100)
    }
}
