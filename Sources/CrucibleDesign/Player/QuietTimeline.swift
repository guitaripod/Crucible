import CrucibleCore
import UIKit

/// Picture First's only marks: a hairline for the title, filled to where the scrub points, and the time beside it. It goes
/// where `QuietReadout` says, in the black around the picture whenever there is some, and it never takes a touch. On a
/// phone held like a laptop it runs across the base under the crease instead, where it covers nothing and can stay.
@MainActor
package final class QuietTimeline: UIView {
    package struct Style: Sendable {
        let line: CGFloat
        let time: CGFloat
        let detail: CGFloat
        let hint: CGFloat
        let inset: CGFloat
        let gap: CGFloat

        package static let touch = Style(line: 2, time: 15, detail: 13, hint: 13, inset: 16, gap: 8)
        package static let television = Style(line: 5, time: 34, detail: 26, hint: 26, inset: 90, gap: 16)
    }

    private let style: Style
    private let readout = UIView()
    private let track = CALayer()
    private let fill = CALayer()
    private let originTick = CALayer()
    private let timeLabel = UILabel()
    private let detailLabel = UILabel()
    private let hintLabel = UILabel()
    private var spot: QuietReadout.Spot = .over(line: 0)
    private var picture: CGRect = .zero
    private var base: CGRect?
    private var place: Double = 0
    private var origin: Double?
    private var hintTask: Task<Void, Never>?

    package init(style: Style) {
        self.style = style
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        track.backgroundColor = UIColor.white.withAlphaComponent(0.24).cgColor
        fill.backgroundColor = UIColor.white.withAlphaComponent(0.92).cgColor
        originTick.backgroundColor = UIColor.white.withAlphaComponent(0.7).cgColor
        for layer in [track, fill, originTick] {
            layer.cornerRadius = style.line / 2
            layer.actions = ["position": NSNull(), "bounds": NSNull(), "frame": NSNull(), "hidden": NSNull()]
            readout.layer.addSublayer(layer)
        }
        Self.configure(timeLabel, size: style.time, weight: .semibold, color: .white)
        Self.configure(detailLabel, size: style.detail, weight: .medium, color: UIColor.white.withAlphaComponent(0.72))
        Self.configure(hintLabel, size: style.hint, weight: .medium, color: UIColor.white.withAlphaComponent(0.62))
        hintLabel.textAlignment = .center
        hintLabel.numberOfLines = 2
        hintLabel.alpha = 0
        readout.isUserInteractionEnabled = false
        readout.alpha = 0
        readout.addSubview(timeLabel)
        readout.addSubview(detailLabel)
        addSubview(readout)
        addSubview(hintLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func configure(_ label: UILabel, size: CGFloat, weight: UIFont.Weight, color: UIColor) {
        label.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedDigitSystemFont(ofSize: size, weight: weight))
        label.adjustsFontForContentSizeCategory = true
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        label.textColor = color
        label.layer.shadowColor = UIColor.black.cgColor
        label.layer.shadowOpacity = 0.55
        label.layer.shadowRadius = 4
        label.layer.shadowOffset = CGSize(width: 0, height: 1)
    }

    /// Where the picture is in this view, and where the readout goes around it; `base`, the region under a crease, takes the
    /// readout instead when there is one.
    package func place(spot: QuietReadout.Spot, picture: CGRect, base: CGRect?) {
        guard spot != self.spot || picture != self.picture || base != self.base else { return }
        self.spot = spot
        self.picture = picture
        self.base = base
        setNeedsLayout()
    }

    /// The scrub points `place` along the title (0 to 1) at `time`; `detail` says how far it moved or what it rests on, and
    /// `origin`, where it began, gets a mark of its own while it is away from there.
    package func show(place: Double, time: String, detail: String?, origin: Double?) {
        self.place = min(max(place, 0), 1)
        self.origin = origin
        timeLabel.text = time
        detailLabel.text = detail
        detailLabel.isHidden = detail?.isEmpty != false
        setNeedsLayout()
    }

    /// Shows or hides the readout, faded unless Reduce Motion asks for none; `dimmed` leaves it faint, for a base that keeps
    /// it while nobody touches it.
    package func setShown(_ shown: Bool, dimmed: Bool = false, animated: Bool = true) {
        let target: CGFloat = shown ? (dimmed ? 0.42 : 1) : 0
        guard readout.alpha != target else { return }
        let apply = { self.readout.alpha = target }
        guard animated, !UIAccessibility.isReduceMotionEnabled else { return apply() }
        UIView.animate(withDuration: shown ? 0.12 : 0.35, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
    }

    package var isShown: Bool { readout.alpha > 0.01 }

    /// How much room the readout takes around its hairline at the text size now, for a title whose longest time reads
    /// `longest`: the time and its gap under the line, and a bar that holds the time or what is left, whichever is wider.
    package func reach(longest: String) -> QuietReadout.Reach {
        let time = (longest as NSString).size(withAttributes: [.font: timeLabel.font as Any]).width
        let left = ("−" + longest as NSString).size(withAttributes: [.font: detailLabel.font as Any]).width
        return QuietReadout.Reach(beneath: Double(style.line / 2 + style.gap + timeLabel.font.lineHeight),
                                  aside: Double(max(time, left).rounded(.up) + style.gap * 2))
    }

    /// The line that says how the hand moves here, under the picture for a few seconds.
    package func showHint(_ text: String, for seconds: Double = 4.5) {
        hintTask?.cancel()
        hintLabel.text = text
        setNeedsLayout()
        UIView.animate(withDuration: 0.3) { self.hintLabel.alpha = 1 }
        hintTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            UIView.animate(withDuration: 0.6) { self.hintLabel.alpha = 0 }
        }
    }

    package override func layoutSubviews() {
        super.layoutSubviews()
        readout.frame = bounds
        guard picture.width > 0 else { return }
        let lineFrame = lineFrame()
        track.frame = lineFrame
        fill.frame = CGRect(x: lineFrame.minX, y: lineFrame.minY, width: lineFrame.width * place, height: lineFrame.height)
        if let origin, abs(origin - place) * lineFrame.width > 6 {
            originTick.isHidden = false
            originTick.frame = CGRect(x: lineFrame.minX + lineFrame.width * origin - style.line / 2, y: lineFrame.midY - style.line * 2.5,
                                      width: style.line, height: style.line * 5)
        } else {
            originTick.isHidden = true
        }
        layoutLabels(along: lineFrame)
        layoutHint()
    }

    private func lineFrame() -> CGRect {
        if let base {
            let inset = style.inset * 1.5
            return CGRect(x: base.minX + inset, y: base.minY + base.height * 0.42, width: max(base.width - inset * 2, 0), height: style.line)
        }
        let inset = min(style.inset, picture.width * 0.08)
        return CGRect(x: picture.minX + inset, y: spot.line - style.line / 2, width: max(picture.width - inset * 2, 0), height: style.line)
    }

    private func layoutLabels(along line: CGRect) {
        let time = timeLabel.intrinsicContentSize
        let detail = detailLabel.isHidden ? .zero : detailLabel.intrinsicContentSize
        if base == nil, case .beside(_, let bar) = spot {
            let width = max(bar - style.gap * 2, 0)
            timeLabel.textAlignment = .center
            detailLabel.textAlignment = .center
            timeLabel.frame = CGRect(x: picture.minX - bar + style.gap, y: line.midY - time.height / 2, width: width, height: time.height)
            detailLabel.frame = CGRect(x: picture.maxX + style.gap, y: line.midY - detail.height / 2, width: width, height: detail.height)
            return
        }
        let group = time.width + (detail.width > 0 ? style.gap + detail.width : 0)
        let head = line.minX + line.width * place
        let lower = line.minX
        let upper = line.maxX - group
        let x = min(max(head - group / 2, lower), max(lower, upper))
        let below = base != nil || isUnder
        let y = below ? line.maxY + style.gap : line.minY - style.gap - time.height
        timeLabel.textAlignment = .natural
        detailLabel.textAlignment = .natural
        timeLabel.frame = CGRect(x: x, y: y, width: time.width, height: time.height)
        detailLabel.frame = CGRect(x: x + time.width + style.gap, y: y + (time.height - detail.height) / 2, width: detail.width, height: detail.height)
    }

    private var isUnder: Bool {
        if case .under = spot { return true }
        return false
    }

    /// The hint sits in the black under the picture, clear of the time under the hairline, when there is room there; else in
    /// the black over the picture; else just above the hairline.
    private func layoutHint() {
        guard hintLabel.alpha > 0 || hintTask != nil else { return }
        let width = min(bounds.width - style.inset * 2, style.hint * 43)
        let size = hintLabel.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        let clearOfTime = isUnder ? lineFrame().maxY + style.gap * 2 + timeLabel.intrinsicContentSize.height : picture.maxY + style.gap
        let under = max(picture.maxY + (bounds.maxY - picture.maxY) * 0.3, clearOfTime)
        let over = picture.minY - bounds.minY
        let y: CGFloat
        if let base {
            y = base.maxY - size.height - style.inset
        } else if under + size.height <= bounds.maxY - style.gap {
            y = under
        } else if over >= size.height + style.gap * 2 {
            y = bounds.minY + (over - size.height) / 2
        } else {
            y = spot.line - style.gap * 4 - size.height
        }
        hintLabel.frame = CGRect(x: (bounds.width - width) / 2, y: y, width: width, height: size.height)
    }
}
