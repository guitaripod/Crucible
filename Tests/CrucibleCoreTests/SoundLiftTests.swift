import Foundation
import Testing
@testable import CrucibleCore

@Suite("Boost Quiet Sound")
struct SoundLiftTests {
    private static let rate = 48_000.0

    /// Plays `sound` through a lifter in buffers of an uneven size, as the system hands them over, and gives back what leaves.
    private func play(_ sound: [[Float]], through lifter: SoundLifter, buffer: Int = 1_111) -> [[Float]] {
        var output = sound
        let frames = sound[0].count
        var bases = output.indices.map { channel in output[channel].withUnsafeMutableBufferPointer { $0.baseAddress! } }
        var at = 0
        while at < frames {
            let count = min(buffer, frames - at)
            var pointers = bases.map { $0 + at }
            lifter.process(&pointers, stride: 1, frames: count)
            at += count
        }
        bases.removeAll()
        return output
    }

    private func tone(_ decibels: Double, seconds: Double, frequency: Double = 997) -> [Float] {
        let amplitude = pow(10, decibels / 20)
        return (0..<Int(seconds * Self.rate)).map { Float(amplitude * sin(2 * .pi * frequency * Double($0) / Self.rate)) }
    }

    private func loudness(_ sound: [[Float]], from start: Double, to end: Double) -> Double {
        var energy = 0.0
        let range = Int(start * Self.rate)..<Int(end * Self.rate)
        for channel in sound {
            var filter = KWeighting(sampleRate: Self.rate)
            for (index, sample) in channel.prefix(range.upperBound).enumerated() {
                let weighted = filter.run(Double(sample))
                if index >= range.lowerBound { energy += weighted * weighted }
            }
        }
        return LoudnessWindows.lufs(energy: energy / Double(range.count))
    }

    private func lifter(_ target: LoudnessTarget = .personal, channels: Int = 2, learned: LoudnessRide.Learned? = nil) -> SoundLifter {
        SoundLifter(channels: channels, sampleRate: Self.rate, target: target, learned: learned)
    }

    @Test func theMeterReadsTheStandardsReferenceTone() {
        #expect(abs(loudness([tone(0, seconds: 2)], from: 1, to: 2) - -3.01) < 0.1)
        #expect(abs(loudness([tone(-23, seconds: 2), tone(-23, seconds: 2)], from: 1, to: 2) - -23) < 0.1)
    }

    @Test(arguments: [-32.0, -27, -23, -18])
    func aQuietTitleReachesTheTarget(level: Double) {
        let quiet = tone(level, seconds: 20)
        let heard = play([quiet, quiet], through: lifter())
        #expect(abs(loudness(heard, from: 14, to: 20) - max(-14, level)) < 1, "from \(level)")
    }

    @Test func aRoomIsBroughtLessFarThanHeadphones() {
        let quiet = tone(-30, seconds: 20)
        #expect(abs(loudness(play([quiet, quiet], through: lifter(.room)), from: 14, to: 20) - -20) < 1)
    }

    @Test func aLoudTitleLeavesAsItCame() {
        let loud = tone(-9, seconds: 6)
        let lifter = lifter()
        let heard = play([loud, loud], through: lifter)
        #expect(lifter.gain == 0)
        #expect(Array(heard[0].dropFirst(lifter.latency)) == Array(loud.dropLast(lifter.latency)))
    }

    /// Clicks, square waves and jumps from near silence to full scale, with the lift at its most.
    @Test func nothingEverPassesTheCeiling() {
        var random = SystemRandomNumberGenerator()
        var sound = [Float](repeating: 0, count: Int(Self.rate) * 12)
        for index in sound.indices {
            let second = index / Int(Self.rate)
            let noise = Float.random(in: -1...1, using: &random)
            sound[index] = second % 3 == 2 ? (index / 97 % 2 == 0 ? 1 : -1) : noise * 0.01
            if index % 7_001 == 0 { sound[index] = 1 }
        }
        let lifter = lifter(learned: .init(level: -40, gain: 18))
        let heard = play([sound, sound.map { -$0 }], through: lifter)
        let peak = heard.joined().map(abs).max() ?? 0
        #expect(peak <= 1)
        let whileLifted = heard[0].prefix(Int(Self.rate)).map(abs).max() ?? 0
        #expect(whileLifted <= 0.8415)
        #expect(whileLifted > 0.8)
    }

    /// The sleep timer turns the player down over its last seconds; the lift must not answer it.
    @Test func aFadeIsNotTakenForAQuietTitle() {
        let lifter = lifter()
        _ = play([tone(-27, seconds: 15), tone(-27, seconds: 15)], through: lifter)
        let before = lifter.gain
        for step in stride(from: 19, through: 0, by: -1) {
            let volume = Float(step) / 20
            lifter.playerVolume = volume
            let faded = tone(-27, seconds: 0.5).map { $0 * volume }
            _ = play([faded, faded], through: lifter)
        }
        #expect(abs(lifter.gain - before) < 1.5)
    }

    @Test func aBrokenSampleDoesNotSpoilTheRest() {
        var sound = tone(-27, seconds: 10)
        sound[5_000] = .nan
        sound[6_000] = .infinity
        let heard = play([sound, sound], through: lifter())
        #expect(heard.joined().allSatisfy { $0.isFinite })
        #expect(loudness(heard, from: 8, to: 10) > -16)
    }

    @Test func aLoudLogoDoesNotDecideForTheQuietFilmBehindIt() {
        var ride = LoudnessRide(target: .personal)
        for _ in 0..<150 { ride.advance(momentary: -12, shortTerm: -12) }
        #expect(ride.gain == 0)
        for _ in 0..<600 { ride.advance(momentary: -28, shortTerm: -28) }
        #expect(ride.gain > 12)
    }

