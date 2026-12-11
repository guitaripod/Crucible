import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// The YouTube page's moving backdrop: a moment after the pointer or focus rests on a video, a muted preview of it fades in
/// behind the hero, from the moment its viewers replay most (`WebPreviewMoment`), or a broadcast from its live edge. It
/// plays for a while and fades back to the thumbnail, and it stops the moment the viewer moves on, scrolls the hero away
/// or opens something. One player is kept for the page, made on the first preview; it asks yt-dlp the same question the
/// player will, so a video previewed opens at once.
@MainActor
final class WebFeedPreview {
    /// Draw the backdrop again: a frame arrived or the fade moved.
    var onRedraw: (() -> Void)?
    /// How visible the preview is now, from 0 to 1.
    private(set) var opacity = Animated(0)
    private(set) var entry: WebEntry?

    private var slot: WebShortSlot?
    private var dwell: Task<Void, Never>?
    private var ending: Task<Void, Never>?
    private var isShown = false

    /// How long the viewer rests on a video before it starts, and how long it plays.
    private static let restBeforeStart: Duration = .milliseconds(900)
    private static let playsFor: Duration = .seconds(40)
    /// The tallest picture a preview fetches: it sits behind scrims, and the page must stay quick.
    private static let tallest = 1080

    /// Whether the viewer has previews on.
    static var isEnabled: Bool { WebSettings.previewsVideos }

    private final class Weak {
        weak var preview: WebFeedPreview?
        init(_ preview: WebFeedPreview) { self.preview = preview }
    }

    private static var all: [Weak] = []

    init() {
        Self.all.removeAll { $0.preview == nil }
        Self.all.append(Weak(self))
    }

    /// Frees every preview's player, as the app quits: libmpv must be gone before the GPU it renders on.
    static func shutDownAll() {
        for preview in all.compactMap(\.preview) { preview.tearDown() }
        all.removeAll()
    }

    /// The viewer rested on `entry`: starts its preview after a moment, sized for `pane` (the backdrop, in pixels, as it
    /// is when the preview starts).
    func rest(on entry: WebEntry?, in window: Window?, pane: @escaping @MainActor () -> (width: Int, height: Int)) {
        guard let entry, entry.kind == .video, !entry.isShort, !entry.isUpcoming, Self.isEnabled, let window else {
            stop()
            return
        }
        if entry.id == self.entry?.id, slot?.entry != nil || dwell != nil { return }
        stop()
        self.entry = entry
        dwell = Task { [weak self, weak window] in
            try? await Task.sleep(for: Self.restBeforeStart)
            guard let self, let window, !Task.isCancelled, self.entry?.id == entry.id else { return }
            self.dwell = nil
            self.start(entry, in: window, pane: pane())
        }
    }

    /// Fades the preview out and lets go of its video.
    func stop() {
        dwell?.cancel()
        dwell = nil
        ending?.cancel()
        ending = nil
        entry = nil
        hide()
    }

    /// Lets go of the player itself, as the page leaves the window.
    func tearDown() {
        stop()
        slot?.shutDown()
        slot = nil
        opacity.reset(0)
    }

    /// Advances the fade; true while it moves.
    func advance(_ dt: Float) -> Bool {
        let moving = opacity.advance(dt)
        if !moving, opacity.value <= 0.001, !isShown, slot?.entry != nil, entry == nil { slot?.clear() }
        return moving
    }

    /// Draws the newest frame into `bounds`, as wide as the backdrop and from its top, the way the thumbnail lies.
    func draw(in bounds: Rect, context: inout DrawContext, window: Window) -> Bool {
        guard let slot, slot.hasPicture || slot.phase == .open else { return false }
        let height = (bounds.width * 9 / 16).rounded()
        let rect = Rect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: max(height, bounds.height * 0.6))
        return slot.draw(in: rect, radius: 0, opacity: 1, context: &context, window: window)
    }

    private func start(_ entry: WebEntry, in window: Window, pane: (width: Int, height: Int)) {
        guard let slot = slot ?? makeSlot(in: window) else { return }
        slot.assign(entry, at: 0)
        slot.startPosition = { WebPreviewMoment.start(of: $0) }
        slot.repeats = false
        slot.plays = true
        slot.open(in: window, pane: (pane.width, min(pane.height, Self.tallest)))
        MidgarLog.notice("Previewing a web video on the YouTube page", category: .playback)
        ending = Task { [weak self] in
            try? await Task.sleep(for: Self.playsFor)
            guard let self, !Task.isCancelled, self.entry?.id == entry.id else { return }
            self.hide()
        }
    }

    private func makeSlot(in window: Window) -> WebShortSlot? {
        guard let loop = window.loop, let made = try? WebShortSlot(gpu: window.gpu, loop: loop) else { return nil }
        made.player.setLater("mute", "yes")
        made.player.setLater("aid", "no")
        made.player.setLater("sid", "no")
        made.onChange = { [weak self] slot in self?.changed(slot) }
        made.onEnded = { [weak self] _ in self?.hide() }
        made.onFrame = { [weak self] _ in
            guard let self, self.isShown || self.opacity.value > 0.001 else { return false }
            self.onRedraw?()
            return true
        }
        slot = made
        return made
    }

    private func changed(_ slot: WebShortSlot) {
        switch slot.phase {
        case .open where entry != nil && slot.entry?.id == entry?.id:
            show()
        case .failed:
            hide()
        default:
            break
        }
    }

    private func show() {
        guard !isShown else { return }
        isShown = true
        opacity.set(1, animation: .timed(duration: 0.8, curve: .easeInOut))
        onRedraw?()
    }

    private func hide() {
        slot?.plays = false
        guard isShown || opacity.target > 0 else { return }
        isShown = false
        opacity.set(0, animation: .timed(duration: 0.5, curve: .easeInOut))
        onRedraw?()
    }
}
