import CrucibleDesign
import CrucibleStats
import UIKit

/// The shared card language of the Statistics screen: a surface card with a hairline, a headline
/// title, an optional trailing accessory and one content view. Three appearances keep the page from
/// reading as one repeated card: `surface` for most, `ember` for the viewing rhythm, and `bleed`
/// for charts that run edge to edge under the card's title.
package final class StatsCardView: UIView {
    package enum Appearance {
        case surface
        case ember
        case bleed
    }

    private let appearance: Appearance
    private let metrics: StatsMetrics
    private let gradient = CAGradientLayer()

    package init(
        title: String?,
        accessory: UIView? = nil,
        subtitle: String? = nil,
        appearance: Appearance = .surface,
        content: UIView,
        contentHeight: CGFloat? = nil,
        accessibilityLabelText: String? = nil,
        metrics: StatsMetrics = .platform
    ) {
        self.appearance = appearance
        self.metrics = metrics
        super.init(frame: .zero)
        backgroundColor = StatsStyle.cardBackground
        layer.cornerRadius = StatsStyle.cornerRadius
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.borderWidth = metrics.card.borderWidth
        applyBorderColor()

        if appearance == .ember {
            layer.insertSublayer(gradient, at: 0)
            applyGradient()
        }

        var arranged = [UIView]()
        if let header = makeHeader(title: title, subtitle: subtitle, accessory: accessory) {
            arranged.append(header)
        }
        let contentWrap = UIView()
        content.translatesAutoresizingMaskIntoConstraints = false
        contentWrap.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: contentWrap.topAnchor),
            content.bottomAnchor.constraint(equalTo: contentWrap.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: contentWrap.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: contentWrap.trailingAnchor),
        ])
        arranged.append(contentWrap)

        arranged.append(Self.makeSlack())

        let stack = UIStackView(arrangedSubviews: arranged)
        stack.axis = .vertical
        stack.spacing = metrics.card.spacing
        stack.setCustomSpacing(0, after: contentWrap)
        stack.isLayoutMarginsRelativeArrangement = true
        let horizontal = appearance == .bleed ? 0 : metrics.card.inset
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(
            top: metrics.card.inset,
            leading: horizontal,
            bottom: metrics.card.inset,
            trailing: horizontal
        )
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        if let contentHeight {
            content.heightAnchor.constraint(equalToConstant: contentHeight).isActive = true
        }
        if let accessibilityLabelText {
            isAccessibilityElement = true
            accessibilityTraits = .image
            accessibilityLabel = accessibilityLabelText
        }

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: StatsCardView, _: UITraitCollection) in
            view.applyBorderColor()
            view.applyGradient()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    package override func layoutSubviews() {
        super.layoutSubviews()
        guard appearance == .ember else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
    }

    /// Takes what is left where the card is given more height than it needs, and nothing where the card is asked what it needs: a cell
    /// asks at the fitting level, so the slack has to want to be gone a little more than that or the card keeps the height it was guessed at.
    private static func makeSlack() -> UIView {
        let slack = UIView()
        let none = slack.heightAnchor.constraint(equalToConstant: 0)
        none.priority = .fittingSizeLevel + 1
        none.isActive = true
        return slack
    }

    /// Holds `header` to its words: a row lined up by its first line has no height of its own, and would take the card's slack above them.
    private static func keepHeight(of header: UIView, at words: UIView) {
        for edge in [header.topAnchor.constraint(equalTo: words.topAnchor), header.bottomAnchor.constraint(equalTo: words.bottomAnchor)] {
            edge.priority = .defaultLow
            edge.isActive = true
        }
    }

    /// The title block with an optional quiet second line, and the accessory kept on the first line.
    private func makeHeader(title: String?, subtitle: String?, accessory: UIView?) -> UIView? {
        guard title != nil || subtitle != nil || accessory != nil else { return nil }
        let titleStack = UIStackView()
        titleStack.axis = .vertical
        titleStack.spacing = 2
        if let title {
            let titleLabel = UILabel()
            titleLabel.text = title
            titleLabel.font = Theme.Font.headline
            titleLabel.adjustsFontForContentSizeCategory = true
            titleLabel.textColor = Theme.Color.label
            titleLabel.numberOfLines = 0
            titleLabel.accessibilityTraits = .header
            titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
            titleStack.addArrangedSubview(titleLabel)
        }
        if let subtitle, !subtitle.isEmpty {
            let subtitleLabel = UILabel()
            subtitleLabel.text = subtitle
            subtitleLabel.font = Theme.Font.footnote
            subtitleLabel.adjustsFontForContentSizeCategory = true
            subtitleLabel.textColor = Theme.Color.labelSecondary
            subtitleLabel.numberOfLines = 0
            titleStack.addArrangedSubview(subtitleLabel)
        }
        let header = UIStackView(arrangedSubviews: [titleStack] + (accessory.map { [$0] } ?? []))
        header.axis = .horizontal
        header.alignment = .firstBaseline
        header.spacing = metrics.card.headerSpacing
        Self.keepHeight(of: header, at: titleStack)

        guard appearance == .bleed else { return header }
        let wrap = UIView()
        header.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(header)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: wrap.topAnchor),
            header.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
            header.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: metrics.card.inset),
            header.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -metrics.card.inset),
        ])
        return wrap
    }

    private func applyBorderColor() {
        switch appearance {
        case .surface, .bleed:
            layer.borderColor = StatsStyle.hairline.resolvedColor(with: traitCollection).cgColor
        case .ember:
            layer.borderColor = StatsStyle.accent.withAlphaComponent(0.24).resolvedColor(with: traitCollection).cgColor
        }
    }

    private func applyGradient() {
        guard appearance == .ember else { return }
        gradient.colors = [
            StatsStyle.accent.withAlphaComponent(0.16).resolvedColor(with: traitCollection).cgColor,
            StatsStyle.accent.withAlphaComponent(0.04).resolvedColor(with: traitCollection).cgColor,
            UIColor.clear.cgColor,
        ]
        gradient.locations = [0, 0.45, 1]
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
    }
}

