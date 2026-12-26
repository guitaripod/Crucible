import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// The single download affordance used by episode rows, detail screens and the Downloads list:
/// an idle arrow, a queued clock, a progress ring, a completed check or a retry arrow.
final class DownloadRingButton: UIButton {
    typealias State = DownloadBadge

    private struct Appearance: Equatable {
        let symbol: String
        let pointSize: CGFloat
        let tint: UIColor
    }

    private let trackLayer = CAShapeLayer()
    private let ringLayer = CAShapeLayer()
    private var currentState: State = .idle
    private var appearance: Appearance?

    var diameter: CGFloat = 36 {
        didSet { invalidateIntrinsicContentSize() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isPointerInteractionEnabled = true
        trackLayer.fillColor = UIColor.clear.cgColor
        trackLayer.lineWidth = 3
        trackLayer.strokeColor = Theme.Color.surfaceHigh.cgColor
        ringLayer.fillColor = UIColor.clear.cgColor
        ringLayer.lineWidth = 3
        ringLayer.lineCap = .round
        ringLayer.strokeColor = Theme.Color.accent.cgColor
        ringLayer.strokeEnd = 0
        layer.addSublayer(trackLayer)
        layer.addSublayer(ringLayer)
        set(.idle, animated: false)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: DownloadRingButton, _: UITraitCollection) in
            view.trackLayer.strokeColor = Theme.Color.surfaceHigh.cgColor
            view.ringLayer.strokeColor = Theme.Color.accent.cgColor
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        CGSize(width: max(diameter, Theme.Size.minTarget), height: max(diameter, Theme.Size.minTarget))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let rect = CGRect(x: 0, y: 0, width: diameter, height: diameter)
            .offsetBy(dx: (bounds.width - diameter) / 2, dy: (bounds.height - diameter) / 2)
            .insetBy(dx: 1.5, dy: 1.5)
        let path = UIBezierPath(ovalIn: rect)
        let rotated = UIBezierPath(
            arcCenter: CGPoint(x: rect.midX, y: rect.midY),
            radius: rect.width / 2,
            startAngle: -.pi / 2,
            endAngle: .pi * 1.5,
            clockwise: true
        )
        trackLayer.path = path.cgPath
        ringLayer.path = rotated.cgPath
    }

    func set(_ state: State, animated: Bool = true) {
        guard state != currentState || configuration == nil else { return }
        currentState = state

        let (symbol, tint): (String, UIColor)
        switch state {
        case .idle:
            (symbol, tint) = ("arrow.down", Theme.Color.labelSecondary)
        case .queued:
            (symbol, tint) = ("clock", Theme.Color.labelSecondary)
        case .progress:
            (symbol, tint) = ("pause.fill", Theme.Color.accentText)
        case .paused:
            (symbol, tint) = ("arrow.down", Theme.Color.accentText)
        case .completed:
            (symbol, tint) = ("checkmark", Theme.Color.label)
        case .failed:
            (symbol, tint) = ("arrow.clockwise", Theme.Color.destructive)
        }
        let pointSize: CGFloat = state == .idle || state == .completed || state == .failed ? 15 : 12
        applyAppearance(Appearance(symbol: symbol, pointSize: pointSize, tint: tint))

        let showsRing: Bool
        let fraction: CGFloat
        switch state {
        case .progress(let value), .paused(let value):
            showsRing = true
            fraction = CGFloat(max(0.02, min(1, value)))
        case .idle, .queued:
            showsRing = true
            fraction = 0
        case .completed, .failed:
            showsRing = false
            fraction = 0
        }
        trackLayer.isHidden = !showsRing
        ringLayer.isHidden = !showsRing || fraction == 0
        if animated && !UIAccessibility.isReduceMotionEnabled {
            let animation = CABasicAnimation(keyPath: "strokeEnd")
            animation.preferredFrameRateRange = MidgarFrameRate.motion.range()
            animation.fromValue = ringLayer.presentation()?.strokeEnd ?? ringLayer.strokeEnd
            animation.toValue = fraction
            animation.duration = 0.25
            ringLayer.add(animation, forKey: "progress")
        }
        ringLayer.strokeEnd = fraction
        accessibilityLabel = Self.spokenDescription(for: state)
    }

    /// Progress ticks arrive many times a second; only a change of glyph or tint rebuilds the
    /// configuration, so the button never re-lays itself out or drops its pressed state mid-download.
    private func applyAppearance(_ next: Appearance) {
        guard next != appearance || configuration == nil else { return }
        appearance = next
        var config = UIButton.Configuration.plain()
        config.contentInsets = .zero
        config.image = UIImage(systemName: next.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: next.pointSize, weight: .bold))
        config.baseForegroundColor = next.tint
        configuration = config
    }

    private static func spokenDescription(for state: State) -> String {
        switch state {
        case .idle: return String(localized: "Download")
        case .queued: return String(localized: "Queued. Double tap to cancel")
        case .progress(let value): return String(localized: "Downloading, \(Int(value * 100)) percent. Double tap to pause")
        case .paused(let value): return String(localized: "Paused, \(Int(value * 100)) percent. Double tap to resume")
        case .completed: return String(localized: "Downloaded")
        case .failed: return String(localized: "Download failed. Double tap to retry")
        }
    }
}
