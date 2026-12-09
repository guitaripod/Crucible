import Foundation
import Testing
@testable import Kiln

/// The desk slider's two ranges, away from any window: the sound's own level over the first half of the track and Volume
/// Boost's reach over the second, so the ordinary range keeps its travel however far the boost goes.
@Suite("Volume scale")
struct VolumeScaleTests {
    @Test func theSoundKeepsHalfTheTrackHoweverFarTheBoostGoes() {
        for ceiling in [200.0, 300.0, 500.0] {
            let scale = VolumeScale(ceiling: ceiling)
            #expect(abs(scale.fraction(of: 0)) < 0.0001, "\(ceiling)%: silence at the start")
            #expect(abs(scale.fraction(of: 100) - 0.5) < 0.0001, "\(ceiling)%: full scale at the middle")
            #expect(abs(scale.fraction(of: ceiling) - 1) < 0.0001, "\(ceiling)%: the ceiling at the end")
            #expect(abs(scale.fraction(of: 100 + (ceiling - 100) / 2) - 0.75) < 0.0001, "\(ceiling)%: half the boost at a quarter of the track")
        }
    }

    @Test func theBoostSharesWhatTheSoundLeaves() {
        let scale = VolumeScale(ceiling: 300)
        #expect(abs(scale.fraction(of: 150) - 0.625) < 0.0001)
        #expect(abs(scale.fraction(of: 200) - 0.75) < 0.0001)
        #expect(abs(scale.fraction(of: 250) - 0.875) < 0.0001)
        #expect(abs(scale.fraction(of: 400) - 1) < 0.0001, "past the ceiling is the end of the track")
        #expect(abs(scale.fraction(of: -20)) < 0.0001, "under silence is the start")
    }

    @Test func withoutTheBoostTheTrackIsOneRange() {
        let scale = VolumeScale(ceiling: 100)
        #expect(scale.unity == 1)
        #expect(abs(scale.fraction(of: 0)) < 0.0001)
        #expect(abs(scale.fraction(of: 40) - 0.4) < 0.0001)
        #expect(abs(scale.fraction(of: 100) - 1) < 0.0001)
        #expect(abs(scale.volume(at: 0.4) - 40) < 0.0001)
    }

    @Test func aPointOnTheTrackAsksForTheVolumeItPointsAt() {
        for ceiling in [100.0, 200.0, 300.0] {
            let scale = VolumeScale(ceiling: ceiling)
            for step in 0...100 {
                let place = Float(step) / 100
                let level = scale.volume(at: place)
                #expect(level >= 0 && level <= ceiling)
                #expect(abs(scale.fraction(of: level) - place) < 0.0002, "\(ceiling)% at \(place) landed on \(level)%")
            }
        }
    }

    @Test func aCeilingUnderFullScaleLeavesTheVolumeAlone() {
        let scale = VolumeScale(ceiling: 40)
        #expect(scale.ceiling == 100)
        #expect(scale.unity == 1)
    }
}
