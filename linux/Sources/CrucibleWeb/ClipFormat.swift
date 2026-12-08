import Foundation

/// A saved web video in the format everything reads: H.264 in yuv420p at 60 frames a second or fewer and no taller or
/// wider than 4K, with AAC sound, in an MP4 whose index comes first. yt-dlp is asked for such a file first, so a site
/// that has one needs only a remux; the rest are re-encoded as `clip-to-twitter` encodes a capture, which is what makes
/// a download ready to hand to X, QuickTime or anything else that reads H.264 and nothing else.
package enum ClipFormat {
    /// The tallest picture X keeps and the fastest it accepts.
    private static let maximumDimension = 3840
    private static let maximumFPS = 60

    /// What a probe found of the file's first streams.
    private struct Probed {
        var videoCodec: String?
        var pixelFormat: String?
        var colorRange: String?
        var width: Int?
        var height: Int?
        var frameRate: String?
        var duration: Double?
        var audioCodec: String?
        var audioChannels: Int?
        var subtitles: Int

        var videoIsCompliant: Bool {
            guard videoCodec == "h264", pixelFormat == "yuv420p" else { return false }
            if let colorRange, !["tv", "unknown", ""].contains(colorRange) { return false }
            guard let width, let height, width > 0, height > 0 else { return false }
            guard width <= maximumDimension, height <= maximumDimension, width % 2 == 0, height % 2 == 0 else { return false }
            return Self.fps(frameRate) <= Double(maximumFPS)
        }

        var audioIsCompliant: Bool {
            guard let audioCodec else { return true }
            return audioCodec == "aac" && (audioChannels ?? 2) <= 2
        }

        var isCompliant: Bool { videoIsCompliant && audioIsCompliant }

        /// A frame rate as "30000/1001" or "25" reads, in frames a second.
        static func fps(_ rate: String?) -> Double {
            guard let rate, !rate.isEmpty else { return 0 }
            let parts = rate.split(separator: "/")
            guard let number = Double(parts[0]) else { return 0 }
            guard parts.count == 2, let denominator = Double(parts[1]), denominator != 0 else { return number }
            return number / denominator
        }
    }

    /// Rewrites the file at `path` as a compatible MP4 and returns its path, the same one when the tools are missing or
    /// the re-encode failed, so a download is never lost to a format the viewer did not ask about. `progress` hears how
    /// far a re-encode has got; a remux is over before a percentage would mean anything.
    package static func makeCompatible(_ path: String, progress: (@Sendable (DownloadProgress) -> Void)? = nil) async -> String {
        guard let ffmpeg = locate("ffmpeg"), let ffprobe = locate("ffprobe") else { return path }
        let source = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: source.path) else { return path }
        guard let probed = await probe(ffprobe, source) else { return path }
        if probed.isCompliant {
            return await remux(ffmpeg, source, probed) ?? path
        }
        progress?(DownloadProgress(phase: .converting))
        return await rewrite(ffmpeg, source, probed, progress: progress) ?? path
    }

    /// The directory of the tools that ship with most systems, then `PATH`.
    private static func locate(_ name: String) -> URL? {
        let manager = FileManager.default
        for folder in ["/usr/bin", "/usr/local/bin", "/app/bin"] {
            let candidate = "\(folder)/\(name)"
            if manager.isExecutableFile(atPath: candidate) { return URL(fileURLWithPath: candidate) }
        }
        let folders = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for folder in folders where manager.isExecutableFile(atPath: "\(folder)/\(name)") {
            return URL(fileURLWithPath: "\(folder)/\(name)")
        }
        return nil
    }

    private static func probe(_ ffprobe: URL, _ file: URL) async -> Probed? {
        let arguments = ["-v", "error", "-print_format", "json", "-show_entries",
                         "stream=codec_type,codec_name,pix_fmt,color_range,width,height,avg_frame_rate,channels:format=duration",
                         file.path]
        guard let output = try? await WebProcess.run(ffprobe, arguments: arguments, timeout: .seconds(60)),
              output.status == 0,
              let json = try? JSONSerialization.jsonObject(with: output.standardOutput) as? [String: Any] else { return nil }
        var probed = Probed(subtitles: 0)
        let format = json["format"] as? [String: Any]
        probed.duration = (format?["duration"] as? NSNumber)?.doubleValue ?? (format?["duration"] as? String).flatMap(Double.init)
        for stream in json["streams"] as? [[String: Any]] ?? [] {
            switch stream["codec_type"] as? String {
            case "video" where probed.videoCodec == nil:
                probed.videoCodec = stream["codec_name"] as? String
                probed.pixelFormat = stream["pix_fmt"] as? String
                probed.colorRange = stream["color_range"] as? String
                probed.width = (stream["width"] as? NSNumber)?.intValue
                probed.height = (stream["height"] as? NSNumber)?.intValue
                probed.frameRate = stream["avg_frame_rate"] as? String
            case "audio" where probed.audioCodec == nil:
                probed.audioCodec = stream["codec_name"] as? String
                probed.audioChannels = (stream["channels"] as? NSNumber)?.intValue
            case "subtitle":
                probed.subtitles += 1
            default:
                break
            }
        }
        return probed
    }

    /// Where the compatible file goes: beside the download, named the same, an MP4.
    private static func destination(for source: URL) -> URL {
        source.deletingPathExtension().appendingPathExtension("mp4")
    }

    /// A file that only needs its index moved: its picture and sound are copied as they are, in seconds.
    private static func remux(_ ffmpeg: URL, _ source: URL, _ probed: Probed) async -> String? {
        let destination = destination(for: source)
        let written = temporary(beside: destination)
        var arguments = ["-y", "-hide_banner", "-loglevel", "error", "-i", source.path,
                         "-map", "0:v:0", "-map", "0:a?", "-c", "copy"]
        if probed.subtitles > 0 { arguments += ["-map", "0:s?", "-c:s", "mov_text"] }
        arguments += ["-map_chapters", "0", "-map_metadata", "0", "-movflags", "+faststart", written.path]
        return await finish(ffmpeg, arguments, written: written, destination: destination, replacing: source)
    }

    /// A file whose picture or sound the format does not accept: re-encoded the way `clip-to-twitter` re-encodes a
    /// capture, keeping the chapters, the metadata and the subtitles, which MP4 carries as mov_text.
    private static func rewrite(_ ffmpeg: URL, _ source: URL, _ probed: Probed, progress: (@Sendable (DownloadProgress) -> Void)?) async -> String? {
        let destination = destination(for: source)
        let written = temporary(beside: destination)
        var arguments = ["-y", "-hide_banner", "-loglevel", "error", "-i", source.path]
        if probed.videoIsCompliant {
            arguments += ["-map", "0:v:0", "-c:v", "copy"]
        } else {
            let fps = probed.frameRate.map { rate -> String in
                let frames = Probed.fps(rate)
                return frames > 0 && frames <= Double(maximumFPS) ? String(format: "%.6f", frames) : String(maximumFPS)
            } ?? String(maximumFPS)
            arguments += ["-map", "0:v:0", "-vf", "scale=w='min(iw,\(maximumDimension))':h='min(ih,\(maximumDimension))':force_original_aspect_ratio=decrease:force_divisible_by=2:flags=lanczos:in_range=auto:out_range=tv",
                          "-fps_mode", "cfr", "-r", fps,
                          "-c:v", "libx264", "-profile:v", "high", "-preset", "slow", "-crf", "20",
                          "-maxrate", "40M", "-bufsize", "80M", "-pix_fmt", "yuv420p",
                          "-color_range", "tv", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709"]
        }
        if probed.audioCodec == nil {
            arguments += ["-an"]
        } else {
            arguments += ["-map", "0:a?"]
            if probed.audioIsCompliant {
                arguments += ["-c:a", "copy"]
            } else {
                arguments += ["-c:a", "aac", "-profile:a", "aac_low", "-ar", "48000", "-ac", "2", "-b:a", "160k"]
            }
        }
        if probed.subtitles > 0 { arguments += ["-map", "0:s?", "-c:s", "mov_text"] }
        arguments += ["-map_chapters", "0", "-map_metadata", "0", "-movflags", "+faststart"]
        if progress != nil { arguments += ["-progress", "pipe:1", "-nostats"] }
        arguments.append(written.path)
        var onLine: (@Sendable (String) -> Void)?
        if let progress {
            let duration = probed.duration
            onLine = { line in
                if let update = DownloadProgress(ffmpegLine: line, duration: duration) { progress(update) }
            }
        }
        return await finish(ffmpeg, arguments, written: written, destination: destination, replacing: source, onLine: onLine)
    }

    /// A file the tools write before it takes the download's name, so an interrupted run leaves the download as it was.
    private static func temporary(beside destination: URL) -> URL {
        destination.deletingLastPathComponent().appendingPathComponent(".\(destination.deletingPathExtension().lastPathComponent).clip.mp4")
    }

    private static func finish(_ ffmpeg: URL, _ arguments: [String], written: URL, destination: URL, replacing source: URL,
                               onLine: (@Sendable (String) -> Void)? = nil) async -> String? {
        guard let output = try? await WebProcess.run(ffmpeg, arguments: arguments, timeout: .seconds(6 * 3600), onLine: onLine),
              output.status == 0,
              FileManager.default.fileExists(atPath: written.path) else {
            try? FileManager.default.removeItem(at: written)
            return nil
        }
        do {
            if FileManager.default.fileExists(atPath: destination.path), destination != written {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.moveItem(at: written, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: written)
            return nil
        }
        if source.path != destination.path { try? FileManager.default.removeItem(at: source) }
        return destination.path
    }
}
