import CrucibleCore
import MidgarCore
import UIKit

/// A length of the card on iPhone and iPad, and on Apple TV.
@MainActor
private func points(phone: CGFloat, tv: CGFloat) -> CGFloat {
    Theme.metric(phone: phone, tv: tv)
}

/// The making of subtitles over the picture: a glass card in the top corner that says what Crucible Server is doing, shrinks
/// to its ring and percentage after a moment so the film stays the viewer's, and opens again to say the subtitles are on or
/// why there are none. It takes no touches and no focus.
@MainActor
package final class SubtitleMakingCard: UIView {
    private static let ringSize = points(phone: 26, tv: 52)
    private static let textWidth = points(phone: 250, tv: 620)

    private let glass = Glass.effectView(fallback: .dark)
    private let ring = MakingRing()
    private let title = UILabel()
    private let detail = UILabel()
    private let percent = UILabel()
    private lazy var texts = UIStackView(arrangedSubviews: [title, detail])
    private var status: SubtitleMakingStatus?
    private var isOpen = true
    private var readingTask: Task<Void, Never>?

    /// Puts the card in the top corner of `area`, the host's safe area when none is given: an iPhone's or iPad's system player has buttons of its
    /// own up there, which the card stands under.
    package static func install(in host: UIView, within area: UILayoutGuide? = nil) -> SubtitleMakingCard {
        let card = SubtitleMakingCard()
        card.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(card)
        let area = area ?? host.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: area.topAnchor),
            card.trailingAnchor.constraint(equalTo: area.trailingAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: area.leadingAnchor),
        ])
        host.layoutIfNeeded()
        return card
    }

    private init() {
        super.init(frame: .zero)
        alpha = 0
        isUserInteractionEnabled = false
        overrideUserInterfaceStyle = .dark
        isAccessibilityElement = true
        accessibilityIdentifier = "player.subtitleMaking"
        accessibilityTraits = .updatesFrequently
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// A new step moves the ring and the words in place; the first one, and an ending, bring the whole card up.
    package func show(_ next: SubtitleMakingStatus) {
        guard next != status else { return }
        let opens = status?.isWorking != next.isWorking
        status = next
        accessibilityLabel = [next.title, next.percent, next.detail].compactMap { $0 }.joined(separator: ", ")
        write(next)
        guard opens else { return }
        UIAccessibility.post(notification: .announcement, argument: [next.title, next.detail].compactMap { $0 }.joined(separator: ". "))
        setOpen(true)
        readingTask?.cancel()
        readingTask = Task { [weak self] in
            try? await Task.sleep(for: next.readingTime)
            guard !Task.isCancelled, let self else { return }
            if next.isWorking { setOpen(false) } else { dismiss(animated: true) }
        }
    }

    package func dismiss(animated: Bool) {
        readingTask?.cancel()
        status = nil
        guard animated else { return removeFromSuperview() }
        UIView.animate(withDuration: 0.3, delay: 0, options: .beginFromCurrentState) {
            self.alpha = 0
        } completion: { [weak self] _ in
            guard let self, status == nil else { return }
            removeFromSuperview()
        }
    }

    private func write(_ status: SubtitleMakingStatus) {
        title.text = status.title
        detail.text = isOpen || !status.isWorking ? line(for: status) : detail.text
        detail.isHidden = status.detail == nil
        percent.text = status.percent
        percent.isHidden = isOpen || status.percent == nil
        ring.show(status)
    }

    private func line(for status: SubtitleMakingStatus) -> String? {
        guard case .working(let step) = status else { return status.detail }
        return SubtitleMakingCopy.menuDetail(step)
    }

    /// Opens to the whole card or shrinks to the ring, the glass following the words out and in.
    private func setOpen(_ open: Bool) {
        isOpen = open
        let change = {
            self.alpha = 1
            self.texts.alpha = open ? 1 : 0
            self.texts.isHidden = !open
            self.percent.isHidden = open || self.percent.text == nil
            self.round()
            self.superview?.layoutIfNeeded()
        }
        guard !UIAccessibility.isReduceMotionEnabled else {
            return UIView.animate(withDuration: 0.25, delay: 0, options: .beginFromCurrentState) { self.alpha = 1 } completion: { _ in change() }
        }
        UIView.animate(withDuration: 0.5, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0, options: .beginFromCurrentState, animations: change)
    }

    private func round() {
        glass.layer.cornerRadius = isOpen ? Theme.Radius.l : (Self.ringSize + Theme.Space.s * 2) / 2
    }

    private func build() {
        glass.clipsToBounds = true
        glass.layer.cornerCurve = .continuous
        glass.translatesAutoresizingMaskIntoConstraints = false
        round()

        title.font = Theme.metric(phone: Theme.Font.subheadlineSemibold, tv: Theme.Font.headline)
        title.textColor = Theme.Color.onArt
        title.numberOfLines = 2
        detail.font = Theme.metric(phone: Theme.Font.footnote, tv: Theme.Font.callout)
        detail.textColor = Theme.Color.onArtSecondary
        detail.numberOfLines = 4
        percent.font = .monospacedDigitSystemFont(ofSize: Theme.metric(phone: Theme.Font.footnote, tv: Theme.Font.callout).pointSize, weight: .semibold)
        percent.textColor = Theme.Color.onArt
        percent.isHidden = true
        percent.setContentCompressionResistancePriority(.required, for: .horizontal)

        texts.axis = .vertical
        texts.spacing = Theme.Space.xxs / 2
        let row = UIStackView(arrangedSubviews: [ring, texts, percent])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.s
        row.translatesAutoresizingMaskIntoConstraints = false

        addSubview(glass)
        glass.contentView.addSubview(row)
        NSLayoutConstraint.activate([
            ring.widthAnchor.constraint(equalToConstant: Self.ringSize),
            ring.heightAnchor.constraint(equalToConstant: Self.ringSize),
            texts.widthAnchor.constraint(lessThanOrEqualToConstant: Self.textWidth),
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: glass.contentView.topAnchor, constant: Theme.Space.s),
            row.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor, constant: -Theme.Space.s),
            row.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: Theme.Space.s),
            row.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -Theme.Space.m),
        ])
    }
}