    @Test func quietScenesKeepTheTitlesLiftAndLoudOnesGiveItUp() {
        var ride = LoudnessRide(target: .personal)
        for _ in 0..<600 { ride.advance(momentary: -27, shortTerm: -27) }
        let voices = ride.gain
        #expect(abs(voices - 13) < 1)
        for _ in 0..<100 { ride.advance(momentary: -45, shortTerm: -45) }
        #expect(abs(ride.gain - voices) < 1.5)
        for _ in 0..<30 { ride.advance(momentary: -9, shortTerm: -9) }
        #expect(ride.gain == 0)
        for _ in 0..<100 { ride.advance(momentary: -27, shortTerm: -27) }
        #expect(ride.gain > 11)
    }

    @Test func silenceNeitherTeachesNorMovesTheLift() {
        var ride = LoudnessRide(target: .personal, learned: .init(level: -27, gain: 13))
        for _ in 0..<3_000 { ride.advance(momentary: LoudnessWindows.silence, shortTerm: LoudnessWindows.silence) }
        #expect(ride.gain == 13)
        #expect(ride.learned?.level == -27)
    }

    @Test func theNextEpisodeStartsWhereTheLastOneSettled() throws {
        let quiet = tone(-27, seconds: 20)
        let first = lifter()
        _ = play([quiet, quiet], through: first)
        let memory = LoudnessMemory()
        memory.keep(try #require(first.learned), for: "show")
        let heard = play([quiet, quiet], through: lifter(learned: memory.learned(for: "show")))
        #expect(abs(loudness(heard, from: 0.2, to: 1) - -14) < 1)
    }

    @Test func theMemoryHoldsTheTitlesHeardLast() {
        let memory = LoudnessMemory()
        for index in 0..<100 { memory.keep(.init(level: -20, gain: 6), for: "\(index)") }
        #expect(memory.learned(for: "0") == nil)
        #expect(memory.learned(for: "40") != nil)
        #expect(memory.learned(for: "99") != nil)
    }

    @Test func aSeekDropsWhatWasOnItsWay() {
        let lifter = lifter(learned: .init(level: -27, gain: 13))
        _ = play([tone(-6, seconds: 1), tone(-6, seconds: 1)], through: lifter)
        lifter.restart()
        let silent = [Float](repeating: 0, count: 4_800)
        #expect(play([silent, silent], through: lifter).joined().allSatisfy { $0 == 0 })
    }

    @Test func interleavedSoundComesOutLikeSeparateChannels() {
        let left = tone(-27, seconds: 3), right = tone(-24, seconds: 3, frequency: 400)
        let apart = play([left, right], through: lifter())
        var together = zip(left, right).flatMap { [$0, $1] }
        together.withUnsafeMutableBufferPointer { buffer in
            var pointers = [buffer.baseAddress!, buffer.baseAddress! + 1]
            lifter().process(&pointers, stride: 2, frames: left.count)
        }
        #expect(together == zip(apart[0], apart[1]).flatMap { [$0, $1] })
    }

    private func track(_ json: String) throws -> PlexStream { try JSONDecoder().decode(PlexStream.self, from: Data(json.utf8)) }

    @Test func atmosIsLeftToSpeakersThatPlayIt() throws {
        let atmos = try track(#"{"id":1,"streamType":2,"codec":"eac3","channels":6,"displayTitle":"English (EAC3 5.1 Atmos)"}"#)
        let receiver = SoundOutput(channels: 8, isSpatial: false, isRoom: true)
        let phone = SoundOutput(channels: 2, isSpatial: false, isRoom: false)
        #expect(SoundLiftPlan.make(isOn: true, track: atmos, output: receiver) == nil)
        #expect(SoundLiftPlan.make(isOn: true, track: atmos, output: phone) == SoundLiftPlan(channels: 2, target: .personal))
    }

    @Test func surroundStaysSurroundWhereItIsHeardAsSuch() throws {
        let surround = try track(#"{"id":1,"streamType":2,"codec":"ac3","channels":6,"displayTitle":"English (AC3 5.1)"}"#)
        #expect(SoundLiftPlan.make(isOn: true, track: surround, output: SoundOutput(channels: 6, isSpatial: false, isRoom: true)) == SoundLiftPlan(channels: 6, target: .room))
        #expect(SoundLiftPlan.make(isOn: true, track: surround, output: SoundOutput(channels: 2, isSpatial: true, isRoom: false))?.channels == 6)
        #expect(SoundLiftPlan.make(isOn: true, track: surround, output: SoundOutput(channels: 2, isSpatial: false, isRoom: false))?.channels == 2)
        #expect(SoundLiftPlan.make(isOn: false, track: surround, output: SoundOutput(channels: 2, isSpatial: false, isRoom: false)) == nil)
    }

    @Test @MainActor func theSettingIsOnUntilSwitchedOff() {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: "audio.boostsQuietSound")
        defer { defaults.set(previous, forKey: "audio.boostsQuietSound") }
        defaults.removeObject(forKey: "audio.boostsQuietSound")
        #expect(PreferenceSetting.boostQuietSound.control == .toggle(isOn: true))
        PreferenceSetting.boostQuietSound.setOn(false)
        #expect(!Preferences.boostsQuietSound)
        #expect(SettingsCatalog.preferences(in: .playback, on: .phone).contains(.boostQuietSound))
        #expect(SettingsCatalog.preferences(in: .playback, on: .tv).contains(.boostQuietSound))
        #expect(SettingsCatalog.search("louder", on: .phone).first?.item == .preference(.boostQuietSound))
    }
}
