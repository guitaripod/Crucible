import CKilnGPU
import Foundation

/// libmpv on Kiln's Vulkan device: decodes on the GPU, renders each frame with gpu-next into a texture in Kiln's linear
/// light, and reports position, duration, pause and buffering on the main actor.
@MainActor
public final class VideoPlayer {
    public struct State: Equatable, Sendable {
        public var position: Double = 0
        public var duration: Double = 0
        public var cachedSeconds: Double = 0
        public var volume: Double = 100
        public var isPaused = true
        public var isBuffering = false
        public var isSeeking = false
        public var isMuted = false
        public var videoWidth = 0
        public var videoHeight = 0
        public var hardwareDecoder = ""

        /// Whether `self` differs from `other` in the playhead or the buffered amount alone, which move with every frame.
        public func onlyProgressDiffers(from other: State) -> Bool {
            var moved = self
            moved.position = other.position
            moved.cachedSeconds = other.cachedSeconds
            return moved == other && self != other
        }
    }

    public enum Event: Sendable {
        case loaded
        case seeked
        case ended
        case failed(String)
    }

    public private(set) var state = State()
    /// A new frame is waiting to be rendered.
    public private(set) var hasNewFrame = false
    public var onStateChange: ((State) -> Void)?
    /// The least time in seconds between reports (`onStateChange`) that only move the playhead or the buffered amount;
    /// any other change reports at once, with the latest of both. 0 reports every frame, for a screen that shows the
    /// playhead; one that does not keeps each frame from drawing the window twice (once for the report, once for the
    /// picture).
    public var progressInterval: Double = 0
    private var lastReport: Double = 0
    /// Whether mpv's chroma upscaler was last set for a picture shown at half its size or smaller.
    private var chromaForShrinking: Bool?
    public var onEvent: ((Event) -> Void)?
    public var onFrame: (() -> Void)?
    /// The selected audio track changed, so its codec may no longer fit the meter's passthrough gate.
    public var onAudioTrackChanged: (() -> Void)?

    private let handle: OpaquePointer
    private let gpu: GPU
    private weak var loop: EventLoop?
    private var raw = kiln_video_state()
    private var isShutDown = false

