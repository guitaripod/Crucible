import Foundation

/// The master meter's display model: the ballistics that carry one measurement of the sound into the next, the peak each
/// channel last reached, and the dB scale they are drawn on. It is pure and windowless, so the whole instrument — its
/// scale, attack, fall and holds — behaves the same without a renderer and is tested on its own.
public struct MasterMeter: Sendable {
    /// One channel's ballistics: what the bar shows, what it is heading for, and the peak it last reached.
    public struct Channel: Sendable, Equatable {
        /// The level the bar shows, in dBFS.
        public var level: Float = MasterMeter.floor
        /// The demand the orange hairline shows, in dBFS: the bus before Volume Boost's limiter.
        public var demand: Float = MasterMeter.floor
        /// The peak-hold marker, in dBFS.
        public var peak: Float = MasterMeter.floor
        /// Seconds since the marker last rose.
        public var held: Float = 0
        /// The newest reported level, in dBFS.
        public var target: Float = MasterMeter.floor
        /// The newest reported demand, in dBFS.
        public var demandTarget: Float = MasterMeter.floor
    }

    /// The quietest level the scale shows. Anything below is silence, `-inf` and NaN included, so one bad sample cannot
    /// poison a bar.
    public static let floor: Float = -60
    /// The level Volume Boost's limiter holds the peaks at: where the bar's orange demand begins.
    public static let ceiling: Float = -1
    /// Digital full scale, past which samples have nowhere to go in the sound output and are flattened: the bar turns red
    /// above it, which Volume Boost's limiter keeps out of reach and a file whose own samples pass it does not.
    public static let clip: Float = 0
    /// The loudest demand the scale shows: the boost's own ceiling, so a source peaking at full scale with the volume at
    /// 300 % still has a place on the scale and the orange tip is never clipped by the scale itself.
    public static let scaleTop: Float = Float(20 * log10(VideoPlayer.boostGain(volume: VideoPlayer.boostCeiling)))

    /// Well inside one frame at 60 fps: a transient lands in the frame after it is reported, but a single sample cannot
    /// snap the bar, which is what makes the movement read as liquid rather than as steps.
    private static let attack: Float = 0.012
    /// A constant slide of 0.33 dB a frame at 60 fps, fast enough for a pause to read at once and slow enough not to step.
    private static let fall: Float = 20
    /// A pause empties the meter in three quarters of a second, so it stops with the sound instead of trailing it.
    private static let pauseFall: Float = 80
    /// Long enough to read a transient after the bar has passed it, short enough never to claim a level the sound lacks.
    private static let hold: Float = 1.5
    /// Half the bar's rate, so the widening gap between marker and bar is what says "that was a peak".
    private static let peakFall: Float = 10
    /// A chain that has said nothing for this long has stopped, and the bars must not stay frozen at a stale level.
    private static let staleAfter: Float = 0.5

    /// The channels as the chain last reported them, in its own order.
    public private(set) var channels: [Channel] = []
    /// Whether the chain has reported since the meter was cleared, which tells an opening chain from measured silence.
    public private(set) var hasReported = false
    /// Playback is paused, so the bars empty rather than hold at a level the frozen picture no longer has.
    public var isPaused = true

    private var sinceReport: Float = 0

    public init() {}

    /// Takes the latest report from the chain and moves every bar by `dt` seconds, returning whether the meter wants another
    /// frame: true while the chain reports and playback runs, and until the bars and peaks have landed after a pause or a
    /// stalled feed. A nil report is a chain that has stopped measuring, never a reason to leave the bars frozen.
    public mutating func advance(dt: Float, levels: AudioLevels?) -> Bool {
        let step = min(max(dt, 0), 0.1)
        if let levels {
            report(levels)
        } else if hasReported {
            sinceReport += step
        }
        let stalled = hasReported && sinceReport > Self.staleAfter
        let emptying = isPaused || stalled
        let rate = emptying ? Self.pauseFall : Self.fall
        var moving = false
        for index in channels.indices {
            var channel = channels[index]
            let target = emptying ? Self.floor : channel.target
            let demand = emptying ? Self.floor : channel.demandTarget
            moving = Self.approach(&channel.level, toward: target, step: step, fall: rate) || moving
            moving = Self.approach(&channel.demand, toward: demand, step: step, fall: rate) || moving
            moving = Self.agePeak(&channel, step: step, emptying: emptying) || moving
            channels[index] = channel
        }
        return (!isPaused && hasReported && !stalled) || moving
    }

    /// Forgets everything, for a chain that can no longer report: a bitstream to a receiver, a closed player.
    public mutating func clear() {
        channels = []
        hasReported = false
        sinceReport = 0
    }

    /// Where a level sits across the meter: 0 at the floor and 1 at the top of the scale. One uniform dB slope means a
    /// constant change in level is a constant movement of the bar, so the gap to the ceiling reads against the gap to full
    /// scale. A non-finite level saturates instead of poisoning the arithmetic: silence at the bottom, an infinite report at
    /// the top.
    public static func fraction(_ decibels: Float) -> Float {
        guard decibels.isFinite else { return decibels > 0 ? 1 : 0 }
        return min(max((decibels - floor) / (scaleTop - floor), 0), 1)
    }

    /// Every bar and every marker at the floor: the meter has nothing to show but its scale.
    public var isSilent: Bool {
        channels.allSatisfy { $0.level <= Self.floor && $0.peak <= Self.floor }
    }

    /// Folds a report into the channels, keeping the values of channels that exist on both sides of a track change so the
    /// bars carry over instead of popping. A report is what tells an empty chain from an opening one.
    private mutating func report(_ levels: AudioLevels) {
        if channels.count != levels.peaks.count {
            let previous = channels
            channels = (0..<levels.peaks.count).map { index in
                index < previous.count ? previous[index] : Channel()
            }
        }
        for index in channels.indices {
            let level = Self.sanitised(levels.peaks[index])
            channels[index].target = level
            channels[index].demandTarget = index < levels.demand.count ? Self.sanitised(levels.demand[index]) : level
            if !isPaused, level > channels[index].peak {
                channels[index].peak = level
                channels[index].held = 0
            }
        }
        hasReported = true
        sinceReport = 0
    }

    /// A non-finite report (mpv's `-inf` for digital silence) is silence, never a poisoned bar; `+inf` saturates at the top.
    private static func sanitised(_ decibels: Float) -> Float {
        guard decibels.isFinite else { return decibels > 0 ? scaleTop : floor }
        return max(decibels, floor)
    }

    /// Moves one value toward its target: the short attack in dB for a rise, and a linear dB fall that stops on the target
    /// instead of falling through it. Both are dt based, so the meter behaves the same at any refresh rate.
    private static func approach(_ value: inout Float, toward target: Float, step: Float, fall: Float) -> Bool {
        let before = value
        if target > value {
            value += (target - value) * (1 - Float(exp(-Double(step) / Double(attack))))
        } else {
            value = max(target, value - fall * step)
        }
        return value != before
    }

    /// Ages the hold marker: it follows the bar up, waits while held, then falls at half the bar's rate and never below it,
    /// so the widening gap reads as the peak the sound reached.
    private static func agePeak(_ channel: inout Channel, step: Float, emptying: Bool) -> Bool {
        let before = channel.peak
        if emptying {
            channel.peak = max(floor, channel.peak - pauseFall * step)
            channel.held = 0
        } else {
            channel.held += step
            if channel.held >= hold {
                channel.peak = max(floor, channel.peak - peakFall * step)
            }
        }
        channel.peak = max(channel.peak, channel.level)
        return channel.peak != before
    }
}