/// The card's ring: a turning arc while the server cannot say how long a step takes, an arc that fills while it can, a tick
/// once the subtitles are on and a warning when there are none.
@MainActor
private final class MakingRing: UIView {
    private static let thickness = points(phone: 3, tv: 6)
    private static let turningArc = 0.28

    private let track = CAShapeLayer()
    private let arc = CAShapeLayer()
    private let symbol = UIImageView()

    init() {
        super.init(frame: .zero)
        for ring in [track, arc] {
            ring.fillColor = nil
            ring.lineWidth = Self.thickness
            ring.lineCap = .round
            layer.addSublayer(ring)
        }
        track.strokeColor = UIColor.white.withAlphaComponent(0.2).cgColor
        arc.strokeColor = Theme.Color.accent.cgColor
        arc.strokeEnd = 0
        symbol.contentMode = .center
        symbol.tintColor = Theme.Color.accent
        symbol.alpha = 0
        addSubview(symbol)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        symbol.frame = bounds
        let side = min(bounds.width, bounds.height)
        let path = UIBezierPath(arcCenter: .zero, radius: (side - Self.thickness) / 2, startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true).cgPath
        for ring in [track, arc] {
            ring.path = path
            ring.position = CGPoint(x: bounds.midX, y: bounds.midY)
        }
    }

    func show(_ status: SubtitleMakingStatus) {
        switch status {
        case .working:
            setSymbol(nil)
            fill(to: status.fraction)
        case .ready:
            setSymbol("checkmark")
            fill(to: 1)
        case .unlisted:
            setSymbol("clock")
            fill(to: 1)
        case .failed:
            setSymbol("exclamationmark.triangle.fill")
        }
        let failed = if case .failed = status { true } else { false }
        track.isHidden = failed
        arc.isHidden = failed
    }

    private func fill(to fraction: Double?) {
        turn(fraction == nil)
        CATransaction.begin()
        CATransaction.setAnimationDuration(fraction == nil ? 0.3 : 0.9)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
        arc.strokeEnd = fraction ?? Self.turningArc
        CATransaction.commit()
    }

    /// Turns the arc round once a second, or has it breathe under Reduce Motion.
    private func turn(_ turns: Bool) {
        guard turns else { return arc.removeAnimation(forKey: "turn") }
        guard arc.animation(forKey: "turn") == nil else { return }
        let still = UIAccessibility.isReduceMotionEnabled
        let animation = CABasicAnimation(keyPath: still ? "opacity" : "transform.rotation.z")
        animation.fromValue = still ? 1 : 0
        animation.toValue = still ? 0.35 : 2 * Double.pi
        animation.duration = 1.1
        animation.autoreverses = still
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.preferredFrameRateRange = (still ? MidgarFrameRate.ambient : .drift).range()
        arc.add(animation, forKey: "turn")
    }

    private func setSymbol(_ name: String?) {
        let size = points(phone: 12, tv: 24) * (name == "exclamationmark.triangle.fill" ? 1.6 : 1)
        if let name { symbol.image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .bold)) }
        UIView.animate(withDuration: 0.25) { self.symbol.alpha = name == nil ? 0 : 1 }
    }
}
