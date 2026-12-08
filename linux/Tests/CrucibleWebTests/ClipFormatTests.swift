import Foundation
import Testing
@testable import CrucibleWeb

/// A download's final format, as a site's own file is turned into one X, QuickTime and every other player reads.
@Suite struct ClipFormatTests {
    private static let ffmpeg = ["/usr/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/app/bin/ffmpeg"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }
    private static let ffprobe = ["/usr/bin/ffprobe", "/usr/local/bin/ffprobe", "/app/bin/ffprobe"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    private static func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
    }

    private static func fixture(named name: String, codec: String, audio: String) throws -> URL? {
        guard let ffmpeg else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("clip-format-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(name)
        try run(ffmpeg, ["-y", "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc=size=640x360:rate=30:duration=2",
                         "-f", "lavfi", "-i", "sine=frequency=440:duration=2", "-c:v", codec, "-c:a", audio, file.path])
        return file
    }

    private static func streams(of file: URL) throws -> [[String: Any]] {
        guard let ffprobe else { return [] }
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: ffprobe)
        process.arguments = ["-v", "error", "-print_format", "json", "-show_entries", "stream=codec_type,codec_name,pix_fmt", file.path]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return json["streams"] as? [[String: Any]] ?? []
    }

    private static func cleanup(_ file: URL) {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    @Test func reEncodesWhatXAndQuickTimeRefuse() async throws {
        guard let source = try Self.fixture(named: "source.webm", codec: "libvpx-vp9", audio: "libopus") else { return }
        defer { Self.cleanup(source) }
        let path = await ClipFormat.makeCompatible(source.path)
        #expect(path.hasSuffix(".mp4"))
        #expect(FileManager.default.fileExists(atPath: path))
        #expect(!FileManager.default.fileExists(atPath: source.path))
        let streams = try Self.streams(of: URL(fileURLWithPath: path))
        let video = streams.first { $0["codec_type"] as? String == "video" }
        let audio = streams.first { $0["codec_type"] as? String == "audio" }
        #expect(video?["codec_name"] as? String == "h264")
        #expect(video?["pix_fmt"] as? String == "yuv420p")
        #expect(audio?["codec_name"] as? String == "aac")
    }

    @Test func keepsACompliantPictureAndSoundAsTheyAre() async throws {
        guard let source = try Self.fixture(named: "source.mkv", codec: "libx264", audio: "aac") else { return }
        defer { Self.cleanup(source) }
        let path = await ClipFormat.makeCompatible(source.path)
        #expect(path.hasSuffix(".mp4"))
        #expect(FileManager.default.fileExists(atPath: path))
        #expect(!FileManager.default.fileExists(atPath: source.path))
        let streams = try Self.streams(of: URL(fileURLWithPath: path))
        #expect(streams.first { $0["codec_type"] as? String == "video" }?["codec_name"] as? String == "h264")
        #expect(streams.first { $0["codec_type"] as? String == "audio" }?["codec_name"] as? String == "aac")
    }
}
