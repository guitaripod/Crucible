import CrucibleCore
import CrucibleWeb
import Foundation

/// The live captions of one web broadcast: the site's caption playlist is read every two seconds, the cues of the
/// segments it lists are kept, and a WebVTT document of the cues around the playhead is written to the cache for mpv.
/// The file keeps its path, so mpv adds it once and reloads it as the broadcast writes more.
@MainActor
final class WebLiveCaptions {
    /// The caption track this loader follows, whose signed address changes when the site is asked again.
    let track: WebSubtitle
    /// The cache file the document is written to.
    let file: URL
    /// Where the player says mpv's demuxer cache ends and the last timestamp it read, which places the cues on the
    /// player's timeline as `timestamp - end`.
    var cache: (() -> (end: Double, timestamp: Double)?)?
    /// A changed document was written: the file to hand mpv.
    var onChange: ((URL) -> Void)?
    /// The playlist could not be read before any document was written, so the captions will not appear.
    var onFailure: (() -> Void)?

    private var feed = WebLiveCaptionFeed()
    private var task: Task<Void, Never>?
    private var written: String?
    private var failures = 0
    private var failed = false

    init(track: WebSubtitle, of video: WebVideo) {
        self.track = track
        let folder = AppPlatform.cachesDirectory.appendingPathComponent("web/live-captions", isDirectory: true)
        let name = "\(video.site)-\(video.id)-\(track.id)".unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? Character($0) : "_" }
        self.file = folder.appendingPathComponent(String(name) + ".vtt")
    }

    /// Reads the playlist now and every two seconds after, until `stop`.
    func start() {
        guard task == nil else { return }
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.read()
                guard !Task.isCancelled else { return }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// Stops reading and lets go of the player's callbacks. Safe to call more than once.
    func stop() {
        task?.cancel()
        task = nil
        cache = nil
        onChange = nil
        onFailure = nil
    }

    /// One pass: the playlist, every segment it lists, and the document around the playhead. A segment's address may be
    /// relative to the playlist's, as HLS allows. A segment that cannot be fetched leaves the pass's other segments and the
    /// next pass to carry on.
    private func read() async {
        guard let address = URL(string: track.url) else {
            noteFailure()
            return
        }
        guard let data = try? await WebArtwork.data(from: address), let text = String(data: data, encoding: .utf8) else {
            noteFailure()
            return
        }
        failures = 0
        for segment in feed.playlist(text) {
            guard !Task.isCancelled else { return }
            guard let segmentAddress = URL(string: segment.address, relativeTo: address)?.absoluteURL,
                  let data = try? await WebArtwork.data(from: segmentAddress, timeout: 5),
                  let text = String(data: data, encoding: .utf8) else { continue }
            feed.segment(text, sequence: segment.sequence)
        }
        guard !Task.isCancelled, let clock = cache?(), clock.timestamp > 0 else { return }
        let base = timelineBase(clock)
        guard let document = feed.document(base: base, around: clock.timestamp) else { return }
        write(document)
    }

    /// The offset that places the captions on the player's timeline, rounded to a tenth of a second. The demuxer's last
    /// packet may belong to either of a broadcast's streams, so the raw offset wobbles by a frame from one read to the
    /// next, and rewriting the document for that wobble alone would reload mpv's subtitle every time.
    private func timelineBase(_ clock: (end: Double, timestamp: Double)) -> Double {
        ((clock.timestamp - clock.end) * 10).rounded() / 10
    }

    /// Saves a changed document atomically, after making its folder, and tells the player which write this is.
    private func write(_ document: String) {
        guard document != written, let data = document.data(using: .utf8) else { return }
        let folder = file.deletingLastPathComponent()
        guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
              (try? data.write(to: file, options: .atomic)) != nil else { return }
        written = document
        onChange?(file)
    }

    /// Says so once, after a few playlist reads have failed before any document was written, so the player can tell the
    /// viewer instead of waiting for captions that are not coming. A single read that fails in passing is tried again.
    private func noteFailure() {
        failures += 1
        guard failures >= 3, written == nil, !failed else { return }
        failed = true
        onFailure?()
    }
}
