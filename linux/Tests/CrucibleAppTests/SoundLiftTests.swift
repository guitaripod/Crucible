@testable import CrucibleApp
import CrucibleCore
import Foundation
@testable import Kiln
import Testing

/// Boost Quiet Sound end to end in the Linux player: mpv measures a quiet tone in real time, Core decides, and mpv's filters
/// make it louder.
@Suite("Boost Quiet Sound", .serialized)
struct SoundLiftTests {
    @MainActor @Test func aQuietTitleIsLiftedWhileItPlaysAndRememberedAfter() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sound-lift-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("quiet.wav")
        try Self.writeTone(amplitude: 0.03, seconds: 20, to: file)
        setenv("KILN_AO", "null", 1)
        defer { unsetenv("KILN_AO") }
        let loop = EventLoop()
        let player = try VideoPlayer(gpu: GPU(), loop: loop)
        defer { player.shutDown() }
        player.outputChannels = 2
        let key = "test:\(UUID().uuidString)"
        let lift = SoundLift()
        lift.start(on: player, key: key)
        #expect(player.lift == 0, "a title nothing is known of starts as it is mixed")
        player.load(file)
        player.setPaused(false)
        let deadline = Date().addingTimeInterval(15)
        while (player.lift ?? 0) <= 10, Date() < deadline {
            loop.runOnce(timeoutMilliseconds: 5)
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect((player.lift ?? 0) > 10, "a title 16 dB under the target is well on its way up")
        let heard = player.readAudioLevels()?.peaks.first ?? -99
        #expect(heard > -23, "a tone at -30 dBFS comes out louder")
        lift.stop()
        #expect(player.lift == nil)
        #expect((LoudnessMemory.shared.learned(for: key)?.gain ?? 0) > 10, "the show's next episode starts there")
    }

    /// Writes a 1 kHz tone in both channels, 16-bit at 48 kHz.
    private static func writeTone(amplitude: Double, seconds: Int, to url: URL) throws {
        let rate = 48000
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        let bytes = rate * seconds * 4
        data.append(contentsOf: Array("RIFF".utf8))
        append(UInt32(36 + bytes))
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(2))
        append(UInt32(rate))
        append(UInt32(rate * 4))
        append(UInt16(4))
        append(UInt16(16))
        data.append(contentsOf: Array("data".utf8))
        append(UInt32(bytes))
        for frame in 0..<(rate * seconds) {
            let sample = Int16(amplitude * 32767 * sin(2 * .pi * 1000 * Double(frame) / Double(rate)))
            append(sample)
            append(sample)
        }
        try data.write(to: url)
    }
}
