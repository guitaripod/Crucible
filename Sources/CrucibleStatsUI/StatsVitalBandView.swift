import CrucibleDesign
import CrucibleStats
import MidgarCore
import UIKit

/// The vitals band: one wide card that leads with the range's defining number and its sparkline,
/// then sets the other figures in a quiet grid under a hairline. It replaces the equal KPI tiles so
/// the top of the page has a hierarchy instead of five of the same card.
package final class StatsVitalBandView: UIView {
    private let metrics: StatsMetrics
    private let leadTitle = UILabel()
    private let leadValue = UILabel()
    private let leadCaption = UILabel()
    private let sparkline = VitalSparklineView()
    private let hairline = UIView()
    private let figuresStack = UIStackView()
    private var figures: [StatsPage.Tile] = []
    private var columns = 2

    package init(metrics: StatsMetrics = .platform) {
        self.metrics = metrics
        super.init(frame: .zero)
        backgroundColor = StatsStyle.cardBackground
        layer.cornerRadius = StatsStyle.cornerRadius
        layer.cornerCurve = .continuous
        layer.borderWidth = metrics.card.borderWidth

        leadTitle.font = Theme.Font.caption2
        leadTitle.adjustsFontForContentSizeCategory = true
        leadTitle.textColor = Theme.Color.labelTertiary
        leadTitle.numberOfLines = 1

        leadValue.font = Theme.Font.scaled(Self.leadStyle, 40, .heavy, maximum: 48)
        leadValue.adjustsFontForContentSizeCategory = true
        leadValue.textColor = Theme.Color.label
        leadValue.adjustsFontSizeToFitWidth = true
        leadValue.minimumScaleFactor = 0.6

        leadCaption.font = Theme.Font.footnote
        leadCaption.adjustsFontForContentSizeCategory = true
        leadCaption.textColor = Theme.Color.labelSecondary
        leadCaption.numberOfLines = 1

        sparkline.setContentHuggingPriority(.required, for: .horizontal)
        sparkline.setContentCompressionResistancePriority(.required, for: .horizontal)

        hairline.backgroundColor = StatsStyle.hairline

        figuresStack.axis = .vertical
        figuresStack.spacing = 14

        let textStack = UIStackView(arrangedSubviews: [leadTitle, leadValue, leadCaption])
        textStack.axis = .vertical
        textStack.spacing = 4
        textStack.setCustomSpacing(2, after: leadTitle)

        let leadRow = UIStackView(arrangedSubviews: [textStack, sparkline])
        leadRow.axis = .horizontal
        leadRow.alignment = .center
        leadRow.spacing = 16

        let stack = UIStackView(arrangedSubviews: [leadRow, hairline, figuresStack])
        stack.axis = .vertical
        stack.spacing = metrics.card.inset
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: metrics.card.inset),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -metrics.card.inset),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: metrics.card.inset),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -metrics.card.inset),
            sparkline.widthAnchor.constraint(equalToConstant: 96),
            sparkline.heightAnchor.constraint(equalToConstant: 40),
            hairline.heightAnchor.constraint(equalToConstant: 0.5),
        ])

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: StatsVitalBandView, _: UITraitCollection) in
            view.hairline.backgroundColor = StatsStyle.hairline
            view.layer.borderColor = StatsStyle.hairline.resolvedColor(with: view.traitCollection).cgColor
        }
        layer.borderColor = StatsStyle.hairline.resolvedColor(with: traitCollection).cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static var leadStyle: UIFont.TextStyle {
        #if os(tvOS)
        return .title1
        #else
        return .largeTitle
        #endif
    }

    package override func layoutSubviews() {
        super.layoutSubviews()
        let next = bounds.width >= 520 ? 4 : 2
        guard next != columns else { return }
        columns = next
        rebuildFigures()
        measureAgain()
    }

    /// Has the cell that holds the band take the height of the new number of columns; it was measured at the old one.
    private func measureAgain() {
        sequence(first: self as UIView, next: \.superview).first { $0 is UICollectionViewCell }?.invalidateIntrinsicContentSize()
    }

    package func configure(_ tiles: [StatsPage.Tile]) {
        guard let lead = tiles.first else { return }
        leadTitle.attributedText = NSAttributedString(string: lead.title.uppercased(), attributes: [.kern: 0.9])
        leadValue.text = lead.value
        leadCaption.text = lead.caption
        leadCaption.isHidden = lead.caption?.isEmpty != false
        sparkline.setValues(lead.sparkline, animated: !UIAccessibility.isReduceMotionEnabled)
        figures = Array(tiles.dropFirst().prefix(4))
        rebuildFigures()
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        accessibilityLabel = tiles.map { [$0.title, $0.value, $0.caption].compactMap { $0 }.joined(separator: " ") }.joined(separator: ", ")
        animateIn()
    }

    private func rebuildFigures() {
        figuresStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var rows = [UIStackView]()
        var row: UIStackView?
        for (index, tile) in figures.enumerated() {
            if index % columns == 0 {
                let next = UIStackView()
                next.axis = .horizontal
                next.distribution = .fillEqually
                next.alignment = .top
                next.spacing = 12
                rows.append(next)
                row = next
            }
            row?.addArrangedSubview(VitalFigureView(tile: tile, metrics: metrics))
        }
        rows.forEach(figuresStack.addArrangedSubview)
        figuresStack.isHidden = figures.isEmpty
    }

    private func animateIn() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let views = [leadValue, leadTitle, leadCaption, sparkline] + figuresStack.arrangedSubviews.flatMap { ($0 as? UIStackView)?.arrangedSubviews ?? [] }
        for (index, view) in views.enumerated() {
            view.alpha = 0
            view.transform = CGAffineTransform(translationX: 0, y: 6)
            UIView.animate(withDuration: 0.32, delay: 0.03 * Double(index), options: [.curveEaseOut, .beginFromCurrentState]) {
                view.alpha = 1
                view.transform = .identity
            }
        }
    }
}

