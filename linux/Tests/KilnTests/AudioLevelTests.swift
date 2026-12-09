import Foundation
import Testing
@testable import Kiln

/// The master bus's meter: what the astats filters after Volume Boost's limiter, and with the boost on ahead of it,
/// publish while a file plays in realtime through mpv's null sound output.
@Suite("Audio levels")
struct AudioLevelTests {
    /// A tone at half of full scale reads -6.02 dBFS on both channels, its RMS 3.01 dB lower, and no demand meter runs
    /// while Volume Boost is off.
    @MainActor @Test func masterBusReadsTheFilesOwnLevel() throws {
        let check = try LevelCheck()
        try FloatWAV.write([FloatWAV.tone(amplitudes: [0.5]), FloatWAV.tone(amplitudes: [0.5])], to: check.input)
        check.player.load(check.input)
        let levels = try check.levels()
        check.stop()

        try #require(levels.peaks.count == 2)
        #expect(abs(levels.peaks[0] - Float(-6.02)) < 0.1)
        #expect(abs(levels.peaks[1] - Float(-6.02)) < 0.1)
        #expect(abs(levels.rms[0] - Float(-9.03)) < 0.2)
        #expect(abs(levels.rms[1] - Float(-9.03)) < 0.2)
        #expect(levels.demand.isEmpty, "the boost is off, so nothing measures a demand")
    }

    /// A file whose own samples pass full scale reads past 0 dBFS with nothing to hold them, which is the only state the
    /// bar paints red: Volume Boost's limiter keeps its own bus below that, so the red belongs to the file, not the boost.
    @MainActor @Test func aFileThatPassesFullScaleReadsPastZeroDecibels() throws {
        let check = try LevelCheck()
        try FloatWAV.write([FloatWAV.tone(amplitudes: [1.4]), FloatWAV.tone(amplitudes: [1.4])], to: check.input)
        check.player.load(check.input)
        let levels = try check.levels()
        check.stop()

        try #require(levels.peaks.count == 2)
        #expect(abs(levels.peaks[0] - Float(2.92)) < 0.2, "1.4 is +2.92 dBFS, got \(levels.peaks[0])")
        #expect(levels.peaks[0] > MasterMeter.clip)
    }

    /// Volume Boost at 200% asks for eight times the tone: the limiter holds the master bus at its -1 dBFS ceiling while
    /// the demand meter shows the 4.0 the gain asked for, 12.04 dBFS past full scale.
    @MainActor @Test func volumeBoostIsHeldAtTheLimiterWhileTheDemandShowsWhatItAskedFor() throws {
        let check = try LevelCheck()
        try FloatWAV.write([FloatWAV.tone(amplitudes: [0.5]), FloatWAV.tone(amplitudes: [0.5])], to: check.input)
        check.player.maximumVolume = 200
        check.player.setVolume(200)
        check.player.load(check.input)
        let levels = try check.levels()
        check.stop()

        try #require(levels.peaks.count == 2 && levels.demand.count == 2)
        #expect(abs(levels.peaks[0] - Float(-1.0)) < 0.3, "the limiter holds the peak at its ceiling")
        #expect(abs(levels.peaks[1] - Float(-1.0)) < 0.3)
        #expect(abs(levels.demand[0] - Float(12.04)) < 0.3, "the gain asked for 8 times 0.5")
        #expect(abs(levels.demand[1] - Float(12.04)) < 0.3)
    }

    /// An asymmetric tone gives each channel its own reading, so a parser that swapped the two or wrote both into one
    /// slot fails even though the symmetric tone above reads the same on both; the boost stays under the limiter here.
    @MainActor @Test func eachChannelReadsItsOwnLevelAndDemand() throws {
        let check = try LevelCheck()
        try FloatWAV.write([FloatWAV.tone(amplitudes: [0.05]), FloatWAV.tone(amplitudes: [0.1])], to: check.input)
        check.player.maximumVolume = 200
        check.player.setVolume(200)
        check.player.load(check.input)
        let levels = try check.levels()
        check.stop()

        try #require(levels.peaks.count == 2 && levels.demand.count == 2)
        #expect(abs(levels.peaks[0] - Float(-7.96)) < 0.2, "left is 0.4 after the gain, got \(levels.peaks[0])")
        #expect(abs(levels.peaks[1] - Float(-1.94)) < 0.2, "right is 0.8 after the gain, got \(levels.peaks[1])")
        #expect(abs(levels.demand[0] - Float(-7.96)) < 0.2, "left demand is 0.4, got \(levels.demand[0])")
        #expect(abs(levels.demand[1] - Float(-1.94)) < 0.2, "right demand is 0.8, got \(levels.demand[1])")
    }