    public init(gpu: GPU, loop: EventLoop) throws(RenderError) {
        var error = [CChar](repeating: 0, count: 256)
        guard let handle = kiln_video_create(gpu.handle, &error, error.count) else {
            throw .device("mpv: " + error.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
        }
        self.handle = handle
        self.gpu = gpu
        self.loop = loop
        loop.add(fd: kiln_video_wakeup_fd(handle)) { [weak self] readable in
            if readable { self?.poll() }
        }
        applyAudioFilters()
    }

    /// Plays `url` from `start` seconds, sending `headers` with every request (the Plex token); `options` are mpv options
    /// for this file alone, such as the `aid` and `sid` it opens with.
    public func load(_ url: URL, start: Double = 0, headers: [String: String] = [:], options: KeyValuePairs<String, String> = [:]) {
        load(location: url.isFileURL ? url.path : url.absoluteString, start: start, headers: headers, options: options, caches: !url.isFileURL)
    }

    /// Plays what mpv finds at `location`: a path, an address, or one of mpv's own schemes (`edl://`, which joins a
    /// picture and a sound into one title). A comma in a header's value is escaped, since mpv splits the list on commas.
    /// A negative `start` leaves mpv's own opening place alone, which is the live edge of a broadcast.
    public func load(location: String, start: Double = 0, headers: [String: String] = [:], options: KeyValuePairs<String, String> = [:], caches: Bool = true) {
        let fields = headers.map { "\($0.key): \($0.value)".replacingOccurrences(of: ",", with: "\\,") }.joined(separator: ",")
        set("http-header-fields", fields)
        typicalSeekTime = nil
        seekSent = nil
        pendingSeek = nil
        var perFile: [String] = []
        if start >= 0 { perFile.append("start=\(String(format: "%.3f", start))") }
        if !caches { perFile.append("cache=no") }
        perFile += options.map { "\($0.key)=\($0.value)" }
        command(["loadfile", location, "replace", "-1", perFile.joined(separator: ",")])
    }

    /// `load(location:...)` without waiting for mpv, for a player that changes files while another plays (the Shorts
    /// feed): a call that waits holds the thread that draws every picture for as long as mpv's core is busy. A nil `start`
    /// leaves the starting point to mpv, which opens a live stream at its live edge.
    public func loadLater(location: String, start: Double? = 0, headers: [String: String] = [:], userAgent: String? = nil, paused: Bool,
                          caches: Bool = true) {
        let fields = headers.map { "\($0.key): \($0.value)".replacingOccurrences(of: ",", with: "\\,") }.joined(separator: ",")
        setLater("http-header-fields", fields)
        if let userAgent { setLater("user-agent", userAgent) }
        typicalSeekTime = nil
        seekSent = nil
        pendingSeek = nil
        var perFile = ["pause=\(paused ? "yes" : "no")"]
        if let start { perFile.insert("start=\(String(format: "%.3f", max(start, 0)))", at: 0) }
        if !caches { perFile.append("cache=no") }
        commandLater(["loadfile", location, "replace", "-1", perFile.joined(separator: ",")])
    }

    /// Plays or pauses without waiting for mpv.
    public func setPausedLater(_ paused: Bool) {
        pauseAsked = (paused, .now)
        setLater("pause", paused ? "yes" : "no")
    }

    /// Sets an mpv property without waiting for mpv to take it.
    public func setLater(_ property: String, _ value: String) {
        kiln_video_set_property_async(handle, property, value)
    }

    /// An mpv property as text, or nil when mpv has none now.
    public func get(_ property: String) -> String? {
        var value = [CChar](repeating: 0, count: 512)
        guard kiln_video_get_property(handle, property, &value, value.count) else { return nil }
        return value.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    }

    /// The end of mpv's demuxer cache and the last timestamp it demuxed, in seconds on the stream's own clock. An external
    /// subtitle's timestamps share that clock rather than starting at zero, so `timestamp - end` is the offset a cue must
    /// have subtracted from its times to sit on the player's timeline. Nil when mpv reports neither, or either is not
    /// finite, which it leaves holding a live broadcast's cache.
    public var cacheTimestamps: (end: Double, timestamp: Double)? {
        var end: Double = 0
        var timestamp: Double = 0
        guard kiln_video_get_cache_timestamps(handle, &end, &timestamp), end.isFinite, timestamp.isFinite else { return nil }
        return (end, timestamp)
    }

    /// How many tracks of `type` ("video", "audio" or "sub") the open file carries itself, leaving out subtitles added beside it.
    public func fileTrackCount(_ type: String) -> Int {
        let count = get("track-list/count").flatMap(Int.init) ?? 0
        return (0..<count).filter { get("track-list/\($0)/type") == type && get("track-list/\($0)/external") != "yes" }.count
    }

    public func setPaused(_ paused: Bool) {
        pauseAsked = (paused, .now)
        set("pause", paused ? "yes" : "no")
    }

    public func togglePause() { setPaused(!state.isPaused) }

    /// How a seek lands: on the exact frame, or on the keyframe nearest it, which needs no decoding up to the target and so
    /// keeps a drag across the bar showing pictures.
    public enum SeekMode: Sendable {
        case exact, keyframe
    }

    /// Seeks to `seconds`. One seek is on its way at a time: one asked for meanwhile waits, and only the newest waiting one
    /// goes once mpv has landed (or after `seekPatience`, should it never say), so a drag never queues stale positions. The
    /// seek is sent without waiting for mpv, whose core can be busy for a few hundred milliseconds with the file it is
    /// reading: a seek that waited held the thread that draws every frame, 623 ms at the end of a scan on a Steam Deck.
    public func seek(to seconds: Double, mode: SeekMode = .exact) {
        let target = (seconds: max(seconds, 0), mode: mode)
        if let sent = seekSent, sent.duration(to: .now) < Self.seekPatience {
            pendingSeek = target
            return
        }
        send(target)
    }

    /// How long a seek may take before the next one goes anyway, should mpv never say it landed; longer than the slowest
    /// real seek (a spinning disk behind a server), so each landing belongs to the seek sent last.
    private static let seekPatience: Duration = .seconds(2)
    private var seekSent: ContinuousClock.Instant?
    private var pauseAsked: (isPaused: Bool, at: ContinuousClock.Instant)?
    private static let pausePatience: Duration = .seconds(1)
    /// Whether mpv has yet to say that it did what it was told last: to run, to pause or to go somewhere.
    public var isSettling: Bool {
        if seekSent != nil || state.isSeeking { return true }
        guard let pauseAsked, pauseAsked.isPaused != state.isPaused else { return false }
        return pauseAsked.at.duration(to: .now) < Self.pausePatience
    }
    private var pendingSeek: (seconds: Double, mode: SeekMode)?

    private func send(_ target: (seconds: Double, mode: SeekMode)) {
        pendingSeek = nil
        let sent = ContinuousClock.now
        seekSent = sent
        writeFiltersIfAhead()
        commandLater(["seek", String(format: "%.3f", target.seconds), target.mode == .exact ? "absolute+exact" : "absolute+keyframes"])
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.seekSent == sent else { return }
                self.seekLanded()
            }
        }
    }

    /// The seek on its way landed (or ran out of patience): the newest one waiting goes now.
    private func seekLanded() {
        if let seekSent { noteSeekTime(seekSent.duration(to: .now)) }
        seekSent = nil
        if let pendingSeek { send(pendingSeek) }
    }

    /// How long seeks take to land on this file lately, weighted toward the latest: a few tens of milliseconds from a fast
    /// disk, most of a second from a spinning one behind a server. Nil until a seek landed.
    public private(set) var typicalSeekTime: Duration?

    private func noteSeekTime(_ time: Duration) {
        typicalSeekTime = typicalSeekTime.map { $0 * 0.6 + time * 0.4 } ?? time
    }

    /// Steps one frame forward or back, pausing as mpv does.
    public func frameStep(forward: Bool) {
        command([forward ? "frame-step" : "frame-back-step"])
    }

    /// Seeks `seconds` forward from where playback is, or back when they are negative, which for a broadcast mpv holds
    /// inside its rewind window and at the live edge ahead. The seek goes without waiting for mpv and never waits on one
    /// already on its way, so repeated skips on a live stream each move the picture where the last one left it.
    public func seek(by seconds: Double, mode: SeekMode = .exact) {
        guard seconds.isFinite, abs(seconds) >= 0.001 else { return }
        writeFiltersIfAhead()
        commandLater(["seek", String(format: "%.3f", seconds), mode == .exact ? "relative+exact" : "relative+keyframes"])
    }

    /// The loudest the volume goes, in percent: 100 plays the file as it is, more amplifies it. mpv applies its own volume
    /// after the audio filters, where nothing holds the peaks it lifts past full scale, so mpv's stops at 100% and the rest
    /// is a gain in the filters ahead of a limiter (`gainFilters`).
    public var maximumVolume: Double = 100 {
        didSet {
            guard maximumVolume != oldValue else { return }
            if volume > maximumVolume {
                setVolume(maximumVolume)
            } else {
                applyAudioFilters()
            }
        }
    }

    /// The sound's own filters, in mpv's `af` syntax; the volume boost's gain and limiter follow them while the volume may
    /// pass 100%.
    public var audioFilters: [String] = [] {
        didSet { applyAudioFilters() }
    }

    /// How many channels the sound output plays, when known (PipeWire's default sink). A sink with fewer channels than the
    /// file mixes them down after mpv, where the mix of a boosted 5.1 track would add up past the limiter's ceiling, so the
    /// boost brings it down to a stereo or mono output's channels ahead of its gain.
    public var outputChannels: Int? {
        didSet { if outputChannels != oldValue { applyAudioFilters() } }
    }

    /// Whether the sound runs through any filter, so it has to be decoded here rather than passed through to a receiver.
    public var filtersSound: Bool { !audioFilters.isEmpty || maximumVolume > 100 || lift != nil || audioMeter }

    /// Whether the master bus's level is metered, which the sound has to be decoded for: a bitstream that reaches the
    /// receiver untouched runs through no filter, so a player that passes this file through would rather leave the meter
    /// off than take the bitstream away.
    public var audioMeter: Bool = true {
        didSet { if audioMeter != oldValue { applyAudioFilters() } }
    }

    /// The master bus's level as mpv's meters last measured it, nil while no meter runs: no audio filter chain, a
    /// bitstream passed through untouched, or between files.
    public func readAudioLevels() -> AudioLevels? {
        var levels = kiln_audio_levels()
        guard kiln_video_audio_levels(handle, &levels), levels.available else { return nil }
        let channels = Int(levels.channels)
        return AudioLevels(
            peaks: Self.decibels(levels.peak, channels: channels),
            rms: Self.decibels(levels.rms, channels: channels),
            demand: levels.has_demand ? Self.decibels(levels.demand, channels: channels) : []
        )
    }

    /// The first `channels` of a C meter's values as floats: a fixed C array arrives in Swift as a tuple.
    nonisolated static func decibels(_ values: (Double, Double, Double, Double, Double, Double, Double, Double), channels: Int) -> [Float] {
        withUnsafeBytes(of: values) { buffer in
            buffer.bindMemory(to: Double.self).prefix(channels).map { Float($0) }
        }
    }

    /// The volume asked for, in percent, which `state` reports: mpv plays up to 100% of it, the boost's gain the rest.
    private var volume: Double = 100
    /// What the filters amplify by: Volume Boost's factor, and the lift of a quiet title in decibels, nil while none runs.
    private struct Gains: Equatable {
        var boost: Double = 1
        var lift: Double?
    }

    /// The `af` list mpv was last given and the gains in it. mpv rebuilds every filter from this list at a seek, a track
    /// change or a new file.
    private var writtenFilters: String?
    private var writtenGains = Gains()
    /// The gains in the running filters: the written list's, or newer ones they were moved to since.
    private var runningGains = Gains()
    private var restToken = 0

    /// How far a quiet title is lifted past full volume, in decibels, ahead of the limiter; nil runs neither the lift nor the
    /// loudness measurement it is decided from. A new lift of a running title glides in over a few hundredths of a second.
    public var lift: Double? {
        didSet {
            guard lift != oldValue else { return }
            guard let lift, oldValue != nil, writtenGains.lift != nil else {
                applyAudioFilters()
                return
            }
            runningGains.lift = lift
            commandLater(["af-command", "lift", "volume", Self.liftExpression(lift)])
        }
    }

    /// The loudness of what plays, in LUFS, over the last 0.4 and the last 3 seconds, before Volume Boost and the lift.
    /// Reported once for each `requestLoudness()`.
    public var onLoudness: ((_ momentary: Double, _ shortTerm: Double) -> Void)?

    /// Asks mpv how loud the title plays now, without waiting for the answer. Nothing comes while no lift runs, or while
    /// playback stands still.
    public func requestLoudness() {
        guard lift != nil, !state.isPaused, !state.isBuffering, !state.isSeeking else { return }
        kiln_video_request_loudness(handle)
    }

    /// Sets the volume without waiting for mpv, so a slider dragged or a wheel turned past 100% never holds up the
    /// pictures this thread draws.
    public func setVolume(_ volume: Double) {
        let level = min(max(volume, 0), maximumVolume).rounded()
        self.volume = level
        setLater("volume", String(format: "%.0f", min(level, 100)))
        applyAudioFilters()
        guard state.volume != level else { return }
        state.volume = level
        onStateChange?(state)
    }

    /// Brings mpv's filters to the sound's own and, while the volume may pass 100%, the boost after them. A change of the
    /// boost's gain alone goes to the running filter (`af-command`), which takes it from its next frame, sparing mpv a
    /// rebuild of the filters at every step of a drag. mpv forgets such a change when it rebuilds the filters from the
    /// list, so the list catches up once the volume rests half a second, and before anything that rebuilds them sooner.
    private func applyAudioFilters() {
        guard maximumVolume > 100, writtenGains.lift != nil || lift == nil, filterList(writtenGains) == writtenFilters else {
            writeFilters()
            return
        }
        let gain = Self.boostGain(volume: volume)
        guard gain != runningGains.boost else { return }
        runningGains.boost = gain
        commandLater(["af-command", "boost", "volume", Self.gainText(gain)])
        restToken += 1
        let token = restToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.restToken == token else { return }
                self.writeFiltersIfAhead()
            }
        }
    }

    /// Hands mpv the whole list for the volume and the lift now. mpv rebuilds only the filters whose settings changed, and
    /// the gains hold no samples, so a new gain in the list takes over without a gap.
    private func writeFilters() {
        let gains = Gains(boost: Self.boostGain(volume: volume), lift: lift)
        let list = filterList(gains)
        if list != writtenFilters {
            writtenFilters = list
            writtenGains = gains
            setLater("af", list)
        } else if maximumVolume > 100, gains.boost != runningGains.boost {
            commandLater(["af-command", "boost", "volume", Self.gainText(gains.boost)])
        }
        runningGains = gains
    }

    /// Sends the running gains into the list ahead of a request that may rebuild the filters from it. The list goes without
    /// waiting, like every change of the filters, so mpv applies them in the order they were made.
    private func writeFiltersIfAhead() {
        if runningGains != writtenGains { writeFilters() }
    }

    private func filterList(_ gains: Gains) -> String {
        var filters = audioFilters
        filters += Self.gainFilters(boost: maximumVolume > 100 ? gains.boost : nil, lift: gains.lift, outputChannels: outputChannels)
        if audioMeter { filters.append(Self.meterFilter) }
        return filters.joined(separator: ",")
    }

    /// How far the boost lets the volume go, in percent: quiet titles, an old film mixed far under the rest, need more than
    /// the level a sound carries itself, and the limiter is what makes the reach past 100% usable rather than a distortion
    /// control. 300% is 27 times the amplitude, +28.6 dB, which lifts a passage mixed at -30 dBFS to about -1 dBFS.
    nonisolated public static let boostCeiling: Double = 300

    /// The boost's gain for `volume` percent: past 100%, the cubic curve mpv's own volume follows below it, so a step sounds
    /// alike either side of 100%, and 300% is 27 times the amplitude.
    nonisolated static func boostGain(volume: Double) -> Double { pow(max(volume, 100) / 100, 3) }

    nonisolated static func gainText(_ gain: Double) -> String { String(format: "%.4f", gain) }

    /// The filters that amplify, none when neither Volume Boost nor the lift runs: a stereo or mono output's downmix, the
    /// loudness measurement the lift is decided from, the gains, the meter that shows what they asked for, then a lookahead
    /// limiter holding the peaks at -1 dBFS with a release that adapts to dense passages, where clipping would flatten the
    /// voices and leave their echo as loud as they are.
    nonisolated static func gainFilters(boost: Double?, lift: Double?, outputChannels: Int?) -> [String] {
        guard boost != nil || lift != nil else { return [] }
        var filters: [String] = []
        if let outputChannels, (1...2).contains(outputChannels) {
            filters.append("@downmix:lavfi=[aformat=channel_layouts=\(outputChannels == 1 ? "mono" : "mono|stereo")]")
        }
        if lift != nil { filters.append("@loudness:lavfi=[ebur128=metadata=1:framelog=quiet:dualmono=1,asetnsamples=n=\(liftBlock):p=0]") }
        if let boost { filters.append("@boost:lavfi=[volume=\(gainText(boost))]") }
        if let lift { filters.append("@lift:lavfi=[volume='\(liftExpression(lift))':eval=frame]") }
        filters.append("@demand:lavfi=[\(meterGraph)]")
        filters.append("@limiter:lavfi=[alimiter=limit=\(limiterCeiling):attack=5:release=150:asc=1:level=0]")
        return filters
    }

    /// The samples the lift's gain holds for before it moves on: 2.7 ms at 48 kHz. The loudness measurement, which hands on
    /// a tenth of a second at a time, cuts the sound into them, so the gain's own filter holds no samples.
    nonisolated private static let liftBlock = 128

    /// The lift's gain for ffmpeg's `volume` filter, evaluated for every block: at once when the filter starts, and from the
    /// gain it had when it was moved, a tenth of the way per block, so no step is heard.
    nonisolated static func liftExpression(_ decibels: Double) -> String {
        let gain = gainText(pow(10, decibels / 20))
        return "if(isnan(volume),\(gain),volume+(\(gain)-volume)*0.1)"
    }

    /// The meter that reads the master bus after everything the sound ran through, so a meter shows the level the output
    /// really leaves at while Volume Boost's limiter holds the peaks back.
    nonisolated static let meterFilter = "@meter:lavfi=[\(meterGraph)]"

    /// One astats block is exactly 1024 samples, 21.3 ms at 48 kHz: short enough that a peak never hides between two of a
    /// 60 fps meter's reads, and astats reports a level past 0 dBFS rather than clamping it, so the boost's demand shows.
    nonisolated static let meterGraph = "asetnsamples=n=1024:p=0,astats=metadata=1:reset=1:measure_perchannel=Peak_level+RMS_level:measure_overall=none"

    /// The level the boost's limiter holds the peaks at: -1 dBFS, room for the overshoot between samples.
    nonisolated static let limiterCeiling = 0.891

    public func setMuted(_ muted: Bool) { set("mute", muted ? "yes" : "no") }

    /// Selects audio track `id` (mpv's numbering, from 1), or turns audio off with nil.
    public func setAudioTrack(_ id: Int?) {
        set("aid", id.map(String.init) ?? "no")
        onAudioTrackChanged?()
    }

    /// Selects subtitle track `id` (mpv's numbering), or none.
    public func setSubtitleTrack(_ id: Int?) { set("sid", id.map(String.init) ?? "no") }

    /// Adds an external subtitle file or URL and selects it.
    public func addSubtitle(_ url: URL, title: String?) {
        command(["sub-add", url.absoluteString, "select", title ?? ""])
    }

    public func stop() { command(["stop"]) }

    /// Runs an mpv command, sending the boost's running gain into the filter list first when it moved on since: a seek or a
    /// new file rebuilds the filters from that list, and should mpv run the command before the list lands, the list then
    /// rebuilds the gain alone.
    @discardableResult
    public func command(_ arguments: [String]) -> Int32 {
        writeFiltersIfAhead()
        return withCArguments(arguments) { kiln_video_command(handle, $0) }
    }

    /// Sets an mpv property, sending the boost's running gain into the filter list first when it moved on since, as a change
    /// of the audio track or output rebuilds the filters from that list.
    @discardableResult
    public func set(_ property: String, _ value: String) -> Int32 {
        writeFiltersIfAhead()
        return kiln_video_set_property(handle, property, value)
    }

    /// Sends an mpv command without waiting for mpv to take it. A command that waits holds this thread for as long as
    /// mpv's core is itself waiting, which it does, a fifth of a second at a time, for a picture this thread has yet to draw.
    public func commandLater(_ arguments: [String]) {
        withCArguments(arguments) { kiln_video_command_async(handle, $0) }
    }

    private func withCArguments<Result>(_ arguments: [String], _ body: (UnsafeMutablePointer<UnsafePointer<CChar>?>) -> Result) -> Result {
        var pointers = arguments.map { strdup($0) } + [nil]
        defer { pointers.forEach { free($0) } }
        return pointers.withUnsafeMutableBufferPointer { buffer in
            buffer.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self, capacity: buffer.count) { body($0) }
        }
    }

    /// Renders the newest frame into `target` (a renderable FP16 texture); returns whether it drew.
    @discardableResult
    public func render(into target: Texture) -> Bool {
        hasNewFrame = false
        return kiln_video_render(handle, gpu.handle, target.handle)
    }

    /// Lets go of the newest frame without drawing it. mpv holds its next step until each frame is drawn or let go, and a
    /// later `render(into:)` still draws that frame.
    public func skipFrame() {
        hasNewFrame = false
        kiln_video_skip_frame(handle)
    }

    public func reportSwap() { kiln_video_report_swap(handle) }

    /// mpv brings a subsampled picture's colour planes up to the size of its brightness plane with its chroma upscaler
    /// (Lanczos by default) before it scales the picture into the view, a pass at the picture's full size. Shown at half
    /// its size or smaller, the picture's colour planes already hold as many samples as the view shows, so nothing that
    /// pass sharpens survives the shrinking: there a bilinear pass serves, which for 4K on a Steam Deck took most of mpv's
    /// GPU time and kept 60 fps titles near 40 fps. A picture shown larger keeps mpv's default.
    func fitChromaUpscaler(toWidth width: Int, height: Int) {
        guard state.videoWidth > 0, state.videoHeight > 0 else { return }
        let shrinking = Self.showsAtHalfOrLess(videoWidth: state.videoWidth, videoHeight: state.videoHeight, viewWidth: width, viewHeight: height)
        guard shrinking != chromaForShrinking else { return }
        chromaForShrinking = shrinking
        set("cscale", shrinking ? "bilinear" : "")
    }

    /// Whether a picture fitted into the view (as mpv fits it, whole and centred) shows at half its size or smaller.
    public nonisolated static func showsAtHalfOrLess(videoWidth: Int, videoHeight: Int, viewWidth: Int, viewHeight: Int) -> Bool {
        guard videoWidth > 0, videoHeight > 0 else { return false }
        let fit = min(Double(viewWidth) / Double(videoWidth), Double(viewHeight) / Double(videoHeight))
        return fit <= 0.5
    }

    /// Hears everything mpv has said until now, for a caller that cannot wait for the event loop to come round to it: `state` is old after
    /// anything kept this thread for a while. Asking mpv for a property instead would wait for its core, which may be waiting for this thread.
    public func catchUp() { poll() }

    private func poll() {
        guard !isShutDown else { return }
        let happened = kiln_video_poll(handle, &raw)
        if happened & UInt32(KILN_VIDEO_STATE) != 0 {
            var next = State()
            next.position = raw.position
            next.duration = raw.duration
            next.cachedSeconds = raw.cache_seconds
            next.volume = volume
            next.isPaused = raw.paused
            next.isBuffering = raw.buffering
            next.isSeeking = raw.seeking
            next.isMuted = raw.muted
            next.videoWidth = Int(raw.width)
            next.videoHeight = Int(raw.height)
            next.hardwareDecoder = withUnsafeBytes(of: raw.hwdec) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if next != state {
                let progressOnly = next.onlyProgressDiffers(from: state)
                state = next
                let now = Window.now()
                if !progressOnly || now - lastReport >= progressInterval {
                    lastReport = now
                    onStateChange?(next)
                }
            }
        }
        if happened & UInt32(KILN_VIDEO_LOUDNESS) != 0, raw.loudness_momentary.isFinite, raw.loudness_short_term.isFinite {
            onLoudness?(raw.loudness_momentary, raw.loudness_short_term)
        }
        if happened & UInt32(KILN_VIDEO_LOADED) != 0 { onEvent?(.loaded) }
        if happened & UInt32(KILN_VIDEO_SEEKED) != 0 {
            seekLanded()
            onEvent?(.seeked)
        }
        if happened & UInt32(KILN_VIDEO_ENDED) != 0 { onEvent?(.ended) }
        if happened & UInt32(KILN_VIDEO_FAILED) != 0 {
            onEvent?(.failed(withUnsafeBytes(of: raw.error) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }))
        }
        if happened & UInt32(KILN_VIDEO_FRAME) != 0 {
            hasNewFrame = true
            onFrame?()
        }
    }

    /// Stops playback and frees libmpv; the player cannot be used after.
    public func shutDown() {
        guard !isShutDown else { return }
        isShutDown = true
        loop?.remove(fd: kiln_video_wakeup_fd(handle))
        kiln_video_destroy(handle)
    }
}

