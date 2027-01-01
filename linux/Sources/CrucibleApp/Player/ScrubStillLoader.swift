import CrucibleCore
import Foundation
import Kiln
import MidgarCore

/// The playing file's preview stills for the scrubber (`ScrubStills`). The whole index (`BIFIndex`) is fetched once as the
/// player opens, so any point of the bar has its still at once; each is decoded and uploaded off the main thread the first
/// time it is shown, and the nearest one already held stands in for the moment that takes. A server that keeps its stills on
/// sheets has them cut from there (`SheetCutter`). A server without the whole
/// index is asked for one still at a time instead, and a file the server has made no stills for, or serves none of, has
/// them made here (`LocalStillMaker`). Nothing is written to the artwork cache: stills are throwaway.
@MainActor
final class ScrubStillLoader {
    /// A still arrived, so the scrubber should draw again.
    var onChange: (() -> Void)?

    let partID: Int
    /// Where the server keeps the whole index.
    private let indexPath: String
    private let api: APIClient
    private let fetch: ImageStore.Fetch
    private weak var window: Window?
    private var queue = ScrubStillQueue()
    private var stills: [Int: Texture] = [:]
    private var arrival: [Int] = []
    private var task: Task<Void, Never>?
    private var indexTask: Task<Void, Never>?
    private var index: (data: Data, frames: BIFIndex)?
    private let sheets: (layout: StillSheets, cutter: SheetCutter)?
    private var indexFailed = false
    private var decoding: Int?
    private var wantedFrame: Int?
    /// Makes the stills here; nil for a file that cannot be (`local` stays nil then).
    private let makeLocal: () async -> LocalStillMaker?
    private var local: LocalStillMaker?
    private var localTask: Task<Void, Never>?
    private var wantsLocal = false

    /// How many stills stay in memory (about 230 KB each at 320 by 180).
    private static let capacity = 120

    /// `served` is the file whose stills the server says it has made; without them, and when it turns out to serve none,
    /// `makeLocal` gives what makes them here.
    init(partID: Int, api: APIClient, window: Window?, served: PlexPart?, makeLocal: @escaping () async -> LocalStillMaker?) {
        self.partID = partID
        indexPath = served?.stillsPath ?? ""
        self.api = api
        fetch = PlexArtworkPipeline.fetcher(token: api.token)
        self.window = window
        self.makeLocal = makeLocal
        sheets = served?.Stills.map { ($0, SheetCutter(api: api, sheets: $0)) }
        if sheets != nil {
            indexTask = Task { [cutter = sheets?.cutter] in await cutter?.fetchAhead(from: 0) }
        } else if served != nil {
            loadIndex()
        } else {
            indexFailed = true
            useLocal()
        }
    }

    deinit {
        task?.cancel()
        indexTask?.cancel()
        localTask?.cancel()
    }

    /// The still for `seconds` into the title, or the nearest one held while it loads; nil when there is none to show.
    func still(at seconds: Double) -> Texture? {
        if let local { return local.still(at: seconds) }
        if let sheets { return still(sheets.layout.still(at: seconds), reach: sheets.layout.standInReach) }
        if let index {
            guard let frame = index.frames.frame(at: seconds) else { return nil }
            return still(frame, reach: standInFrames)
        }
        guard indexFailed else { return nil }
        let second = ScrubStills.second(seconds)
        let held = stills[second]
        if let next = queue.want(second, held: held != nil) { load(next) }
        if queue.isUnavailable { useLocal() }
        if let held { return held }
        return ScrubStillQueue.standIn(for: second, among: stills.keys).flatMap { stills[$0] }
    }

    /// The still numbered `frame`, asked for unless it is held, with the nearest held within `reach` standing in meanwhile.
    private func still(_ frame: Int, reach: Int) -> Texture? {
        if let held = stills[frame] { return held }
        want(frame)
        return ScrubStillQueue.standIn(for: frame, among: stills.keys, reach: reach).flatMap { stills[$0] }
    }

    /// The viewer reached for the controls: stills made here are begun ahead of the scrubber asking.
    func prepare() {
        wantsLocal = true
        local?.prepare()
    }

    /// The title playing began a seek of its own, or that seek landed: stills made here give way to it meanwhile.
    func titleSeeks(_ isSeeking: Bool) {
        if isSeeking { local?.titleSeekBegan() } else { local?.titleSeekLanded() }
    }

