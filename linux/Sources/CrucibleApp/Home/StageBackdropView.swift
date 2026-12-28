import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// What lies behind Home (`TVStageBackdrop`): the featured title's own light over the whole window, and its picture at the
/// top, reaching from the trailing edge until it dissolves under the words. `show` waits out quick moves between cards;
/// scrolling takes the picture away as the shelves come over it and leaves the light. On a light page the stage stays a dark
/// one with an edge at its foot, since logos and pictures are made for the dark, and leaves with the rows.
@MainActor
final class StageBackdropView: View {
    struct Subject: Hashable {
        var picture: ArtworkSource?
        var light: TitleLight?
    }

    /// One title behind the page: its light fades in over the last one's, its picture as the last one's fades out.
    private struct Scene {
        var picture: Texture?
        var wash: Texture?
        /// The dark ground of a light page's stage.
        var ground: Texture?
        var light = Animated(0)
        var presence = Animated(0)
    }

    /// How far down the page has scrolled.
    var scrolled: Float = 0 { didSet { if scrolled != oldValue { setNeedsDisplay() } } }
    /// How tall the hero's room is, which is all a light page gives the stage.
    var stageHeight: Float = 0 { didSet { if stageHeight != oldValue { setNeedsLayout() } } }
    /// The page's colour at its top, for what fades into it there; nil while no title lights it.
    var onLight: ((Color?) -> Void)?

    private var scenes: [Scene] = []
    private var requested: Subject?
    private var shown: (subject: Subject, isDark: Bool, room: Size)?
    private var pending: Task<Void, Never>?

    private var isDark: Bool { Theme.current.palette.appearance == .dark }

    /// The picture's room: most of the width of a wide window and all of a narrow one, never so tall that the rows under the
    /// hero lie on it whole.
    private var room: Rect {
        let width = bounds.width > bounds.height * 1.25 ? bounds.width * 0.8 : bounds.width
        let height = min(width * 9 / 16, isDark ? bounds.height * 0.8 : stageHeight)
        return Rect(x: bounds.width - width, y: 0, width: width.rounded(), height: height.rounded())
    }

    func show(_ subject: Subject?, immediate: Bool = false) {
        guard subject != requested else { return }
        requested = subject
        load(after: immediate ? 0 : Durations.backdropDebounce)
    }

    override func didMoveToWindow() { keepUp() }

    override func layoutSubviews() { keepUp() }

    /// Loads what was asked for before there was a window to load it for, and again once a resize or a change of theme has
    /// left the picture on screen the wrong one.
    private func keepUp() {
        guard window != nil, !bounds.isEmpty, let requested else { return }
        guard let shown else { return load(after: 0) }
        guard shown.subject == requested, shown.isDark != isDark || shown.room != room.size else { return }
        load(after: shown.isDark != isDark ? 0 : 0.2)
    }

    private func load(after wait: Double) {
        pending?.cancel()
        pending = Task { [weak self] in
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            guard !Task.isCancelled, let self else { return }
            await self.load(self.requested)
        }
    }

    private func load(_ subject: Subject?) async {
        guard let subject else {
            shown = nil
            turn(to: Scene())
            onLight?(nil)
            return
        }
        guard let window, let store = window.images, !bounds.isEmpty, stageHeight > 0 else { return }
        let isDark = isDark
        let room = room.size
        var texture: Texture?
        var light = subject.light
        if let request = subject.picture?.request(
            pixelWidth: Int((room.width * window.scale).rounded(.up)), pixelHeight: Int((room.height * window.scale).rounded(.up)),
            treatment: StageTreatment.picture
        ) {
            texture = await store.load(request)
            guard !Task.isCancelled, requested == subject else { return }
            guard texture != nil else { return requested = nil }
            light = light ?? StageTreatment.light(from: store.reading(for: request))
        }
        shown = (subject, isDark, room)
        let wash = light?.wash(dark: isDark)
        let ground = isDark ? nil : (light ?? .plain(Self.unlit)).wash(dark: true)
        turn(to: Scene(picture: texture, wash: wash.flatMap { Self.texture(of: $0, gpu: window.gpu) }, ground: ground.flatMap { Self.texture(of: $0, gpu: window.gpu) }))
        onLight?(wash.map { Self.color($0.shade(x: 0.5, y: 0)) })
    }

    private func turn(to scene: Scene) {
        var scene = scene
        for index in scenes.indices { scenes[index].presence.set(0, animation: .backdrop) }
        scene.light.set(1, animation: .backdrop)
        scene.presence.set(1, animation: .backdrop)
        scenes.append(scene)
        startAnimating()
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        var moving = false
        for index in scenes.indices {
            if scenes[index].light.advance(dt) { moving = true }
            if scenes[index].presence.advance(dt) { moving = true }
        }
        if !moving, scenes.count > 1 { scenes.removeFirst(scenes.count - 1) }
        setNeedsDisplay()
        return moving
    }

    override func draw(_ context: inout DrawContext) {
        let canvas = Theme.current.palette.canvas
        context.fill(bounds, color: canvas)
        for scene in scenes {
            if let wash = scene.wash {
                context.image(wash, in: bounds, opacity: scene.light.value)
            } else {
                context.fill(bounds, color: canvas.withAlpha(scene.light.value))
            }
        }
        if isDark {
            drawPictures(opacity: 1 - min(max(scrolled / max(stageHeight * 0.8, 1), 0), 1), context: &context)
        } else if scrolled < stageHeight {
            context.transformed(scale: 1, about: Point(x: 0, y: 0), translation: Point(x: 0, y: -scrolled)) { inner in drawStage(&inner) }
        }
    }

    private func drawStage(_ context: inout DrawContext) {
        let radius = Theme.current.metrics.tv(44)
        let stage = Rect(x: 0, y: -radius, width: bounds.width, height: stageHeight + radius)
        for scene in scenes {
            guard let ground = scene.ground else { continue }
            context.image(ground, in: stage, radius: radius, opacity: scene.light.value)
        }
        drawPictures(opacity: 1, context: &context)
    }

    private func drawPictures(opacity: Float, context: inout DrawContext) {
        guard opacity > 0.001 else { return }
        for scene in scenes {
            guard let picture = scene.picture else { continue }
            context.image(picture, in: room, opacity: scene.presence.value * opacity)
        }
    }

    private static let unlit = TitleLight.Shade(red: 0.14, green: 0.13, blue: 0.13)

    private static func color(_ shade: TitleLight.Shade) -> Color {
        func byte(_ value: Double) -> UInt32 { UInt32((min(max(value, 0), 1) * 255).rounded()) }
        return Color(hex: byte(shade.red) << 16 | byte(shade.green) << 8 | byte(shade.blue))
    }

    /// A light as a small picture to stretch over the window, in half floats so that no step between its colours shows.
    private static func texture(of light: TitleLight, gpu: GPU) -> Texture? {
        let width = 48, height = 27
        var pixels: [Float16] = []
        pixels.reserveCapacity(width * height * 4)
        for row in 0..<height {
            for column in 0..<width {
                let shade = light.shade(x: Double(column) / Double(width - 1), y: Double(row) / Double(height - 1))
                pixels += [shade.red, shade.green, shade.blue].map { Float16(linear($0)) } + [1]
            }
        }
        guard let texture = try? gpu.texture(width: width, height: height, format: .rgba16f, renderable: false) else { return nil }
        return pixels.withUnsafeBytes { texture.upload($0.baseAddress!, rowBytes: width * 8) } ? texture : nil
    }

    private static func linear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
}
