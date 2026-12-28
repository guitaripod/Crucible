import Foundation

/// Holds every sample at or under a ceiling by turning the sound down just before a peak arrives, all channels together, so
/// nothing clips and the picture of the sound does not lean. It hears `lookahead` samples ahead and so hands each sample out
/// that much later: 5 ms, a tenth of what an eye notices against a mouth.
///
/// Everything is allocated up front and nothing after, as it runs on the audio thread.
final class PeakLimiter {
    private static let lookaheadSeconds = 0.005
    private static let releaseSeconds = 0.15

    let lookahead: Int
    private let channels: Int
    private let release: Double
    private let delay: UnsafeMutablePointer<Float>
    private let smoothing: UnsafeMutablePointer<Double>
    private let windowGain: UnsafeMutablePointer<Double>
    private let windowIndex: UnsafeMutablePointer<Int>
    private var windowHead = 0
    private var windowCount = 0
    private var clock = 0
    private var position = 0
    private var envelope = 1.0
    private var smoothed = 0.0

    init(channels: Int, sampleRate: Double) {
        self.channels = channels
        lookahead = max(Int(sampleRate * Self.lookaheadSeconds), 1)
        release = 1 - exp(-1 / (sampleRate * Self.releaseSeconds))
        delay = .allocate(capacity: channels * lookahead)
        smoothing = .allocate(capacity: lookahead)
        windowGain = .allocate(capacity: lookahead + 1)
        windowIndex = .allocate(capacity: lookahead + 1)
        reset()
    }

    deinit {
        delay.deallocate()
        smoothing.deallocate()
        windowGain.deallocate()
        windowIndex.deallocate()
    }

    func reset() {
        delay.initialize(repeating: 0, count: channels * lookahead)
        smoothing.initialize(repeating: 1, count: lookahead)
        windowGain.initialize(repeating: 1, count: lookahead + 1)
        windowIndex.initialize(repeating: 0, count: lookahead + 1)
        windowHead = 0
        windowCount = 0
        clock = 0
        position = 0
        envelope = 1
        smoothed = Double(lookahead)
    }

    /// Takes one frame, already lifted, and returns the gain for the frame that leaves now. `peak` is the frame's loudest
    /// sample; the caller swaps its samples through `exchange` with that gain.
    func gain(peak: Double, ceiling: Double) -> Double {
        let needed = lowestNeeded(peak > ceiling ? ceiling / peak : 1)
        envelope = min(needed, envelope + (1 - envelope) * release)
        smoothed += envelope - smoothing[position]
        smoothing[position] = envelope
        return min(smoothed / Double(lookahead), 1)
    }

    /// Puts `sample` of `channel` in the delay and returns the one that leaves.
    func exchange(_ sample: Float, channel: Int) -> Float {
        let slot = position * channels + channel
        let leaving = delay[slot]
        delay[slot] = sample
        return leaving
    }

    func step() {
        clock += 1
        position += 1
        if position == lookahead { position = 0 }
    }

    /// The lowest gain any frame still in the delay or arriving now needs, from a queue kept in rising order.
    private func lowestNeeded(_ gain: Double) -> Double {
        let capacity = lookahead + 1
        if windowCount > 0, clock - windowIndex[windowHead] > lookahead {
            windowHead = (windowHead + 1) % capacity
            windowCount -= 1
        }
        while windowCount > 0, windowGain[(windowHead + windowCount - 1) % capacity] >= gain { windowCount -= 1 }
        let tail = (windowHead + windowCount) % capacity
        windowGain[tail] = gain
        windowIndex[tail] = clock
        windowCount += 1
        return windowGain[windowHead]
    }
}