    /// Turns to stills made here from now on, once it is known where the file is read from.
    private func useLocal() {
        guard localTask == nil else { return }
        let makeLocal = makeLocal
        localTask = Task { [weak self] in
            guard let maker = await makeLocal(), !Task.isCancelled, let self else { return }
            maker.onChange = { [weak self] in self?.onChange?() }
            local = maker
            if wantsLocal { maker.prepare() }
            onChange?()
        }
    }

    /// How many frames of the index a stand-in still may be from the one wanted: `ScrubStills.standInReach` seconds.
    private var standInFrames: Int {
        guard let frames = index?.frames.frames, frames.count > 1 else { return 1 }
        let interval = max(frames[1].seconds - frames[0].seconds, 1)
        return max(Int(Double(ScrubStills.standInReach) / interval), 1)
    }

    /// Fetches and reads the whole index off the main thread; a server that does not serve it leaves the scrubber asking
    /// for stills one at a time.
    private func loadIndex() {
        let api = api
        let fetch = fetch
        indexTask = Task { [weak self, path = indexPath] in
            let url = await api.addresses.request(path)?.url
            let loaded: (Data, BIFIndex)? = await Task.detached(priority: .utility) {
                guard let url, let data = try? await fetch(url), let frames = BIFIndex(data) else { return nil }
                return (data, frames)
            }.value
            guard !Task.isCancelled, let self else { return }
            if let loaded {
                self.index = loaded
                MidgarLog.info("Scrub stills: \(loaded.1.frames.count) in one index", category: .playback)
            } else {
                self.indexFailed = true
            }
            self.onChange?()
        }
    }

    /// Asks for `frame` of the index, one decode at a time: a frame asked for while another decodes waits, and only the
    /// newest waiting one is decoded next.
    private func want(_ frame: Int) {
        wantedFrame = frame
        guard decoding == nil else { return }
        decode(frame)
    }

    private func decode(_ frame: Int) {
        guard let window, let pixels = pixels(of: frame) else { return }
        decoding = frame
        wantedFrame = nil
        let uploader = window.gpu.uploader
        task = Task { [weak self] in
            let detached: DetachedTexture? = await Task.detached(priority: .userInitiated) {
                guard let decoded = await pixels(), let uploader else { return nil }
                return decoded.pixels.withUnsafeBytes {
                    uploader.rgba8(width: decoded.width, height: decoded.height, pixels: $0.baseAddress!, rowBytes: decoded.width * 4)
                }
            }.value
            guard !Task.isCancelled, let self, let gpu = self.window?.gpu else {
                if let detached { uploader?.discard(detached) }
                return
            }
            self.decoding = nil
            if let detached {
                self.keep(gpu.adopt(detached), at: frame)
                self.onChange?()
            }
            if let next = self.wantedFrame, self.stills[next] == nil { self.decode(next) }
        }
    }

    /// Where the pixels of `frame` come from: out of the whole index, or cut from a sheet.
    private func pixels(of frame: Int) -> (@Sendable () async -> DecodedImage?)? {
        if let cutter = sheets?.cutter { return { await cutter.cut(frame) } }
        guard let index, frame < index.frames.frames.count else { return nil }
        let bytes = index.data[index.frames.frames[frame].bytes]
        return { try? ImageDecoder.decode(Data(bytes)) }
    }

    private func load(_ second: Int) {
        let api = api
        let path = ScrubStills.path(in: indexPath, second: second)
        let fetch = fetch
        task = Task { [weak self] in
            var data: Data?
            if let url = await api.addresses.request(path)?.url { data = try? await fetch(url) }
            guard !Task.isCancelled, let self else { return }
            let texture = data.flatMap { try? self.window?.images?.texture(from: $0) }
            if let texture { self.keep(texture, at: second) }
            if let next = self.queue.landed(texture != nil) { self.load(next) }
            if texture != nil { self.onChange?() }
        }
    }

    private func keep(_ texture: Texture, at key: Int) {
        if stills.updateValue(texture, forKey: key) == nil { arrival.append(key) }
        while arrival.count > Self.capacity {
            stills[arrival.removeFirst()] = nil
        }
    }
}
