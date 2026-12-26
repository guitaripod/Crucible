import CrucibleDesign
import CrucibleStats
import MidgarCore
import UIKit

/// A thin proportional bar: each slice's width is its share, in the categorical palette, with a
/// left-to-right reveal. Used by the taste card and the library card so both read as one ribbon
/// language rather than another list.
package final class StatsSpectrumBar: UIView {
    private let bar = SpectrumLayer()
    private let corner: CGFloat
    private let gap: CGFloat = 2

    package init(height: CGFloat = 14, corner: CGFloat = 7) {
        self.corner = corner
        super.init(frame: .zero)
        bar.contentsScale = UIScreen.main.scale
        bar.cornerRadius = corner
        bar.corner = corner
        layer.addSublayer(bar)
        clipsToBounds = true
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    package override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: corner * 2)
    }

    package override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bar.frame = bounds
        CATransaction.commit()
    }

    package func configure(fractions: [Double], colorIndexes: [Int], animated: Bool, traits: UITraitCollection = .current) {
        bar.fractions = fractions.map { max(0, $0) }
        bar.colors = colorIndexes.enumerated().map { index, colorIndex in
            StatsStyle.categoricalColor(colorIndex).resolvedColor(with: traits).cgColor
        }
        bar.gap = gap
        bar.setNeedsDisplay()
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            bar.progress = 1
            return
        }
        bar.progress = 1
        let animation = CABasicAnimation(keyPath: "progress")
        animation.preferredFrameRateRange = MidgarFrameRate.motion.range()
        animation.fromValue = 0
        animation.toValue = 1
        animation.duration = 0.7
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        bar.add(animation, forKey: "reveal")
    }
}

/// Draws the slices of ``StatsSpectrumBar`` and reveals them as `progress` moves from 0 to 1.
private final class SpectrumLayer: CALayer {
    @NSManaged var progress: CGFloat
    var fractions: [Double] = []
    var colors: [CGColor] = []
    var gap: CGFloat = 2
    var corner: CGFloat = 7

    override class func needsDisplay(forKey key: String) -> Bool {
        key == "progress" || super.needsDisplay(forKey: key)
    }

    override func draw(in context: CGContext) {
        guard !fractions.isEmpty, !colors.isEmpty, bounds.width > 0 else { return }
        let total = max(0.0001, fractions.reduce(0, +))
        let gaps = gap * CGFloat(max(0, fractions.count - 1))
        let usable = max(0, (bounds.width - gaps) * max(0, min(1, progress)))
        var x: CGFloat = 0
        for (index, fraction) in fractions.enumerated() {
            let share = CGFloat(fraction / total)
            let width = max(3, (bounds.width - gaps) * share)
            let remaining = max(0, usable - x)
            guard remaining > 0.5 else { break }
            let drawn = min(width, remaining)
            let rect = CGRect(x: x, y: 0, width: drawn, height: bounds.height)
            context.setFillColor(colors[min(index, colors.count - 1)])
            context.addPath(CGPath(roundedRect: rect, cornerWidth: min(corner, drawn / 2), cornerHeight: min(corner, drawn / 2), transform: nil))
            context.fillPath()
            x += width + gap
        }
    }
}

/// Your Taste as a spectrum: one ribbon of the genre mix, then the top genres with their share.
package final class StatsTasteSpectrumView: UIView {
    private let bar = StatsSpectrumBar(height: 14)
    private let grid = UIStackView()
    private let metrics: StatsMetrics

    package init(metrics: StatsMetrics = .platform) {
        self.metrics = metrics
        super.init(frame: .zero)
        bar.translatesAutoresizingMaskIntoConstraints = false
        grid.axis = .vertical
        grid.spacing = 8

        let stack = UIStackView(arrangedSubviews: [bar, grid])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: 14),
        ])
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: StatsTasteSpectrumView, _: UITraitCollection) in
            view.bar.configure(fractions: view.fractions, colorIndexes: view.colorIndexes, animated: false)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var fractions: [Double] = []
    private var colorIndexes: [Int] = []

    package func configure(_ genres: [StatsPage.GenreRow]) {
        let top = Array(genres.prefix(4))
        fractions = top.map(\.share)
        colorIndexes = top.map(\.colorIndex)
        bar.configure(fractions: fractions, colorIndexes: colorIndexes, animated: true)

        grid.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for pair in stride(from: 0, to: top.count, by: 2) {
            let row = UIStackView()
            row.axis = .horizontal
            row.distribution = .fillEqually
            row.spacing = 12
            row.addArrangedSubview(makeEntry(top[pair]))
            if pair + 1 < top.count {
                row.addArrangedSubview(makeEntry(top[pair + 1]))
            } else {
                row.addArrangedSubview(UIView())
            }
            grid.addArrangedSubview(row)
        }
        isAccessibilityElement = true
        accessibilityTraits = .image
        accessibilityLabel = top.map { "\($0.title), \(Int(($0.share * 100).rounded())) percent" }.joined(separator: ". ")
    }

    private func makeEntry(_ genre: StatsPage.GenreRow) -> UIView {
        let dot = UIView()
        dot.backgroundColor = StatsStyle.categoricalColor(genre.colorIndex)
        dot.layer.cornerRadius = 3
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 6),
            dot.heightAnchor.constraint(equalToConstant: 6),
        ])

        let title = UILabel()
        title.text = genre.title
        title.font = Theme.Font.subheadline
        title.adjustsFontForContentSizeCategory = true
        title.textColor = Theme.Color.label
        title.lineBreakMode = .byTruncatingTail
        title.numberOfLines = 1

        let value = UILabel()
        value.text = "\(Int((genre.share * 100).rounded()))%"
        value.font = Theme.Font.footnoteSemibold
        value.adjustsFontForContentSizeCategory = true
        value.textColor = Theme.Color.labelSecondary
        value.setContentHuggingPriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [dot, title, value])
        row.axis = .horizontal
        row.spacing = 7
        row.alignment = .center
        return row
    }
}