/// One quiet figure of the band: a tinted symbol, the title, the value and an optional suffix.
private final class VitalFigureView: UIView {
    init(tile: StatsPage.Tile, metrics: StatsMetrics) {
        super.init(frame: .zero)

        let symbol = UIImageView(image: UIImage(systemName: tile.systemImage))
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: metrics.tile.symbolPointSize, weight: .semibold)
        symbol.tintColor = StatsStyle.accent
        symbol.contentMode = .scaleAspectFit
        symbol.setContentHuggingPriority(.required, for: .horizontal)

        let title = UILabel()
        title.text = tile.title.uppercased()
        title.font = Theme.Font.caption2
        title.adjustsFontForContentSizeCategory = true
        title.textColor = Theme.Color.labelTertiary
        title.numberOfLines = 1
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.7

        let caption = UILabel()
        caption.text = tile.caption
        caption.font = Theme.Font.caption2Regular
        caption.adjustsFontForContentSizeCategory = true
        caption.textColor = Theme.Color.labelTertiary
        caption.numberOfLines = 1

        let value = UILabel()
        value.text = tile.value
        value.font = metrics.tile.valueFont.uiFont
        value.adjustsFontForContentSizeCategory = true
        value.textColor = Theme.Color.label
        value.adjustsFontSizeToFitWidth = true
        value.minimumScaleFactor = 0.6

        let titleRow = UIStackView(arrangedSubviews: [symbol, title])
        titleRow.axis = .horizontal
        titleRow.spacing = 4
        titleRow.alignment = .center

        let valueRow = UIStackView(arrangedSubviews: [value, caption])
        valueRow.axis = .horizontal
        valueRow.spacing = 4
        valueRow.alignment = .lastBaseline

        let stack = UIStackView(arrangedSubviews: [titleRow, valueRow])
        stack.axis = .vertical
        stack.spacing = metrics.tile.valueSpacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
        ])

        isAccessibilityElement = true
        accessibilityTraits = .staticText
        accessibilityLabel = [tile.title, tile.value, tile.caption].compactMap { $0 }.joined(separator: ", ")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// The lead figure's line: a stroke-only ember sparkline, so it sits on the card without the tinted
/// box an area chart would draw behind it.
private final class VitalSparklineView: UIView {
    private let shape = CAShapeLayer()
    private var values: [Int] = []
    private var pendingAnimation = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        shape.fillColor = nil
        shape.lineWidth = 2
        shape.lineCap = .round
        shape.lineJoin = .round
        layer.addSublayer(shape)
        isHidden = true
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: VitalSparklineView, _: UITraitCollection) in
            view.applyColor()
        }
        applyColor()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setValues(_ newValues: [Int], animated: Bool) {
        values = newValues
        let hasShape = newValues.count >= 2 && newValues.contains { $0 != 0 }
        isHidden = !hasShape
        pendingAnimation = hasShape && animated && !UIAccessibility.isReduceMotionEnabled
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !isHidden, bounds.width > 4, bounds.height > 4 else { return }
        let rect = bounds.insetBy(dx: 1, dy: 2)
        let low = values.min() ?? 0
        let span = Double((values.max() ?? 0) - low)
        let denominator = CGFloat(max(1, values.count - 1))
        let path = UIBezierPath()
        for (index, value) in values.enumerated() {
            let normalized = span == 0 ? 0.5 : (Double(value - low) / span)
            let point = CGPoint(
                x: rect.minX + rect.width * CGFloat(index) / denominator,
                y: rect.maxY - rect.height * CGFloat(normalized)
            )
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.frame = bounds
        shape.path = path.cgPath
        CATransaction.commit()
        if pendingAnimation {
            pendingAnimation = false
            let animation = CABasicAnimation(keyPath: "strokeEnd")
            animation.preferredFrameRateRange = MidgarFrameRate.motion.range()
            animation.fromValue = 0
            animation.toValue = 1
            animation.duration = 0.55
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            shape.add(animation, forKey: "draw")
        }
    }

    private func applyColor() {
        shape.strokeColor = Theme.Color.accent.resolvedColor(with: traitCollection).cgColor
    }
}