    /// The meter reads the bus the filters carry, not the sink's channels: with Volume Boost off the downmix to a stereo
    /// output happens after mpv's filters, so a 5.1 file still reports six channels; with the boost on the downmix runs
    /// ahead of its gain and limiter, so the same file through a stereo output reports two.
    @MainActor @Test func theMeterCountsTheChannelsTheBusCarries() throws {
        let surround = (0..<6).map { FloatWAV.tone(amplitudes: [0.5], hertz: 300 + 200 * Float($0)) }
        for (boost, outputChannels, expected) in [(false, 2, 6), (true, 2, 2), (true, 6, 6)] {
            let check = try LevelCheck()
            try FloatWAV.write(surround, to: check.input)
            check.player.outputChannels = outputChannels
            let volume: Double = boost ? 200 : 100
            check.player.maximumVolume = volume
            check.player.setVolume(volume)
            check.player.load(check.input)
            let levels = try check.levels(after: 0.1)
            check.stop()
            #expect(levels.peaks.count == expected,
                    "\(boost ? "boost" : "no boost") to \(outputChannels) channels reported \(levels.peaks.count)")
        }
    }

    /// A player with the meter off leaves the astats filter out of its chain and has no level to read.
    @MainActor @Test func aPlayerWithTheMeterOffRunsNoMeterFilterAndReadsNoLevels() throws {
        let check = try LevelCheck()
        try FloatWAV.write([FloatWAV.tone(amplitudes: [0.5]), FloatWAV.tone(amplitudes: [0.5])], to: check.input)
        check.player.audioMeter = false
        check.player.load(check.input)
        try check.play(to: 0.2)
        #expect(check.player.get("af")?.contains("@meter") != true, "no meter is in the running chain")
        #expect(check.player.readAudioLevels() == nil)
        check.stop()
    }
}

/// A player playing a file in realtime through mpv's null sound output, its meters read from the event loop, in a folder
/// of its own that goes with the check.
@MainActor
private final class LevelCheck {
    let folder: URL
    let loop: EventLoop
    let player: VideoPlayer
    var input: URL { folder.appendingPathComponent("input.wav") }

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kiln-levels-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        setenv("KILN_AO", "null", 1)
        setenv("KILN_MPV_OPTIONS", "audio-format=float", 1)
        defer {
            unsetenv("KILN_AO")
            unsetenv("KILN_MPV_OPTIONS")
        }
        let loop = EventLoop()
        player = try VideoPlayer(gpu: TestGPU.shared, loop: loop)
        self.loop = loop
        self.folder = folder
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Turns the loop until the playhead passes `seconds`, failing after four seconds.
    func play(to seconds: Double) throws {
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline {
            loop.runOnce(timeoutMilliseconds: 10)
            if player.state.position >= seconds { return }
        }
        try #require(player.state.position >= seconds)
    }

    /// Turns the loop until the playhead passes `seconds` and the meters report every channel, then returns that reading:
    /// astats publishes -infinity until its first block of samples is done.
    func levels(after seconds: Double = 0.15) throws -> AudioLevels {
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline {
            loop.runOnce(timeoutMilliseconds: 10)
            guard player.state.position >= seconds, let levels = player.readAudioLevels(),
                  levels.peaks.allSatisfy({ $0 > -90 }) else { continue }
            return levels
        }
        return try #require(player.readAudioLevels())
    }

    /// Stops the player, since nothing else frees its mpv when the check ends.
    func stop() {
        player.shutDown()
    }
}

/// A 48 kHz float WAV file to play: one array of samples per channel, interleaved as written.
private enum FloatWAV {
    static let rate = 48000

    /// A tone, a second at each amplitude in turn.
    static func tone(amplitudes: [Float], hertz: Float = 440) -> [Float] {
        amplitudes.flatMap { amplitude in (0..<rate).map { amplitude * sin(2 * .pi * hertz * Float($0) / Float(rate)) } }
    }

    /// Writes one array of samples per channel, all as long; six are 5.1 by WAV's default order.
    static func write(_ channels: [[Float]], to url: URL) throws {
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let frames = channels.map(\.count).min() ?? 0
        let bytes = frames * channels.count * 4
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + bytes))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(3))
        append(UInt16(channels.count))
        append(UInt32(rate))
        append(UInt32(rate * channels.count * 4))
        append(UInt16(channels.count * 4))
        append(UInt16(32))
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(bytes))
        for frame in 0..<frames {
            for channel in channels { append(channel[frame].bitPattern) }
        }
        try data.write(to: url)
    }
}
