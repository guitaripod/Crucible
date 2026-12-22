import AVFoundation
import CrucibleCore
import CrucibleDesign
import UIKit

/// The picture while the viewer rates and reads beside it, drawn by a layer of its own on the player that keeps playing. Select
/// gives it the whole screen back, and a thin line says how far along it is.
@MainActor
final class TVAfterwordPictureView: UIView {
    var onExpand: (() -> Void)?
    /// The picture's proportions became known, or changed with another stream.
    var onAspectChange: (() -> Void)?

    private(set) var aspect: CGFloat = 16 / 9
    private static let aspects: ClosedRange<CGFloat> = 1.2...2.45
    private static let trackHeight: CGFloat = 6

    /// Lifts under the focus on its own, so the picture can travel by a transform of its own.
    private let surface = TVFocusableSurface(cornerRadius: Theme.Radius.l)
    private let picture = PlayerLayerView()
    private let shade = UIView()
    private let playGlyph = UIImageView(image: UIImage(systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 72, weight: .semibold)))
    private let track = UIView()
    private let fill = UIView()
    private var fraction: CGFloat = 0
    private var statusObserver: NSKeyValueObservation?
    private var sizeObserver: NSKeyValueObservation?

    init(player: AVPlayer) {
        super.init(frame: .zero)
        picture.backgroundColor = .black
        picture.playerLayer.videoGravity = .resizeAspect
        picture.draw(player)
        shade.backgroundColor = UIColor.black.withAlphaComponent(0.4)
        shade.alpha = 0
        playGlyph.tintColor = Theme.Color.onArt
        playGlyph.contentMode = .center
        shade.addSubview(playGlyph)
        track.backgroundColor = UIColor.white.withAlphaComponent(0.24)
        fill.backgroundColor = Theme.Color.accent
        track.addSubview(fill)
        [picture, shade, track].forEach(surface.contentView.addSubview)
        surface.accessibilityLabel = AfterwordCopy.close
        surface.accessibilityIdentifier = "afterword.picture"
        surface.addAction(UIAction { [weak self] _ in self?.onExpand?() }, for: .primaryActionTriggered)
        addSubview(surface)
        follow(player)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The surface keeps its place through its bounds and centre, since the focus lifts it with a transform.
    override func layoutSubviews() {
        super.layoutSubviews()
        surface.bounds = CGRect(origin: .zero, size: bounds.size)
        surface.center = CGPoint(x: bounds.midX, y: bounds.midY)
        picture.frame = bounds
        shade.frame = bounds
        playGlyph.frame = shade.bounds
        track.frame = CGRect(x: 0, y: bounds.height - Self.trackHeight, width: bounds.width, height: Self.trackHeight)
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
        guard window != nil else { return placeFill() }
        TVMotion.animate(1, options: [.curveLinear, .beginFromCurrentState, .allowUserInteraction]) { self.placeFill() }
    }

    /// Follows whether the player plays and how its picture is shaped.
    private func follow(_ player: AVPlayer) {
        statusObserver = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            let paused = player.isWaitingForPlay
            Task { @MainActor in self?.show(paused: paused) }
        }
        sizeObserver = player.observe(\.currentItem?.presentationSize, options: [.initial, .new]) { [weak self] player, _ in
            let size = player.currentItem?.presentationSize ?? .zero
            Task { @MainActor in self?.adopt(size) }
        }
    }

    private func adopt(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let next = min(max(size.width / size.height, Self.aspects.lowerBound), Self.aspects.upperBound)
        guard abs(next - aspect) > 0.01 else { return }
        aspect = next
        onAspectChange?()
    }

    private func show(paused: Bool) {
        TVMotion.animate(TVMetrics.Duration.focus, options: [.beginFromCurrentState, .allowUserInteraction]) { self.shade.alpha = paused ? 1 : 0 }
    }

    /// The rounded corners and the line belong to the picture beside the comments; on its way to and from the whole screen it is bare.
    func setFramed(_ framed: Bool) {
        surface.cornerRadius = framed ? Theme.Radius.l : 0
        track.alpha = framed ? 1 : 0
    }
}