/// Full-width Week / Month / Year / All segmented control on raised surface tokens.
package final class StatsRangeControl: UIView {
    package var onRange: ((StatsRange) -> Void)?

    private let segmented = UISegmentedControl(items: StatsRange.allCases.map(\.title))

    package init(metrics: StatsMetrics = .platform) {
        super.init(frame: .zero)
        let font = metrics.rangeControl.font.uiFont
        segmented.backgroundColor = Theme.Color.surfaceRaised
        segmented.selectedSegmentTintColor = Theme.Color.surfaceHigh
        segmented.setTitleTextAttributes([
            .foregroundColor: Theme.Color.labelSecondary,
            .font: font,
        ], for: .normal)
        segmented.setTitleTextAttributes([
            .foregroundColor: Theme.Color.label,
            .font: font,
        ], for: .selected)
        segmented.accessibilityLabel = String(localized: "Time range")
        segmented.addAction(UIAction { [weak self] _ in
            guard let self, let selected = StatsRange(rawValue: segmented.selectedSegmentIndex) else { return }
            Haptics.selection()
            onRange?(selected)
        }, for: .valueChanged)

        segmented.translatesAutoresizingMaskIntoConstraints = false
        addSubview(segmented)
        NSLayoutConstraint.activate([
            segmented.topAnchor.constraint(equalTo: topAnchor),
            segmented.bottomAnchor.constraint(equalTo: bottomAnchor),
            segmented.leadingAnchor.constraint(equalTo: leadingAnchor),
            segmented.trailingAnchor.constraint(equalTo: trailingAnchor),
            segmented.heightAnchor.constraint(greaterThanOrEqualToConstant: metrics.rangeControl.minHeight),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    package func select(_ range: StatsRange) {
        segmented.selectedSegmentIndex = range.rawValue
    }
}

/// The ember hero: verdict eyebrow, a huge count-up number with its unit, and two quiet lines.
package final class StatsHeroView: UIView {
    private let gradient = CAGradientLayer.ember()
    private let eyebrowLabel = UILabel()
    private let periodPill = UIView()
    private let periodLabel = UILabel()
    private let odometer = CountUpOdometerView()
    private let unitLabel = UILabel()
    private let detailLabel = UILabel()
    private let sinceLabel = UILabel()

    package init(metrics: StatsMetrics = .platform) {
        super.init(frame: .zero)
        layer.cornerRadius = StatsStyle.heroCornerRadius
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.borderWidth = metrics.hero.borderWidth
        layer.borderColor = Theme.Color.artHairline.cgColor

        layer.insertSublayer(gradient, at: 0)

        eyebrowLabel.font = Theme.Font.caption2
        eyebrowLabel.textColor = Theme.Color.emberEyebrow
        eyebrowLabel.numberOfLines = 0

        periodLabel.font = Theme.Font.caption2
        periodLabel.adjustsFontForContentSizeCategory = true
        periodLabel.textColor = Theme.Color.onArt
        periodLabel.numberOfLines = 1
        periodLabel.translatesAutoresizingMaskIntoConstraints = false
        periodPill.backgroundColor = UIColor.white.withAlphaComponent(0.14)
        periodPill.layer.cornerRadius = 9
        periodPill.layer.cornerCurve = .continuous
        periodPill.addSubview(periodLabel)
        NSLayoutConstraint.activate([
            periodLabel.topAnchor.constraint(equalTo: periodPill.topAnchor, constant: 3),
            periodLabel.bottomAnchor.constraint(equalTo: periodPill.bottomAnchor, constant: -3),
            periodLabel.leadingAnchor.constraint(equalTo: periodPill.leadingAnchor, constant: 8),
            periodLabel.trailingAnchor.constraint(equalTo: periodPill.trailingAnchor, constant: -8),
        ])
        periodPill.setContentHuggingPriority(.required, for: .horizontal)
        periodPill.setContentCompressionResistancePriority(.required, for: .horizontal)
        periodPill.isHidden = true
        periodPill.accessibilityElementsHidden = true

        odometer.font = metrics.hero.odometerFont.uiFont
        odometer.textColor = Theme.Color.onArt
        odometer.setContentHuggingPriority(.required, for: .horizontal)
        odometer.setContentCompressionResistancePriority(.required, for: .horizontal)

        unitLabel.font = metrics.hero.unitFont.uiFont
        unitLabel.adjustsFontForContentSizeCategory = true
        unitLabel.textColor = Theme.Color.onArtMuted

        detailLabel.font = Theme.Font.subheadline
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.textColor = Theme.Color.onArtMuted
        detailLabel.numberOfLines = 0

        sinceLabel.font = Theme.Font.footnote
        sinceLabel.adjustsFontForContentSizeCategory = true
        sinceLabel.textColor = UIColor.white.withAlphaComponent(0.65)
        sinceLabel.numberOfLines = 0

        let numberRow = UIView()
        for view in [odometer, unitLabel] {
            view.translatesAutoresizingMaskIntoConstraints = false
            numberRow.addSubview(view)
        }
        NSLayoutConstraint.activate([
            odometer.topAnchor.constraint(equalTo: numberRow.topAnchor),
            odometer.bottomAnchor.constraint(equalTo: numberRow.bottomAnchor),
            odometer.leadingAnchor.constraint(equalTo: numberRow.leadingAnchor),
            unitLabel.leadingAnchor.constraint(equalTo: odometer.trailingAnchor, constant: metrics.hero.unitSpacing),
            unitLabel.trailingAnchor.constraint(lessThanOrEqualTo: numberRow.trailingAnchor),
            unitLabel.lastBaselineAnchor.constraint(equalTo: odometer.textBaselineAnchor),
        ])

        let eyebrowRow = UIStackView(arrangedSubviews: [eyebrowLabel, UIView(), periodPill])
        eyebrowRow.axis = .horizontal
        eyebrowRow.alignment = .center
        eyebrowRow.spacing = 8

        let stack = UIStackView(arrangedSubviews: [eyebrowRow, numberRow, detailLabel, sinceLabel])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = metrics.hero.stackSpacing
        stack.setCustomSpacing(metrics.hero.eyebrowSpacing, after: eyebrowRow)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: metrics.hero.inset),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -metrics.hero.inset),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: metrics.hero.inset),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -metrics.hero.inset),
        ])

        isAccessibilityElement = true
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    package override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
    }

    /// Fills the hero and, unless Reduce Motion is on or `animate` is false, counts the number up.
    /// `period` is the exact window ("Jan 1 – Dec 6") shown as a pill beside the eyebrow.
    package func configure(eyebrow: String, value: Int, unit: String, detail: String, since: String, period: String? = nil, animate: Bool) {
        eyebrowLabel.attributedText = NSAttributedString(string: eyebrow.uppercased(), attributes: [.kern: 1.0])
        eyebrowLabel.isHidden = eyebrow.isEmpty
        if let period, !period.isEmpty {
            periodLabel.text = period.uppercased()
            periodPill.isHidden = false
        } else {
            periodPill.isHidden = true
        }
        unitLabel.text = unit
        detailLabel.text = detail
        sinceLabel.text = since
        odometer.setValue(value, animated: animate)
        accessibilityLabel = [eyebrow, String(localized: "\(value) \(unit)"), detail, period, since].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
    }
}

