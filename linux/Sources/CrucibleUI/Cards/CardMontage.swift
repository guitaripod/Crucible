import Foundation
import Kiln

/// The title a card plays scenes of while the viewer rests on it: a film or an episode, or a show or a season.
public struct CardMontage: Hashable, Sendable {
    public let id: String
    public let isSeries: Bool

    public init(id: String, isSeries: Bool) {
        self.id = id
        self.isSeries = isSeries
    }
}

/// How a montage of stills stands at one moment: the still in the frame, the one fading in over it, and where each has
/// drifted to.
public struct MontagePose: Sendable {
    public struct Layer: Sendable {
        public let still: Int
        public let zoom: Float
        public let pan: Float
        public let opacity: Float

        public init(still: Int, zoom: Float, pan: Float, opacity: Float) {
            self.still = still
            self.zoom = zoom
            self.pan = pan
            self.opacity = opacity
        }
    }

    public let layers: [Layer]
    public init(layers: [Layer]) { self.layers = layers }
}

/// The moving montage a server cut, as a texture that holds its newest frame.
@MainActor
public protocol MontageFilm: AnyObject {
    /// The newest frame; nil before the first one, or once the film plays for another card.
    func frame(in window: Window) -> Texture?
}

/// Where montages come from: the app fetches the scenes and plays the film, the card only draws them.
@MainActor
public protocol MontageSource: AnyObject {
    /// Brings the scenes of `montage` to `slot` once the viewer has rested there for a moment.
    func rest(on montage: CardMontage, for slot: MontageSlot, in window: Window)
    /// The viewer left: nothing more is fetched, and the film stops.
    func leave()
    func pose(at elapsed: Double, count: Int) -> MontagePose
    var entrance: Float { get }
    var exit: Float { get }
    var longest: Double { get }
}

/// The scenes over one view's artwork: they start when the viewer rests on the view, stills first and then the film, and
/// give the artwork back when they leave. Only one view plays at a time.
@MainActor
public final class MontageSlot {
    /// The app's source; without one no card plays anything.
    public static var source: MontageSource?
    private static weak var active: MontageSlot?

    /// How visible the owner's hover buttons are: they step aside once the pointer has lain still over running scenes.
    private(set) var chrome = Animated(1)
    private var presence = Animated(0)
    private var filmPresence = Animated(0)
    private var montage: CardMontage?
    private var stills: [Texture] = []
    private var film: MontageFilm?
    private var filmFrame: Texture?
    private var zoom: Float = 1
    private var elapsed = 0.0
    private var appearedAt = 0.0
    private var drawnAt = 0.0
    private var movedAt = 0.0
    private var stillness: Task<Void, Never>?
    private weak var owner: View?

    /// How long the pointer lies still before the hover buttons step aside.
    private static let pointerRest = 1.2
    /// A view that has not been drawn for this long is under another screen, where nobody watches.
    private static let unseen = 1.0

    init(owner: View) {
        self.owner = owner
    }

    /// The scenes are over the artwork, or on their way in or out.
    var isPlaying: Bool { presence.value > 0 || presence.target > 0 }
    /// How much of the artwork the scenes cover now, from 0 to 1.
    var coverage: Float { presence.value }
    /// Something is fading, which wants every frame.
    var isSettling: Bool { presence.isAnimating || filmPresence.isAnimating || chrome.isAnimating }

    func begin(_ montage: CardMontage) {
        guard montage != self.montage, let source = Self.source, let window = owner?.window, !Animation.reduceMotion else { return }
        if Self.active !== self { Self.active?.end() }
        end()
        self.montage = montage
        Self.active = self
        source.rest(on: montage, for: self, in: window)
    }

    func end() {
        guard montage != nil else { return }
        montage = nil
        if Self.active === self {
            Self.active = nil
            Self.source?.leave()
        }
        film = nil
        stillness?.cancel()
        stillness = nil
        chrome.set(1, animation: .timed(duration: 0.14, curve: .easeOut))
        presence.set(0, animation: .timed(duration: Self.source?.exit ?? 0, curve: .easeOut))
        owner?.startAnimating()
    }

