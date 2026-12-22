import AVFoundation
import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The picture while the viewer rates and reads beside it, drawn by a layer of its own on the player that keeps playing. A tap
/// plays and pauses, the corner button gives it the whole screen back, and a thin line says how far along it is.
@MainActor
final class AfterwordPictureView: UIView {
    var onTogglePlayback: (() -> Void)?
    var onExpand: (() -> Void)?
    /// The picture's proportions became known, or changed with another stream.
    var onAspectChange: (() -> Void)?

    private(set) var aspect: CGFloat = 16 / 9
    private static let aspects: ClosedRange<CGFloat> = 1.2...2.45

    private let player: AVPlayer
    private let picture = PlayerLayerView()
    private let shade = UIView()
    private let playGlyph = UIImageView(image: UIImage(systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 34, weight: .semibold)))
    private let toggle = UIButton(configuration: .plain())
    private let expand = ThemeButton.icon(symbol: "arrow.up.left.and.arrow.down.right", label: AfterwordCopy.close, size: 40)
    private let track = UIView()
    private let fill = UIView()
    private var fraction: CGFloat = 0
    private var statusObserver: NSKeyValueObservation?
    private var sizeObserver: NSKeyValueObservation?
    /// Removed in deinit, which runs off the main actor; NotificationCenter takes removals from any thread.
    nonisolated(unsafe) private var sceneObservers: [any NSObjectProtocol] = []

    init(player: AVPlayer) {
        self.player = player
        super.init(frame: .zero)
        backgroundColor = .black
        clipsToBounds = true
        layer.cornerCurve = .continuous
        picture.playerLayer.videoGravity = .resizeAspect
        picture.draw(player)
        shade.backgroundColor = UIColor.black.withAlphaComponent(0.38)
        shade.isUserInteractionEnabled = false
        shade.alpha = 0
        playGlyph.tintColor = Theme.Color.onArt
        playGlyph.contentMode = .center
        shade.addSubview(playGlyph)
        toggle.accessibilityIdentifier = "afterword.picture"
        toggle.addAction(UIAction { [weak self] _ in self?.onTogglePlayback?() }, for: .primaryActionTriggered)
        expand.accessibilityIdentifier = "afterword.expand"
        expand.addAction(UIAction { [weak self] _ in self?.onExpand?() }, for: .primaryActionTriggered)
        track.backgroundColor = UIColor.white.withAlphaComponent(0.24)
        track.isUserInteractionEnabled = false
        fill.backgroundColor = Theme.Color.accent
        track.addSubview(fill)
        [picture, shade, toggle, track, expand].forEach(addSubview)
        NSLayoutConstraint.activate([
            expand.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.xs),
            expand.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.xs),
        ])
        follow()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { sceneObservers.forEach(NotificationCenter.default.removeObserver) }

    override func layoutSubviews() {
        super.layoutSubviews()
        picture.frame = bounds
        shade.frame = bounds
        playGlyph.frame = shade.bounds
        toggle.frame = bounds
        track.frame = CGRect(x: 0, y: bounds.height - 3, width: bounds.width, height: 3)
        placeFill()
    }

    private func placeFill() {
        fill.frame = CGRect(x: 0, y: 0, width: track.bounds.width * fraction, height: track.bounds.height)
    }

    /// Where the title is, from 0 to 1. The line glides between the player's once-a-second ticks.
    func show(fraction next: Double) {
        let clamped = CGFloat(min(max(next, 0), 1))
        guard clamped != fraction else { return }
        fraction = clamped
        guard window != nil, !UIAccessibility.isReduceMotionEnabled else { return placeFill() }
        UIView.animate(withDuration: 1, delay: 0, options: [.curveLinear, .beginFromCurrentState, .allowUserInteraction]) { self.placeFill() }
    }

    /// Follows whether the player plays and how its picture is shaped, and lets the picture go while the app is away, so a title
    /// heard in the background is not held up by a layer nobody sees.
    private func follow() {
        statusObserver = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            let paused = player.isWaitingForPlay
            Task { @MainActor in self?.show(paused: paused) }
        }
        sizeObserver = player.observe(\.currentItem?.presentationSize, options: [.initial, .new]) { [weak self] player, _ in
            let size = player.currentItem?.presentationSize ?? .zero
            Task { @MainActor in self?.adopt(size) }
        }
        let center = NotificationCenter.default
        sceneObservers = [
            center.addObserver(forName: UIScene.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] note in
                let scene = note.object as? UIScene
                MainActor.assumeIsolated { if scene === self?.window?.windowScene { self?.picture.draw(nil) } }
            },
            center.addObserver(forName: UIScene.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] note in
                let scene = note.object as? UIScene
                MainActor.assumeIsolated { if scene === self?.window?.windowScene { self?.picture.draw(self?.player) } }
            },
        ]
    }

    private func adopt(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let next = min(max(size.width / size.height, Self.aspects.lowerBound), Self.aspects.upperBound)
        guard abs(next - aspect) > 0.01 else { return }
        aspect = next
        onAspectChange?()
    }

    private func show(paused: Bool) {
        toggle.accessibilityLabel = paused ? String(localized: "Play") : String(localized: "Pause")
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.shade.alpha = paused ? 1 : 0
        }
    }

    /// The button and the line belong to the picture beside the panel; on its way to and from the whole screen it is bare.
    func setControlsVisible(_ visible: Bool) {
        expand.alpha = visible ? 1 : 0
        track.alpha = visible ? 1 : 0
    }
}
