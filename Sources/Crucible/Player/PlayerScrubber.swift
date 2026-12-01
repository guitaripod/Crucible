import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The deck's scrubber: the slider a finger drags and the scrub preview reads, the title's chapters and its credits
/// marked along the track, and the elapsed and remaining time under its ends.
@MainActor
final class PlayerScrubber: UIView {
    static let height: CGFloat = 66

    let slider = UISlider()
    private let ticks = ChapterTicks()
    private let elapsedLabel = PlayerScrubber.timeLabel()
    private let remainingLabel = PlayerScrubber.timeLabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The slider's own track, in this view's coordinates, so the marks sit exactly under it.
    private var trackFrame: CGRect {
        slider.convert(slider.trackRect(forBounds: slider.bounds), to: self)
    }

    private func build() {
        slider.minimumTrackTintColor = Theme.Color.accent
        slider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.26)
        slider.setThumbImage(Self.thumb(), for: .normal)
        slider.setThumbImage(Self.thumb(), for: .highlighted)
        slider.isAccessibilityElement = true
        slider.accessibilityLabel = String(localized: "Playback position", comment: "Accessibility label of the player's scrubber")
        slider.accessibilityIdentifier = "player.scrubber"
        slider.translatesAutoresizingMaskIntoConstraints = false
        ticks.translatesAutoresizingMaskIntoConstraints = false
        ticks.isUserInteractionEnabled = false
        elapsedLabel.text = "0:00"
        remainingLabel.text = "0:00"

        addSubview(ticks)
        addSubview(slider)
        addSubview(elapsedLabel)
        addSubview(remainingLabel)
        NSLayoutConstraint.activate([
            slider.leadingAnchor.constraint(equalTo: leadingAnchor),
            slider.trailingAnchor.constraint(equalTo: trailingAnchor),
            slider.topAnchor.constraint(equalTo: topAnchor),
            slider.heightAnchor.constraint(equalToConstant: 44),
            ticks.leadingAnchor.constraint(equalTo: leadingAnchor),
            ticks.trailingAnchor.constraint(equalTo: trailingAnchor),
            ticks.topAnchor.constraint(equalTo: topAnchor),
            ticks.heightAnchor.constraint(equalToConstant: 44),
            elapsedLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            elapsedLabel.topAnchor.constraint(equalTo: slider.bottomAnchor),
            remainingLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            remainingLabel.topAnchor.constraint(equalTo: slider.bottomAnchor),
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        ticks.track = trackFrame
        ticks.chapters = chapters
        ticks.credits = credits
        ticks.setNeedsDisplay()
        slider.isUserInteractionEnabled = isEnabled
        alpha = isEnabled ? 1 : 0.45
    }

    private var chapters: [Double] = []
    private var credits: Double?
    private var isEnabled = true

    /// Marks the chapter boundaries at `places` along the title (0 at its start, 1 at its end) and its credits.
    func show(chapters: [Double], credits: Double?) {
        guard chapters != self.chapters || credits != self.credits else { return }
        self.chapters = chapters
        self.credits = credits
        setNeedsLayout()
    }

    /// The item's length, so a title with nothing to scrub shows a still track rather than a dead one.
    func show(playable: Bool) {
        guard playable != isEnabled else { return }
        isEnabled = playable
        setNeedsLayout()
    }

    /// The elapsed and remaining time, the second negative as the system player writes it.
    func show(elapsed: Double, remaining: Double) {
        elapsedLabel.text = Formatters.timestamp(max(0, elapsed))
        remainingLabel.text = remaining > 0 ? "−" + Formatters.timestamp(remaining) : Formatters.timestamp(0)
        slider.accessibilityValue = String(localized: "\(Formatters.timestamp(max(0, elapsed))) of \(Formatters.timestamp(max(0, elapsed) + max(0, remaining)))", comment: "Accessibility value of the player's scrubber")
    }

    private static func timeLabel() -> UILabel {
        let label = UILabel()
        label.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedDigitSystemFont(ofSize: 13, weight: .regular))
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.onArtSecondary
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        return label
    }

    /// The round white thumb, drawn once: a system slider's own is too small for a thumb on a deck.
    private static func thumb() -> UIImage {
        let size = CGSize(width: 22, height: 22)
        return UIGraphicsImageRenderer(size: size).image { context in
            let circle = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
            context.cgContext.setShadow(offset: CGSize(width: 0, height: 1), blur: 4, color: UIColor.black.withAlphaComponent(0.35).cgColor)
            UIColor.white.setFill()
            context.cgContext.fillEllipse(in: circle)
        }
    }
}

/// The chapter boundaries and the credits start, drawn along a scrubber's track.
@MainActor
private final class ChapterTicks: UIView {
    var track: CGRect = .zero
    var chapters: [Double] = []
    var credits: Double?

    override func draw(_ rect: CGRect) {
        guard track.width > 0 else { return }
        let middle = track.midY
        for place in chapters where place > 0.01 && place < 0.99 {
            let x = track.minX + track.width * place
            let mark = CGRect(x: x - 1, y: middle - 5, width: 2, height: 10)
            UIColor.white.withAlphaComponent(0.55).setFill()
            UIBezierPath(roundedRect: mark, cornerRadius: 1).fill()
        }
        if let credits, credits > 0.01, credits < 0.99 {
            let x = track.minX + track.width * credits
            let mark = CGRect(x: x - 1.5, y: middle - 6, width: 3, height: 12)
            Theme.Color.accent.withAlphaComponent(0.9).setFill()
            UIBezierPath(roundedRect: mark, cornerRadius: 1.5).fill()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backgroundColor = .clear
        isOpaque = false
    }
}
