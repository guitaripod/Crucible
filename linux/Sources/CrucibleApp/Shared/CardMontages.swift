import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// Brings a card the scenes of its title: the stills from the server's preview index, decoded beside the main thread, then
/// the film Crucible Server cut, in one muted player every card shares.
@MainActor
final class CardMontages: MontageSource {
    static let shared = CardMontages()

    /// The session the cards belong to.
    var api: APIClient?

    private let director = MontageDirector()
    private var reel: MontageReelPlayer?
    private var preparing: Task<Void, Never>?

    var entrance: Float { Float(MontageMotion.entrance) }
    var exit: Float { Float(MontageMotion.exit) }
    var longest: Double { MontageMotion.longest }

    func rest(on montage: CardMontage, for slot: MontageSlot, in window: Window) {
        guard let api else { return }
        let subject = MontageSubject(id: montage.id, kind: montage.isSeries ? .series : .single)
        director.rest(on: subject, api: api, savesPower: NetworkConditions.savesPower) { [weak self, weak slot, weak window] arrival in
            guard let self, let slot, let window else { return }
            switch arrival {
            case .stills(let pictures): self.prepare(pictures, of: montage, for: slot, in: window)
            case .moving(let file): self.play(file, of: montage, for: slot, in: window)
            }
        }
    }

    func leave() {
        director.leave()
        preparing?.cancel()
        preparing = nil
        reel?.stop()
    }

    func pose(at elapsed: Double, count: Int) -> MontagePose {
        let pose = MontageMotion.pose(at: elapsed, count: count)
        func layer(_ still: Int, _ progress: Double, _ opacity: Double) -> MontagePose.Layer {
            MontagePose.Layer(still: still, zoom: Float(1 + MontageMotion.growth * progress), pan: Float(MontageMotion.pan(still: still, progress: progress)),
                              opacity: Float(opacity))
        }
        return MontagePose(layers: [layer(pose.still, pose.progress, 1), layer(pose.next, pose.nextProgress, pose.blend)])
    }

    /// Frees the player, as the app quits: libmpv must be gone before the GPU it renders on.
    func shutDown() {
        leave()
        reel?.shutDown()
        reel = nil
    }

    private func prepare(_ pictures: [MontagePicture], of montage: CardMontage, for slot: MontageSlot, in window: Window) {
        preparing?.cancel()
        preparing = Task { [weak slot, weak window] in
            let (images, zoom) = await Self.decoded(pictures)
            guard !Task.isCancelled, let slot, let window else { return }
            let stills = images.compactMap { Self.texture($0, on: window.gpu) }
            slot.show(stills, zoom: zoom, of: montage)
        }
    }

    private nonisolated static func decoded(_ pictures: [MontagePicture]) async -> ([DecodedImage], Float) {
        await Task.detached(priority: .userInitiated) {
            let images = pictures.flatMap(stills)
            return (images, Float(MontageBars.zoom(for: images.map(brightness))))
        }.value
    }

    private nonisolated static func stills(in picture: MontagePicture) -> [DecodedImage] {
        switch picture {
        case .still(let file): return (try? ImageDecoder.decode(file)).map { [$0] } ?? []
        case .sheet(let file, let sheets, let places):
            guard let sheet = try? ImageDecoder.decode(file) else { return [] }
            return places.compactMap { sheets.cut($0, from: sheet) }
        }
    }

    /// The brightness of an RGBA picture, its green alone, which is most of it.
    private nonisolated static func brightness(of image: DecodedImage) -> MontageBars.Still {
        MontageBars.Still(width: image.width, height: image.height,
                          brightness: stride(from: 1, to: image.width * image.height * 4, by: 4).map { image.pixels[$0] })
    }

    private static func texture(_ image: DecodedImage, on gpu: GPU) -> Texture? {
        guard let texture = try? gpu.texture(width: image.width, height: image.height, format: .rgba8, renderable: false) else { return nil }
        return image.pixels.withUnsafeBytes { texture.upload($0.baseAddress!, rowBytes: image.width * 4) } ? texture : nil
    }

    private func play(_ file: URL, of montage: CardMontage, for slot: MontageSlot, in window: Window) {
        if reel?.gpu !== window.gpu {
            reel?.shutDown()
            reel = window.loop.flatMap { try? MontageReelPlayer(gpu: window.gpu, loop: $0) }
        }
        reel?.play(file, of: montage, for: slot)
    }
}

/// The one player the cards' films share: muted, going round, its frames rendered into one texture whichever card shows it.
@MainActor
private final class MontageReelPlayer: MontageFilm {
    let gpu: GPU
    private let player: VideoPlayer
    private var texture: Texture?
    private var montage: CardMontage?
    private weak var slot: MontageSlot?
    private var isOpen = false
    private var hasPicture = false

    init(gpu: GPU, loop: EventLoop) throws(RenderError) {
        self.gpu = gpu
        player = try VideoPlayer(gpu: gpu, loop: loop)
        player.progressInterval = 60
        for (property, value) in [("mute", "yes"), ("aid", "no"), ("sid", "no"), ("loop-file", "inf")] { player.setLater(property, value) }
        player.onEvent = { [weak self] event in self?.handle(event) }
        player.onFrame = { [weak self] in self?.frameArrived() }
    }

    func play(_ file: URL, of montage: CardMontage, for slot: MontageSlot) {
        self.montage = montage
        self.slot = slot
        isOpen = false
        hasPicture = false
        player.loadLater(location: file.path, paused: false, caches: false)
    }

    func stop() {
        guard montage != nil else { return }
        montage = nil
        slot = nil
        isOpen = false
        player.commandLater(["stop"])
    }

    func shutDown() {
        stop()
        player.onEvent = nil
        player.onFrame = nil
        player.shutDown()
    }

    func frame(in window: Window) -> Texture? {
        guard window.gpu === gpu, montage != nil else { return nil }
        if player.hasNewFrame { render() }
        return hasPicture ? texture : nil
    }

    private func handle(_ event: VideoPlayer.Event) {
        switch event {
        case .loaded: isOpen = true
        case .failed(let message): MidgarLog.notice("A montage did not play: \(message)", category: .playback)
        case .seeked, .ended: break
        }
    }

    /// The first frame brings the film onto the card; every later one asks the card to draw, or is let go when it is not seen.
    private func frameArrived() {
        guard isOpen, let slot, let montage else { return player.skipFrame() }
        if !hasPicture {
            render()
            if hasPicture { slot.show(self, of: montage) }
        } else if !slot.filmMoved() {
            player.skipFrame()
        }
    }

    private func render() {
        let width = player.state.videoWidth, height = player.state.videoHeight
        guard width > 0, height > 0 else { return player.skipFrame() }
        if texture?.width != width || texture?.height != height {
            texture = try? gpu.texture(width: width, height: height, format: .rgba16f, renderable: true)
        }
        if let texture, player.render(into: texture) { hasPicture = true }
    }
}

extension CardMontage {
    init(_ subject: MontageSubject) {
        self.init(id: subject.id, isSeries: subject.kind == .series)
    }
}
