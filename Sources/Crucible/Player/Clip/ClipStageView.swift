import AVFoundation
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
@preconcurrency import UIKit

/// The clip as it will look. The title's own player lies under the one a finger moves through, and until either has a frame the
/// picture the film was paused on stands in for both, so the editor never opens on black.
@MainActor
final class ClipStageView: UIView, UIGestureRecognizerDelegate {
    var onTogglePlayback: (() -> Void)?
    /// A drag over a picture wider than the clip: how far it has gone since it began, and how wide the clip is drawn.
    var onPanBegan: (() -> Void)?
    var onPan: ((_ points: CGFloat, _ width: CGFloat) -> Void)?
    var canPan: (() -> Bool)?

    private let full = PlayerLayerView()
    private let quick = PlayerLayerView()
    private let still = PlayerLayerView()
    private let status = UIStackView()
    private let statusPlate = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let statusLabel = UILabel()
    private let retry = UIButton(configuration: ThemeButton.glassConfiguration(title: String(localized: "Try Again")))
    private var hasPicture = false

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
        buildStatus()
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
        pan.delegate = self
        pan.maximumNumberOfTouches = 1
        addGestureRecognizer(pan)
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

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            onPanBegan?()
        case .changed:
            let video = full.playerLayer.videoRect
            onPan?(pan.translation(in: self).x, video.width > 0 ? video.width : bounds.width)
        default:
            break
        }
    }

    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        recognizer is UIPanGestureRecognizer ? canPan?() ?? false : true
    }
}