/// The video picture: renders the player's frames into a texture at the view's pixel size and draws it fitted, with
/// black bars, in Kiln's linear light so HDR highlights pass through to the swapchain.
@MainActor
public final class VideoView: View {
    public let player: VideoPlayer
    private var texture: Texture?

    public init(player: VideoPlayer) {
        self.player = player
        super.init()
        player.onFrame = { [weak self] in self?.setNeedsDisplay() }
    }

    /// mpv draws into the whole view, bars included, so its own framing (zoom, pan, crop to fill, a forced shape, rotation)
    /// reaches the screen.
    public override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: .black)
        guard let window, player.state.videoWidth > 0, player.state.videoHeight > 0 else { return }
        let picture = bounds
        let pixels = context.transform.apply(picture)
        let width = max(Int(pixels.width.rounded()), 1)
        let height = max(Int(pixels.height.rounded()), 1)
        player.fitChromaUpscaler(toWidth: width, height: height)
        if texture?.width != width || texture?.height != height, texture == nil || sizeHeld(width, height) {
            texture = try? window.gpu.texture(width: width, height: height, format: .rgba16f, renderable: true)
            if let texture { player.render(into: texture) }
        } else if player.hasNewFrame, let texture {
            player.render(into: texture)
        }
        if let texture { context.image(texture, in: picture, srgb: false) }
    }

    private var wantedSize: (width: Int, height: Int, since: Double)?

    /// Whether the view has held a new size long enough to render at it. While a window edge is being dragged the size
    /// changes every frame, and a new texture each time would also make mpv rebuild its output at every size; the picture
    /// it has is scaled to the view meanwhile, and redrawn at the exact size once the size rests.
    private func sizeHeld(_ width: Int, _ height: Int) -> Bool {
        let now = Window.now()
        if wantedSize?.width != width || wantedSize?.height != height {
            wantedSize = (width, height, now)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                MainActor.assumeIsolated { self?.setNeedsDisplay() }
            }
            return false
        }
        return now - (wantedSize?.since ?? now) >= 0.25
    }
}
