import Foundation

/// Lifts a quietly mixed title past full volume as it plays: measures how loud it is (`LoudnessWindows`), decides the lift
/// (`LoudnessRide`) and holds the peaks (`PeakLimiter`). Runs in place on the audio thread, one buffer after another, with
/// nothing allocated or locked there; it belongs to one stream of sound and is never shared.
package final class SoundLifter {
    /// -1.5 dBFS while a lift runs, room for what a converter or a Bluetooth codec adds between samples.
    private static let liftedCeiling = 0.8414
    /// The lift, in dB, from which the ceiling is all the way down; a title that needs none keeps its own peaks.
    private static let ceilingSettlesAt = 3.0

    private let channels: Int
    private let blockFrames: Int
    private let limiter: PeakLimiter
    private let filters: UnsafeMutablePointer<KWeighting>
    private var windows = LoudnessWindows()
    private var ride: LoudnessRide
    private var blockEnergy = 0.0
    private var blockPosition = 0
    private var amplitude: Double
    private var amplitudeStep = 0.0
    private var ceiling: Double
    /// How far the player had already turned the sound down before it came here, from 0 to 1. The title is measured as if it had
    /// not, or a sleep timer's fade would be taken for a quiet title and lifted back up.
    package var playerVolume: Float = 1
    /// The player's volume under which a block says nothing about the title any more.
    private static let faintestVolume: Float = 0.0005

    package init(channels: Int, sampleRate: Double, target: LoudnessTarget, learned: LoudnessRide.Learned? = nil) {
        self.channels = channels
        blockFrames = max(Int(sampleRate * LoudnessWindows.blockSeconds), 1)
        limiter = PeakLimiter(channels: channels, sampleRate: sampleRate)
        filters = .allocate(capacity: channels)
        filters.initialize(repeating: KWeighting(sampleRate: sampleRate), count: channels)
        ride = LoudnessRide(target: target, learned: learned)
        amplitude = Self.amplitude(decibels: ride.gain)
        ceiling = Self.ceiling(lift: ride.gain)
    }

    deinit {
        filters.deinitialize(count: channels)
        filters.deallocate()
    }

    /// The lift now, in dB.
    package var gain: Double { ride.gain }
    package var learned: LoudnessRide.Learned? { ride.learned }
    /// How many frames later than it came in a sample leaves.
    package var latency: Int { limiter.lookahead }

    /// Forgets the sound still on its way through, after a seek, and keeps what was learned about the title.
    package func restart() {
        limiter.reset()
        windows.reset()
        for channel in 0..<channels { filters[channel].reset() }
        blockEnergy = 0
        blockPosition = 0
        amplitude = Self.amplitude(decibels: ride.gain)
        amplitudeStep = 0
    }

    /// Lifts `frames` frames in place. `samples` holds a pointer to each channel's first sample, and `stride` how far apart a
    /// channel's samples are: 1 where each channel has a buffer of its own.
    package func process(_ samples: UnsafePointer<UnsafeMutablePointer<Float>>, stride: Int, frames: Int) {
        for frame in 0..<frames {
            let at = frame * stride
            var peak: Float = 0
            for channel in 0..<channels {
                let heard = samples[channel][at]
                let sample = heard.isFinite ? heard : 0
                let weighted = filters[channel].run(Double(sample))
                blockEnergy += weighted * weighted
                let lifted = sample * Float(amplitude)
                peak = max(peak, abs(lifted))
                samples[channel][at] = limiter.exchange(lifted, channel: channel)
            }
            let held = Float(limiter.gain(peak: Double(peak), ceiling: ceiling))
            for channel in 0..<channels { samples[channel][at] *= held }
            limiter.step()
            amplitude += amplitudeStep
            blockPosition += 1
            if blockPosition == blockFrames { finishBlock() }
        }
    }

    /// Ends a block: the lift decided from it is reached over the next one, so it never steps.
    private func finishBlock() {
        let volume = Double(playerVolume)
        let isHeard = playerVolume >= Self.faintestVolume
        windows.add(energy: isHeard ? blockEnergy / Double(blockFrames) / (volume * volume) : 0)
        blockEnergy = 0
        blockPosition = 0
        amplitude = Self.amplitude(decibels: ride.gain)
        let next = ride.advance(momentary: windows.momentary, shortTerm: windows.shortTerm)
        amplitudeStep = (Self.amplitude(decibels: next) - amplitude) / Double(blockFrames)
        ceiling = Self.ceiling(lift: next)
    }

    private static func amplitude(decibels: Double) -> Double { pow(10, decibels / 20) }

    private static func ceiling(lift: Double) -> Double {
        1 - (1 - liftedCeiling) * min(max(lift / ceilingSettlesAt, 0), 1)
    }
}
