import Foundation

/// The level of the player's master audio bus as its meters measure it, each channel's values in dBFS: what a meter
/// draws, and with `demand` how far Volume Boost pushes the sound before its limiter holds the peaks back.
public struct AudioLevels: Equatable, Sendable {
    /// Each channel's loudest sample over the last block, where silence reads as negative infinity.
    public var peaks: [Float]
    /// Each channel's RMS over the last block.
    public var rms: [Float]
    /// Each channel's loudest sample ahead of Volume Boost's limiter, which passes 0 dBFS while the boost asks for more;
    /// empty while no boost runs.
    public var demand: [Float]

    public init(peaks: [Float], rms: [Float], demand: [Float] = []) {
        self.peaks = peaks
        self.rms = rms
        self.demand = demand
    }
}