    /// The stills arrived for the montage the slot waits for; `zoom` puts the black bars they share outside the card.
    public func show(_ stills: [Texture], zoom: Float, of montage: CardMontage) {
        guard montage == self.montage, !stills.isEmpty else { return }
        self.stills = stills
        self.zoom = zoom
        elapsed = 0
        filmFrame = nil
        filmPresence.reset(0)
        appear()
    }

    /// The film's first frame is ready.
    public func show(_ film: MontageFilm, of montage: CardMontage) {
        guard montage == self.montage else { return }
        self.film = film
        if presence.target == 0 {
            stills = []
            zoom = 1
            elapsed = 0
            filmPresence.reset(1)
            appear()
        } else {
            filmPresence.set(1, animation: .timed(duration: Self.source?.entrance ?? 0, curve: .easeInOut))
            owner?.startAnimating()
        }
    }

    /// The film has a new frame; returns whether it will be drawn, so a frame nobody sees is let go.
    public func filmMoved() -> Bool {
        guard film != nil, let owner, owner.window != nil, Window.now() - drawnAt < Self.unseen else { return false }
        owner.setNeedsDisplay()
        return true
    }

    /// The pointer moved over the owner: its buttons come back, and go again once it has lain still.
    func pointerMoved() {
        movedAt = Window.now()
        guard isPlaying else { return }
        if chrome.target < 1 {
            chrome.set(1, animation: .timed(duration: 0.14, curve: .easeOut))
            owner?.startAnimating()
        }
        awaitStillness()
    }

    private func appear() {
        drawnAt = Window.now()
        if presence.target == 0 { appearedAt = drawnAt }
        presence.set(1, animation: .timed(duration: Self.source?.entrance ?? 0, curve: .easeInOut))
        owner?.startAnimating()
        awaitStillness()
    }

    private func awaitStillness() {
        guard stillness == nil else { return }
        stillness = Task { [weak self] in
            while let self, !Task.isCancelled {
                let left = self.movedAt + Self.pointerRest - Window.now()
                guard left > 0 else { break }
                try? await Task.sleep(for: .seconds(left))
            }
            guard let self, !Task.isCancelled else { return }
            self.stillness = nil
            guard self.isPlaying else { return }
            self.chrome.set(0, animation: .timed(duration: 0.4, curve: .easeInOut))
            self.owner?.window?.hideTooltip()
            self.owner?.startAnimating()
        }
    }

    /// Advances the scenes; true while the owner has to be drawn again. Once the film covers the stills its own frames ask.
    func advance(_ dt: Float) -> Bool {
        let settling = [presence.advance(dt), filmPresence.advance(dt), chrome.advance(dt)].contains(true)
        guard isPlaying else {
            if !stills.isEmpty { stills = [] }
            filmFrame = nil
            return settling
        }
        elapsed += Double(dt)
        if montage != nil, Window.now() - drawnAt > Self.unseen { end() }
        return settling || filmPresence.value < 1
    }

    func draw(in art: Rect, radius: Float, context: inout DrawContext) {
        guard isPlaying, let owner, let window = owner.window, let source = Self.source else { return }
        let now = Window.now()
        if montage != nil, now - appearedAt > source.longest { DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.end() } } }
        drawnAt = now
        if let film, let frame = film.frame(in: window) { filmFrame = frame }
        context.faded(presence.value) { faded in
            if !stills.isEmpty, filmPresence.value < 1 || filmFrame == nil {
                for layer in source.pose(at: elapsed, count: stills.count).layers where layer.opacity > 0 {
                    faded.image(stills[layer.still], in: art, radius: radius, opacity: layer.opacity, zoom: zoom * layer.zoom, pan: layer.pan)
                }
            }
            if let filmFrame {
                faded.image(filmFrame, in: art, radius: radius, opacity: filmPresence.value, srgb: false, zoom: zoom)
            }
        }
    }
}
