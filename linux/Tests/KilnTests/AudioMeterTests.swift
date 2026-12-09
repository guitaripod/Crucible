import Foundation
import Testing
@testable import Kiln

/// The master meter's instrument behaviour away from any window: the dB scale the desk draws, the ballistics that carry a
/// report into the next few frames, and the peak it holds after the sound has gone.
@Suite("Master meter")
struct AudioMeterTests {
    private let frame: Float = 1 / 60

    private func levels(_ peaks: [Float], demand: [Float] = []) -> AudioLevels {
        AudioLevels(peaks: peaks, rms: peaks, demand: demand)
    }

    /// The scale is one uniform dB slope from the floor to the top of the boost's reach, with full scale sitting where the
    /// red begins and the limiter's ceiling just short of it.
    @Test func theScaleIsOneUniformSlopeFromSilenceToTheBoostsTop() {
        let span = Double(MasterMeter.scaleTop - MasterMeter.floor)
        for decibels in stride(from: Float(-60), through: 20, by: 4) {
            let expected = Float((Double(decibels) - Double(MasterMeter.floor)) / span)
            #expect(abs(MasterMeter.fraction(decibels) - expected) < 0.0001, "\(decibels) dBFS")
        }
        #expect(MasterMeter.fraction(MasterMeter.floor) == 0)
        #expect(abs(Double(MasterMeter.fraction(MasterMeter.clip)) - 60 / span) < 0.0001, "full scale sits where the red begins")
        #expect(MasterMeter.fraction(MasterMeter.ceiling) < MasterMeter.fraction(MasterMeter.clip), "the limiter holds the bar short of the red")
        #expect(MasterMeter.fraction(MasterMeter.scaleTop) == 1)
        #expect(abs(Double(MasterMeter.scaleTop) - 20 * log10(VideoPlayer.boostGain(volume: VideoPlayer.boostCeiling))) < 0.01,
                "the top of the scale is the boost's own ceiling, so its demand never runs off the bar")
        #expect(MasterMeter.fraction(40) == 1)
        #expect(MasterMeter.fraction(-200) == 0)
        #expect(MasterMeter.fraction(-.infinity) == 0)
        #expect(MasterMeter.fraction(.infinity) == 1)
        #expect(MasterMeter.fraction(.nan) == 0)
    }

    /// The 12 ms attack is inside a single frame, so a report lifts the bar towards it over a few frames and never past it.
    @Test func aReportRisesInsideOneSecondWithoutOvershooting() {
        var meter = MasterMeter()
        meter.isPaused = false
        meter.advance(dt: frame, levels: levels([-6]))
        #expect(meter.channels[0].level > MasterMeter.floor && meter.channels[0].level < -6.0001, "one frame does not jump to the report")
        for _ in 0..<59 {
            meter.advance(dt: frame, levels: levels([-6]))
            #expect(meter.channels[0].level <= -6 + 0.0001)
        }
        #expect(abs(meter.channels[0].level + 6) < 0.05)
    }

    /// Silence drops 20 dB a second: a constant slide that is 1 dB over three frames and reaches the floor from full scale
    /// in exactly the three seconds the scale promises.
    @Test func silenceFallsAtTwentyDecibelsASecond() {
        var meter = MasterMeter()
        meter.isPaused = false
        for _ in 0..<180 { meter.advance(dt: frame, levels: levels([-6])) }
        let start = meter.channels[0].level
        #expect(abs(start + 6) < 0.05)
        for _ in 0..<3 { meter.advance(dt: frame, levels: levels([-60])) }
        #expect(abs(meter.channels[0].level - (start - 1)) < 0.1)
        for _ in 0..<180 { meter.advance(dt: frame, levels: levels([-60])) }
        #expect(meter.channels[0].level == MasterMeter.floor)
    }

    /// A transient marks the peak in the frame it is reported, holds for a second and a half, then falls at half the bar's
    /// rate so the widening gap shows what the sound reached.
    @Test func aTransientHoldsItsPeakThenFalls() {
        var meter = MasterMeter()
        meter.isPaused = false
        meter.advance(dt: frame, levels: levels([-3]))
        #expect(abs(meter.channels[0].peak + 3) < 0.001)
        for _ in 0..<84 { meter.advance(dt: frame, levels: levels([-60])) }
        #expect(abs(meter.channels[0].peak + 3) < 0.001, "the marker holds for 1.5 s")
        for _ in 0..<36 { meter.advance(dt: frame, levels: levels([-60])) }
        #expect(meter.channels[0].peak < -3.5, "the marker has begun to fall")
        #expect(meter.channels[0].peak > -10, "the marker falls at 10 dB a second")
        #expect(meter.channels[0].peak >= meter.channels[0].level, "the marker never sits below the bar")
    }

    /// A pause empties the bars at 80 dB a second, so the meter stops with the frozen picture in three quarters of a second
    /// and the view is told it may settle.
    @Test func aPauseEmptiesTheMeterInThreeQuartersOfASecond() {
        var meter = MasterMeter()
        meter.isPaused = false
        for _ in 0..<180 { meter.advance(dt: frame, levels: levels([0])) }
        meter.isPaused = true
        var moving = true
        for _ in 0..<48 { moving = meter.advance(dt: frame, levels: nil) }
        #expect(meter.channels[0].level == MasterMeter.floor)
        #expect(!moving)
    }

    /// Every channel is measured on its own: a wide track keeps the channels that existed before it and starts the new ones
    /// at the floor, with no reset and no pop.
    @Test func aWiderTrackKeepsTheChannelsThatWereAlreadyThere() {
        var meter = MasterMeter()
        meter.isPaused = false
        for _ in 0..<180 { meter.advance(dt: frame, levels: levels([-20, -30])) }
        let left = meter.channels[0].level
        let right = meter.channels[1].level
        meter.advance(dt: 0, levels: levels([-20, -30, -20, -20, -20, -20]))
        #expect(meter.channels.count == 6)
        #expect(abs(meter.channels[0].level - left) < 0.0001)
        #expect(abs(meter.channels[1].level - right) < 0.0001)
        #expect(meter.channels[2].level == MasterMeter.floor)
    }

    /// A chain that names no channels carries none, which the view reads as nothing to draw rather than a stuck bar.
    @Test func aChainThatNamesNoChannelsCarriesNone() {
        var meter = MasterMeter()
        meter.isPaused = false
        meter.advance(dt: frame, levels: levels([-20]))
        #expect(meter.channels.count == 1)
        meter.advance(dt: frame, levels: levels([-20, -20, -20, -20, -20, -20]))
        #expect(meter.channels.count == 6)
        meter.advance(dt: frame, levels: levels([]))
        #expect(meter.channels.isEmpty)
    }

    /// A chain measuring nothing is silence, and a non-finite report is silence too, so one bad sample cannot leave a
    /// poisoned bar on screen.
    @Test func anEmptyOrNonFiniteReportIsSilenceRatherThanABadBar() {
        var meter = MasterMeter()
        meter.isPaused = false
        meter.advance(dt: frame, levels: levels([-.infinity, .nan]))
        #expect(meter.channels.allSatisfy { $0.level == MasterMeter.floor })
        #expect(meter.channels.allSatisfy { $0.peak == MasterMeter.floor })
        #expect(meter.isSilent)
    }

    /// The demand is the level while no boost runs, so turning the boost off leaves the orange with nothing to say and the
    /// hairline settles exactly on the bar again.
    @Test func theDemandFollowsTheOutputAgainOnceTheBoostGoesOff() {
        var meter = MasterMeter()
        meter.isPaused = false
        for _ in 0..<180 { meter.advance(dt: frame, levels: levels([-1], demand: [6])) }
        #expect(meter.channels[0].demand > 5)
        #expect(meter.channels[0].level <= MasterMeter.ceiling)
        for _ in 0..<90 { meter.advance(dt: frame, levels: levels([-1])) }
        #expect(abs(meter.channels[0].demand - meter.channels[0].level) < 0.001)
    }

    /// A feed that stops reporting is a chain that has stopped: after half a second the bars leave their target and empty at
    /// the paused rate, and the view is told when there is nothing left to draw.
    @Test func aFeedThatStopsEmptiesTheBarsRatherThanFreezingThem() {
        var meter = MasterMeter()
        meter.isPaused = false
        for _ in 0..<180 { meter.advance(dt: frame, levels: levels([-6])) }
        var moving = true
        for _ in 0..<15 { moving = meter.advance(dt: frame, levels: nil) }
        #expect(abs(meter.channels[0].level + 6) < 0.01, "the first quarter second is a grace period")
        #expect(moving, "and the feed is not yet treated as stopped")
        for _ in 0..<25 { moving = meter.advance(dt: frame, levels: nil) }
        #expect(meter.channels[0].level < -15, "the bars have left the stale target")
        for _ in 0..<120 { moving = meter.advance(dt: frame, levels: nil) }
        #expect(meter.channels[0].level == MasterMeter.floor)
        #expect(!moving)
    }

    /// 120 steps at 120 Hz and 60 at 60 Hz are the same second of sound, so they must land within a tenth of a decibel of
    /// each other in both the attack and the fall.
    @Test func theBallisticsDoNotDependOnTheFrameRate() {
        var fast = MasterMeter()
        var slow = MasterMeter()
        fast.isPaused = false
        slow.isPaused = false
        for _ in 0..<120 { fast.advance(dt: 1 / 120, levels: levels([-6])) }
        for _ in 0..<60 { slow.advance(dt: 1 / 60, levels: levels([-6])) }
        #expect(abs(fast.channels[0].level - slow.channels[0].level) < 0.1)
        for _ in 0..<120 { fast.advance(dt: 1 / 120, levels: levels([-60])) }
        for _ in 0..<60 { slow.advance(dt: 1 / 60, levels: levels([-60])) }
        #expect(abs(fast.channels[0].level - slow.channels[0].level) < 0.1)
    }

    /// A playing meter never settles while its feed reports, which is what keeps the window drawing at the display's rate;
    /// once a pause has emptied it, it asks for nothing more.
    @Test func aLiveFeedAsksForEveryFrameUntilItSettlesAfterAPause() {
        var meter = MasterMeter()
        meter.isPaused = false
        var playing = true
        for _ in 0..<60 { playing = meter.advance(dt: frame, levels: levels([-12])) }
        #expect(playing)
        meter.isPaused = true
        var settling = true
        for _ in 0..<120 { settling = meter.advance(dt: frame, levels: nil) }
        #expect(!settling)
    }
}