/// "less ▪▪▪ more" legend that sits on the right of the Activity card title.
package final class StatsHeatLegendView: UIView {
    package init(metrics: StatsMetrics = .platform) {
        super.init(frame: .zero)

        let less = Self.caption(String(localized: "less"))
        let more = Self.caption(String(localized: "more"))
        let swatches = [StatsStyle.heatColor(level: 0), StatsStyle.heatColor(level: 2), StatsStyle.heatColor(level: 5)].map { Self.swatch($0, metrics: metrics.heatLegend) }

        let stack = UIStackView(arrangedSubviews: [less] + swatches + [more])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = metrics.heatLegend.spacing
        stack.setCustomSpacing(metrics.heatLegend.captionGap, after: less)
        stack.setCustomSpacing(metrics.heatLegend.captionGap, after: swatches[2])
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func caption(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = Theme.Font.caption1Regular
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.labelSecondary
        label.setContentHuggingPriority(.required, for: .horizontal)
        return label
    }

    private static func swatch(_ color: UIColor, metrics: StatsMetrics.HeatLegend) -> UIView {
        let view = UIView()
        view.backgroundColor = color
        view.layer.cornerRadius = metrics.swatchCorner
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: metrics.swatch),
            view.heightAnchor.constraint(equalToConstant: metrics.swatch),
        ])
        return view
    }
}
