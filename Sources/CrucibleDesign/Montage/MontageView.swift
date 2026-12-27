import AVFoundation
import CrucibleCore
import UIKit

/// The scenes of a title over its artwork: stills that drift and dissolve into each other, then the film Crucible Server cut
/// over them once its first picture is there. It fills its card the way the artwork does, black bars left outside.
@MainActor
final class MontageView: UIView {
    private let stillViews = [UIImageView(), UIImageView()]
    private let filmView = MontageFilmView()
    private var stills: [UIImage] = []
    private var zoom: CGFloat = 1
    private var link: CADisplayLink?
    private var startedAt: CFTimeInterval = 0
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var readiness: NSKeyValueObservation?

    init(cornerRadius: CGFloat) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        accessibilityIdentifier = "montage"
        clipsToBounds = true
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        alpha = 0
        for view in stillViews {
            view.contentMode = .scaleToFill
            addSubview(view)
        }
        filmView.alpha = 0
        addSubview(filmView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        filmView.bounds = CGRect(x: 0, y: 0, width: bounds.width * zoom, height: bounds.height * zoom)
        filmView.center = CGPoint(x: bounds.midX, y: bounds.midY)
        if link != nil { place(at: CACurrentMediaTime()) }
    }

    /// Starts going round `stills`, drawn `zoom` times larger so the bars they share fall outside the card.
    func show(_ stills: [UIImage], zoom: CGFloat) {
        guard !stills.isEmpty, link == nil else { return }
        self.stills = stills
        self.zoom = zoom
        startedAt = CACurrentMediaTime()
        let link = CADisplayLink(target: MontageTick { [weak self] time in self?.place(at: time) }, selector: #selector(MontageTick.fired))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        self.link = link
        setNeedsLayout()
        layoutIfNeeded()
        appear()
    }

    /// Plays `file` round and round without a sound, over the stills once it has a picture. It stays on this screen and out
    /// of the way of whatever else plays: no AirPlay, and the display may still sleep.
    func play(_ file: URL) {
        guard player == nil else { return }
        let player = AVQueuePlayer()
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: file))
        filmView.playerLayer.player = player
        readiness = filmView.playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            guard layer.isReadyForDisplay else { return }
            Task { @MainActor [weak self] in self?.showFilm() }
        }
        self.player = player
        player.play()
    }

    /// Gives the artwork back and lets go of the pictures.
    func leave() {
        readiness = nil
        UIView.animate(withDuration: MontageMotion.exit, delay: 0, options: [.beginFromCurrentState, .curveEaseOut]) {
            self.alpha = 0
        } completion: { _ in
            self.stop()
            self.removeFromSuperview()
        }
    }

    private func stop() {
        link?.invalidate()
        link = nil
        player?.pause()
        looper?.disableLooping()
        filmView.playerLayer.player = nil
        looper = nil
        player = nil
    }

    private func appear() {
        UIView.animate(withDuration: MontageMotion.entrance, delay: 0, options: [.beginFromCurrentState, .curveEaseInOut]) { self.alpha = 1 }
    }

    private func showFilm() {
        guard readiness != nil else { return }
        readiness = nil
        guard link != nil else {
            filmView.alpha = 1
            appear()
            return
        }
        UIView.animate(withDuration: MontageMotion.entrance, delay: 0, options: .curveEaseInOut) {
            self.filmView.alpha = 1
        } completion: { _ in
            self.link?.invalidate()
            self.link = nil
            self.stillViews.forEach { $0.image = nil }
        }
    }

    /// Puts the still in the frame and the one coming in where they belong at `time`.
    private func place(at time: CFTimeInterval) {
        guard !stills.isEmpty, !bounds.isEmpty else { return }
        let pose = MontageMotion.pose(at: time - startedAt, count: stills.count)
        lay(stillViews[0], still: pose.still, progress: pose.progress, opacity: 1)
        lay(stillViews[1], still: pose.next, progress: pose.nextProgress, opacity: pose.blend)
    }

    private func lay(_ view: UIImageView, still: Int, progress: Double, opacity: Double) {
        let image = stills[still]
        if view.image !== image { view.image = image }
        view.alpha = opacity
        guard image.size.width > 0, image.size.height > 0 else { return }
        let fill = max(bounds.width / image.size.width, bounds.height / image.size.height) * zoom * (1 + MontageMotion.growth * progress)
        let size = CGSize(width: image.size.width * fill, height: image.size.height * fill)
        view.frame = CGRect(x: (bounds.width - size.width) * MontageMotion.pan(still: still, progress: progress), y: (bounds.height - size.height) / 2,
                            width: size.width, height: size.height)
    }
}

/// Hands a display link's beats to a closure, since the link keeps its target alive.
@MainActor
private final class MontageTick: NSObject {
    private let onTick: (CFTimeInterval) -> Void

    init(onTick: @escaping (CFTimeInterval) -> Void) {
        self.onTick = onTick
    }

    @objc func fired(_ link: CADisplayLink) { onTick(link.timestamp) }
}

private final class MontageFilmView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        playerLayer.videoGravity = .resizeAspectFill
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
