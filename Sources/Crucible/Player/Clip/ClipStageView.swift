import AVFoundation
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
@preconcurrency import UIKit

/// The clip as it will look. The title's own player lies under the one a finger moves through, and until either has a frame the
/// picture the film was paused on stands in for both, so the editor never opens on black.
@MainActor
final class ClipStageView: UIView {
    var onTogglePlayback: (() -> Void)?
    /// Fingers on the picture, in shares of the clip's width and height.
    var canGrip: (() -> Bool)?
    var onGripBegan: (() -> Void)?
    var onGrip: ((_ anchor: CGPoint, _ scale: Double, _ moved: CGSize) -> Void)?
    var onGripEnded: (() -> Void)?

    private let full = PlayerLayerView()
    private let quick = PlayerLayerView()
    private let still = PlayerLayerView()
    private let status = UIStackView()
    private let statusPlate = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let statusLabel = UILabel()
    private let retry = UIButton(configuration: ThemeButton.glassConfiguration(title: String(localized: "Try Again")))
    private var hasPicture = false
    private let clearing = ClipClearingView()
    private lazy var grip = ClipGripGestures(on: self)
    /// The clip's format, which says what is laid over it where it goes.
    var shape = ClipShape.original
    let wholeButton = ThemeButton.icon(symbol: "rectangle.compress.vertical", label: ClipStudioCopy.fits)
    let expandButton = ThemeButton.icon(symbol: "arrow.up.left.and.arrow.down.right", label: ClipStudioCopy.expand)

    var onRetry: (() -> Void)?

    init(preview: ClipPreview, film: AVPlayer?) {
        super.init(frame: .zero)
        clipsToBounds = true
        full.draw(preview.full)
        quick.draw(preview.quick)
        quick.isHidden = true
        still.draw(film)
        for view in [full, quick, still] {
            view.isUserInteractionEnabled = false
            addSubview(view)
        }
        addSubview(clearing)
        buildStatus()
        buildButtons()
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        addGestureRecognizer(tap)
        connectGrip()
        isAccessibilityElement = false
        accessibilityIdentifier = "clip.stage"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func buildStatus() {
        statusLabel.font = Theme.Font.footnoteSemibold
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textColor = Theme.Color.onArt
        statusLabel.numberOfLines = 0
        statusLabel.textAlignment = .center
        spinner.color = Theme.Color.onArt
        retry.addAction(UIAction { [weak self] _ in self?.onRetry?() }, for: .primaryActionTriggered)
        retry.accessibilityIdentifier = "clip.retry"
        status.axis = .horizontal
        status.alignment = .center
        status.spacing = Theme.Space.xs
        [spinner, statusLabel, retry].forEach(status.addArrangedSubview)
        status.translatesAutoresizingMaskIntoConstraints = false
        statusPlate.translatesAutoresizingMaskIntoConstraints = false
        statusPlate.clipsToBounds = true
        statusPlate.layer.cornerRadius = 18
        statusPlate.layer.cornerCurve = .continuous
        statusPlate.contentView.addSubview(status)
        addSubview(statusPlate)
        NSLayoutConstraint.activate([
            statusPlate.centerXAnchor.constraint(equalTo: centerXAnchor),
            statusPlate.centerYAnchor.constraint(equalTo: centerYAnchor),
            statusPlate.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -Theme.Space.l),
            status.topAnchor.constraint(equalTo: statusPlate.contentView.topAnchor, constant: 10),
            status.bottomAnchor.constraint(equalTo: statusPlate.contentView.bottomAnchor, constant: -10),
            status.leadingAnchor.constraint(equalTo: statusPlate.contentView.leadingAnchor, constant: 14),
            status.trailingAnchor.constraint(equalTo: statusPlate.contentView.trailingAnchor, constant: -14),
        ])
    }

    private func buildButtons() {
        wholeButton.accessibilityIdentifier = "clip.fits"
        expandButton.accessibilityIdentifier = "clip.expand"
        wholeButton.isHidden = true
        let column = UIStackView(arrangedSubviews: [wholeButton, expandButton])
        column.axis = .vertical
        column.spacing = Theme.Space.xs
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        NSLayoutConstraint.activate([
            column.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -Theme.Space.xs),
            column.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -Theme.Space.xs),
        ])
    }

    /// Says what the button beside the picture does next: show all of it, or fill the format.
    func show(canShowWhole: Bool, showsWhole: Bool) {
        wholeButton.isHidden = !canShowWhole
        wholeButton.configuration?.image = Self.symbol(showsWhole ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
        wholeButton.accessibilityLabel = showsWhole ? ClipStudioCopy.fills : ClipStudioCopy.fits
    }

    func show(isExpanded: Bool) {
        expandButton.configuration?.image = Self.symbol(isExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
        expandButton.accessibilityLabel = isExpanded ? String(localized: "Close") : ClipStudioCopy.expand
    }

    private static func symbol(_ name: String) -> UIImage? {
        UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for view in [full, quick, still] { view.frame = bounds }
        CATransaction.commit()
    }

    /// The reels come on only once they have a frame to show, and the title's own player stays under them meanwhile.
    func show(quick showsQuick: Bool) {
        quick.isHidden = !showsQuick
        if showsQuick { uncover() }
    }

    func show(_ phase: ClipStudio.Phase) {
        switch phase {
        case .loading:
            spinner.startAnimating()
            statusLabel.text = ClipStudioCopy.loading
            retry.isHidden = true
            status.axis = .horizontal
        case .ready:
            spinner.stopAnimating()
            uncover()
        case .failed(let message):
            spinner.stopAnimating()
            statusLabel.text = message
            retry.isHidden = false
            status.axis = .vertical
        }
        statusPlate.isHidden = phase == .ready
    }

    /// Takes the picture of the pause away, now that a player has one of its own.
    private func uncover() {
        guard !hasPicture else { return }
        hasPicture = true
        UIView.animate(withDuration: 0.18, delay: 0.08) { [still] in still.alpha = 0 } completion: { [still] _ in
            still.draw(nil)
            still.removeFromSuperview()
        }
    }

    /// A gesture recognizer has no closure of its own to call.
    @objc private func tapped() { onTogglePlayback?() }

    // MARK: - Placing the picture

    /// Where the clip itself is drawn in this view.
    private var clipFrame: CGRect {
        let video = full.playerLayer.videoRect
        return video.width > 1 && video.height > 1 ? video : bounds
    }

    private func connectGrip() {
        grip.canBegin = { [weak self] in self?.canGrip?() ?? false }
        grip.onBegin = { [weak self] in
            guard let self else { return }
            onGripBegan?()
            guard ClipClearing.isCovered(shape) else { return }
            clearing.frame = clipFrame
            clearing.show(shape)
            clearing.setShown(true)
        }
        grip.onChange = { [weak self] grip in
            guard let self else { return }
            let clip = clipFrame
            onGrip?(
                CGPoint(x: (grip.anchor.x - clip.minX) / clip.width, y: (grip.anchor.y - clip.minY) / clip.height), grip.scale,
                CGSize(width: grip.moved.x / clip.width, height: grip.moved.y / clip.height)
            )
        }
        grip.onEnd = { [weak self] in
            self?.clearing.setShown(false)
            self?.onGripEnded?()
        }
    }
}
