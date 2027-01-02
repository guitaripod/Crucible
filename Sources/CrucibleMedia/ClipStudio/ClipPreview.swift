import AVFoundation
import CrucibleCore
import Foundation
import MidgarCore

/// What the editor shows of a clip, drawn from the same recipe as the finished file. Two players stand behind one picture: one
/// with the title at the quality it will be sent in, and one with reels in which every frame is a key frame. The second is on
/// screen while a finger moves through the scene, and the first takes over, at the same frame, when it stops.
@MainActor
package final class ClipPreview {
    package let full = AVPlayer()
    package let quick = AVPlayer()

    /// Whether the reels are on screen rather than the title itself.
    package private(set) var showsQuick = false { didSet { if showsQuick != oldValue { onSwitch?() } } }
    package var onSwitch: (() -> Void)?
    /// Where the clip is playing, in seconds into the title.
    package var onTime: ((Double) -> Void)?
    package var onPlaying: ((Bool) -> Void)?
    /// The title's first frame can be shown.
    package var onReady: (() -> Void)?
    package var onFailure: ((any Error) -> Void)?

    package private(set) var position: Double
    package private(set) var isPlaying = false { didSet { if isPlaying != oldValue { onPlaying?(isPlaying) } } }
    package private(set) var material: ClipMaterial?
    package private(set) var range: ClosedRange<Double>

    /// The most the shorter side of the picture measures, in pixels: enough for the screen, less than the file.
    private let sharpness: Double
    private static let quickSharpness = 360.0

    private var recipe = ClipRecipe()
    private var picture = ClipPicture()
    private var words: ClipWords
    private var fullBox: ClipPainterBox?
    private var quickBox: ClipPainterBox?
    private var reels: [ClipReel] = []
    private var quickOrigin = 0.0
    private var quickRange: [ClosedRange<Double>] = []
    private var hasStaleReels = false
    private var isScrubbing = false
    /// Fingers are on the picture. Only the player on screen is drawn again for every move; the other catches up when they leave.
    package var isPlacing = false {
        didSet { if oldValue, !isPlacing { redraw() } }
    }
    private var chase: Chase?
    private var settling: Task<Void, Never>?
    private var ready: NSKeyValueObservation?
    private var clock: Any?
    private var ending: (any NSObjectProtocol)?
    private var scrubTimes: [Double] = []
    private var drawnBefore = 0

    package init(at position: Double, range: ClosedRange<Double>, words: ClipWords, sharpness: Double) {
        self.position = position
        self.range = range
        self.words = words
        self.sharpness = sharpness
        for player in [full, quick] {
            player.automaticallyWaitsToMinimizeStalling = false
            player.allowsExternalPlayback = false
        }
        quick.isMuted = true
        full.actionAtItemEnd = .pause
        clock = full.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated { self?.ticked(time) }
        }
    }

    /// Stops both players for good.
    package func close() {
        pause()
        settling?.cancel()
        if let clock { full.removeTimeObserver(clock) }
        clock = nil
        if let ending { NotificationCenter.default.removeObserver(ending) }
        ending = nil
        ready = nil
        full.replaceCurrentItem(with: nil)
        quick.replaceCurrentItem(with: nil)
    }

    // MARK: - What there is

    /// Lets go of the scene for another one on its way, the last picture left standing until that is here.
    package func empty(at position: Double, range: ClosedRange<Double>) {
        pause()
        settling?.cancel()
        (ready, chase, material, fullBox, quickBox) = (nil, nil, nil, nil, nil)
        (reels, quickRange) = ([], [])
        hasStaleReels = false
        isScrubbing = false
        self.position = position
        self.range = range
    }

    /// Takes up the title itself, as far as it is here. A clip that plays goes on from where it was.
    package func show(_ material: ClipMaterial) {
        let goesOn = isPlaying
        self.material = material
        let box = ClipPainterBox(painter(begins: material.origin, sharpness: sharpness, frame: material.frameSize))
        fullBox = box
        let item = AVPlayerItem(asset: material.composition)
        item.videoComposition = box.videoComposition(duration: material.composition.duration, frameRate: nil)
        item.audioTimePitchAlgorithm = .spectral
        full.replaceCurrentItem(with: item)
        if let ending { NotificationCenter.default.removeObserver(ending) }
        ending = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.startOver() }
        }
        ready = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            guard item.status != .unknown else { return }
            Task { @MainActor in self?.opened(item, goesOn: goesOn) }
        }
        markEnd()
    }

    /// The title can be shown, or never will be. The word on a file that another has replaced since comes too late to matter.
    private func opened(_ item: AVPlayerItem, goesOn: Bool) {
        guard let material, full.currentItem === item, ready != nil else { return }
        ready = nil
        guard item.status == .readyToPlay else {
            onFailure?(item.error ?? ClipMaterialError.noPicture)
            return
        }
        full.seek(to: material.time(at: position), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if goesOn, self.isPlaying { self.full.rate = Float(self.recipe.speed.rawValue) }
                self.onReady?()
            }
        }
    }

    /// Takes up the reels made so far, between two drags so the picture never blinks under a finger.
    package func show(_ reels: [ClipReel], picture: ClipPicture) {
        self.reels = reels
        if picture != self.picture {
            self.picture = picture
            redraw()
        }
        if isScrubbing { hasStaleReels = true } else { loadReels() }
    }

    private func loadReels() {
        hasStaleReels = false
        guard let first = reels.first else { return }
        quickOrigin = first.range.lowerBound
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: 1) else { return }
        var covered: [ClosedRange<Double>] = []
        for reel in reels {
            guard let source = reel.asset.tracks(withMediaType: .video).first else { continue }
            let start = max(CMTime(seconds: reel.range.lowerBound - quickOrigin, preferredTimescale: 90_000), track.timeRange.isValid ? track.timeRange.end : .zero)
            guard (try? track.insertTimeRange(source.timeRange, of: source, at: start)) != nil else { continue }
            covered.append(reel.range)
        }
        guard let size = track.segments.isEmpty ? nil : track.naturalSize, size.width > 0 else { return }
        quickRange = covered
        let box = ClipPainterBox(painter(begins: quickOrigin, sharpness: Self.quickSharpness, frame: size))
        quickBox = box
        let item = AVPlayerItem(asset: composition)
        item.videoComposition = box.videoComposition(duration: composition.duration, frameRate: nil)
        quick.replaceCurrentItem(with: item)
        quick.seek(to: CMTime(seconds: max(position - quickOrigin, 0), preferredTimescale: 90_000), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func isOnReel(_ seconds: Double) -> Bool {
        quick.currentItem?.status == .readyToPlay && quickRange.contains { $0.lowerBound - 0.05 <= seconds && seconds <= $0.upperBound + 0.05 }
    }

    // MARK: - How it looks

    package func draw(_ recipe: ClipRecipe, words: ClipWords) {
        guard recipe != self.recipe || words != self.words else { return }
        let changesSpeed = recipe.speed != self.recipe.speed
        self.recipe = recipe
        self.words = words
        redraw()
        if changesSpeed, isPlaying { full.rate = Float(recipe.speed.rawValue) }
    }

    package func trim(_ range: ClosedRange<Double>) {
        guard range != self.range else { return }
        self.range = range
        markEnd()
        if recipe.zooms { redraw() }
    }

    /// Hands both players their new painter. A playing one picks it up with its next frame; a still one is asked to draw again.
    private func redraw() {
        if let fullBox, let material {
            let size = fullBox.painter.size
            fullBox.painter = painter(begins: material.origin, sharpness: sharpness, frame: material.frameSize)
            if fullBox.painter.size != size || (!isPlaying && !(isPlacing && showsQuick)) {
                full.currentItem?.videoComposition = fullBox.videoComposition(duration: material.composition.duration, frameRate: nil)
            }
        }
        if !isPlacing || showsQuick, let quickBox, let item = quick.currentItem, let size = item.asset.tracks(withMediaType: .video).first?.naturalSize {
            quickBox.painter = painter(begins: quickOrigin, sharpness: Self.quickSharpness, frame: size)
            item.videoComposition = quickBox.videoComposition(duration: item.asset.duration, frameRate: nil)
        }
    }

    private var drawnWords: (recipe: ClipRecipe, words: ClipWords, width: Int, overlays: [ClipOverlay])?

    private func painter(begins: Double, sharpness: Double, frame: CGSize) -> ClipPainter {
        let layout = ClipLayout(recipe: recipe, frameWidth: frame.width, frameHeight: frame.height, picture: picture, shortSide: sharpness)
        return ClipPainter(layout: layout, recipe: recipe, range: range, overlays: overlays(for: layout, isQuick: sharpness == Self.quickSharpness), begins: begins, pace: 1)
    }

    /// The words on the clip, drawn once for the sharp picture and scaled down for the quick one.
    private func overlays(for layout: ClipLayout, isQuick: Bool) -> [ClipOverlay] {
        if let drawnWords, drawnWords.words == words, Self.writesTheSame(drawnWords.recipe, recipe), isQuick || drawnWords.width == layout.width {
            let scale = CGFloat(layout.width) / CGFloat(drawnWords.width)
            return scale == 1 ? drawnWords.overlays : drawnWords.overlays.map { $0.scaled(by: scale) }
        }
        let overlays = words.overlays(recipe: recipe, layout: layout, range: -Double.greatestFiniteMagnitude...Double.greatestFiniteMagnitude)
        drawnWords = (recipe, words, layout.width, overlays)
        return overlays
    }

    private static func writesTheSame(_ recipe: ClipRecipe, _ other: ClipRecipe) -> Bool {
        recipe.shape == other.shape && recipe.words == other.words && recipe.showsTitle == other.showsTitle && recipe.showsSubtitles == other.showsSubtitles
    }

    // MARK: - Playing

    package func toggle() { isPlaying ? pause() : play() }

    package func play() {
        guard let material else { return }
        settling?.cancel()
        isScrubbing = false
        if position < range.lowerBound - 0.01 || position >= range.upperBound - 0.1 { position = range.lowerBound }
        isPlaying = true
        markEnd()
        full.seek(to: material.time(at: position), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.showsQuick = false
                self.full.rate = Float(self.recipe.speed.rawValue)
            }
        }
    }

    package func pause() {
        full.pause()
        isPlaying = false
    }

    private func markEnd() {
        guard let material else { return }
        full.currentItem?.forwardPlaybackEndTime = material.time(at: range.upperBound)
    }

    private func startOver() {
        guard isPlaying, let material else { return }
        guard material.range.overlaps(range) else { return pause() }
        position = range.lowerBound
        onTime?(position)
        full.seek(to: material.time(at: position), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.full.rate = Float(self.recipe.speed.rawValue)
            }
        }
    }

    private func ticked(_ time: CMTime) {
        guard isPlaying, full.rate != 0, let material else { return }
        position = min(max(material.titleSeconds(at: time), range.lowerBound), range.upperBound)
        onTime?(position)
    }

    // MARK: - Scrubbing

    private struct Chase {
        let player: AVPlayer
        var target: Double
        var wanted: Double
        var since: ContinuousClock.Instant
    }

    /// Shows the frame at `seconds`. Only one seek is ever under way; the newest place is looked up as soon as it has landed.
    package func scrub(to seconds: Double) {
        if !isScrubbing {
            pause()
            settling?.cancel()
            isScrubbing = true
            scrubTimes = []
            drawnBefore = drawn
        }
        position = seconds
        let onReel = isOnReel(seconds)
        if onReel || material != nil { showsQuick = onReel }
        guard let player = onReel ? quick : material == nil ? nil : full else { return }
        if var chase, chase.player === player {
            chase.wanted = seconds
            self.chase = chase
            return
        }
        chase = Chase(player: player, target: seconds, wanted: seconds, since: .now)
        seek(player, to: seconds)
    }

    private func seek(_ player: AVPlayer, to seconds: Double) {
        let place = player === quick ? CMTime(seconds: max(seconds - quickOrigin, 0), preferredTimescale: 90_000) : material?.time(at: seconds) ?? .zero
        player.seek(to: place, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.landed(player) }
        }
    }

    private func landed(_ player: AVPlayer) {
        guard var chase, chase.player === player else { return }
        let now = ContinuousClock.now
        if scrubTimes.count < 4000 { scrubTimes.append((now - chase.since).seconds * 1000) }
        guard chase.wanted != chase.target else {
            self.chase = nil
            return
        }
        chase.target = chase.wanted
        chase.since = now
        self.chase = chase
        seek(player, to: chase.target)
    }

    /// The finger has left: brings the title itself to the same frame and swaps it in once it is there.
    package func settle() {
        guard isScrubbing else { return }
        isScrubbing = false
        noteScrubbing()
        if hasStaleReels, !showsQuick { loadReels() }
        guard let material else { return }
        let place = position
        settling?.cancel()
        settling = Task { [weak self] in
            guard let self else { return }
            let landed = await full.seek(to: material.time(at: place), toleranceBefore: .zero, toleranceAfter: .zero)
            try? await Task.sleep(for: .milliseconds(60))
            guard landed, !Task.isCancelled, !isScrubbing else { return }
            showsQuick = false
            if hasStaleReels { loadReels() }
        }
    }

    package var drawn: Int { (fullBox?.drawn ?? 0) + (quickBox?.drawn ?? 0) }

    /// Writes down how fast frames followed the finger, which is what tells a slow device or title apart afterwards.
    private func noteScrubbing() {
        guard scrubTimes.count > 5 else { return }
        let sorted = scrubTimes.sorted()
        let median = sorted[sorted.count / 2]
        let slow = sorted[min(sorted.count * 95 / 100, sorted.count - 1)]
        MidgarLog.notice("Clip: scrubbed through \(sorted.count) places, \(drawn - drawnBefore) frames drawn, median \(String(format: "%.1f", median)) ms, p95 \(String(format: "%.1f", slow)) ms, \(showsQuick ? "reels" : "title")", category: .playback)
    }
}
