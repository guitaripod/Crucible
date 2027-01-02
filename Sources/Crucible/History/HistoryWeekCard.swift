import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// The last seven days at a glance: how many plays, how long they ran and a bar for each day. Tapping opens
/// Statistics on the week it describes.
final class HistoryWeekCardView: UIControl {
    private let cardView = UIView()
    private let gradient = CAGradientLayer()
    private let eyebrowLabel = UILabel()
    private let valueLabel = UILabel()
    private let detailLabel = UILabel()
    private let chevronView = UIImageView()
    private let barsView = HistoryWeekBarsView()
    private let contentStack = UIStackView()
    private var onOpen: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        preferContentHeight()
        buildHierarchy()
        applyStyle()
        addAction(UIAction { [weak self] _ in self?.onOpen?() }, for: .touchUpInside)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = String(localized: "Opens statistics")
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: HistoryWeekCardView, _: UITraitCollection) in
            view.applyBorder()
            view.applyGradient()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { animateHighlight() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = cardView.bounds
        CATransaction.commit()
    }

    func configure(with week: HistoryWeek, onOpen: @escaping () -> Void) {
        self.onOpen = onOpen
        valueLabel.text = HistorySummary.playsText(week.playCount)
        var details = [String]()
        if let minutes = week.minutes, let runtime = DetailFormat.runtime(Double(minutes * 60)) {
            details.append(runtime)
        }
        if let title = week.topTitle {
            details.append(title)
        }
        detailLabel.text = details.joined(separator: " · ")
        detailLabel.isHidden = details.isEmpty
        contentStack.setCustomSpacing(details.isEmpty ? 12 : 2, after: valueLabel)
        barsView.configure(days: week.days)

        var spoken = [String(localized: "This week"), HistorySummary.playsText(week.playCount)]
        if let minutes = week.minutes {
            spoken.append(HomeFormat.spoken(Double(minutes * 60)))
        }
        if let title = week.topTitle {
            spoken.append(String(localized: "Most watched: \(title)."))
        }
        accessibilityLabel = spoken.joined(separator: ", ")
    }

    private func buildHierarchy() {
        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.isUserInteractionEnabled = false
        addSubview(cardView)
        cardView.layer.insertSublayer(gradient, at: 0)
        cardView.layer.cornerRadius = 20
        cardView.layer.cornerCurve = .continuous
        cardView.layer.borderWidth = 1
        cardView.layer.masksToBounds = true

        eyebrowLabel.attributedText = NSAttributedString(
            string: String(localized: "THIS WEEK"),
            attributes: [.kern: 1.0]
        )
        eyebrowLabel.font = Theme.Font.scaled(.caption2, 11, .bold, maximum: 16)
        eyebrowLabel.adjustsFontForContentSizeCategory = true
        eyebrowLabel.textColor = Theme.Color.labelTertiary

        chevronView.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        chevronView.tintColor = Theme.Color.labelTertiary
        chevronView.setContentHuggingPriority(.required, for: .horizontal)
        chevronView.setContentCompressionResistancePriority(.required, for: .horizontal)

        let eyebrowRow = UIStackView(arrangedSubviews: [eyebrowLabel, chevronView])
        eyebrowRow.axis = .horizontal
        eyebrowRow.alignment = .center
        eyebrowRow.spacing = Theme.Space.xs

        valueLabel.font = Theme.Font.title1
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.adjustsFontSizeToFitWidth = true
        valueLabel.minimumScaleFactor = 0.65
        valueLabel.textColor = Theme.Color.label

        detailLabel.font = Theme.Font.footnote
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.textColor = Theme.Color.labelSecondary
        detailLabel.numberOfLines = 1
        detailLabel.lineBreakMode = .byTruncatingTail

        contentStack.axis = .vertical
        contentStack.spacing = 2
        contentStack.setCustomSpacing(12, after: detailLabel)
        for view in [eyebrowRow, valueLabel, detailLabel, barsView] {
            contentStack.addArrangedSubview(view)
        }
        contentStack.pin(to: cardView, insets: NSDirectionalEdgeInsets(top: 16, leading: 18, bottom: 16, trailing: 18))

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: topAnchor),
            cardView.bottomAnchor.constraint(equalTo: bottomAnchor),
            cardView.leadingAnchor.constraint(equalTo: leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    private func applyStyle() {
        cardView.backgroundColor = Theme.Color.surface
        applyBorder()
        applyGradient()
    }

    private func applyBorder() {
        traitCollection.performAsCurrent {
            cardView.layer.borderColor = Theme.Color.separator.cgColor
        }
    }

    private func applyGradient() {
        traitCollection.performAsCurrent {
            gradient.colors = [
                Theme.Color.accent.withAlphaComponent(0.12).cgColor,
                Theme.Color.accent.withAlphaComponent(0.03).cgColor,
                UIColor.clear.cgColor,
            ]
        }
        gradient.locations = [0, 0.5, 1]
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
    }

    private func animateHighlight() {
        UIView.animate(withDuration: 0.18, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.cardView.alpha = self.isHighlighted ? 0.82 : 1
            self.cardView.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.985, y: 0.985) : .identity
        }
    }
}

/// Seven bars, one per day of the week the card describes, with the day's initial underneath.
private final class HistoryWeekBarsView: UIView {
    private struct Bar {
        let fill: UIView
        let height: NSLayoutConstraint
        let label: UILabel
    }

    private static let plotHeight: CGFloat = 34
    private static let minimumBarHeight: CGFloat = 3
    private static let pastBarColor = UIColor { traits in
        Theme.Color.accent.withAlphaComponent(traits.userInterfaceStyle == .dark ? 0.68 : 0.42)
    }
    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Formatters.displayLocale
        formatter.setLocalizedDateFormatFromTemplate("EEEEE")
        return formatter
    }()

    private var bars = [Bar]()
    private let stack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        preferContentHeight()
        stack.axis = .horizontal
        stack.distribution = .fillEqually
        stack.alignment = .fill
        stack.pin(to: self, insets: .zero)

        for _ in 0..<7 {
            let column = UIStackView()
            column.axis = .vertical
            column.alignment = .fill
            column.spacing = 5

            let plot = UIView()
            let fill = UIView()
            fill.layer.cornerRadius = 4
            fill.layer.cornerCurve = .continuous
            fill.translatesAutoresizingMaskIntoConstraints = false
            plot.addSubview(fill)
            let height = fill.heightAnchor.constraint(equalToConstant: Self.minimumBarHeight)
            NSLayoutConstraint.activate([
                fill.widthAnchor.constraint(equalToConstant: 9),
                fill.centerXAnchor.constraint(equalTo: plot.centerXAnchor),
                fill.bottomAnchor.constraint(equalTo: plot.bottomAnchor),
                height,
                plot.heightAnchor.constraint(equalToConstant: Self.plotHeight),
            ])

            let label = UILabel()
            label.font = Theme.Font.scaled(.caption2, 10, .semibold, maximum: 14)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = Theme.Color.labelTertiary
            label.textAlignment = .center
            label.numberOfLines = 1

            column.addArrangedSubview(plot)
            column.addArrangedSubview(label)
            stack.addArrangedSubview(column)
            bars.append(Bar(fill: fill, height: height, label: label))
        }
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(days: [HistoryWeek.Day]) {
        guard days.count == bars.count else {
            isHidden = true
            return
        }
        isHidden = false
        let peak = max(days.map(\.count).max() ?? 0, 1)
        let calendar = Calendar.current
        for (index, day) in days.enumerated() {
            let bar = bars[index]
            let ratio = Double(day.count) / Double(peak)
            bar.height.constant = day.count == 0 ? Self.minimumBarHeight : max(4, (Self.plotHeight * ratio).rounded())
            let isToday = calendar.isDateInToday(day.day)
            bar.fill.backgroundColor = day.count == 0 ? Theme.Color.surfaceHigh : (isToday ? Theme.Color.accent : Self.pastBarColor)
            bar.label.text = Self.weekdayFormatter.string(from: day.day)
            bar.label.textColor = isToday ? Theme.Color.accentText : Theme.Color.labelTertiary
        }
    }
}

final class HistoryWeekCell: UICollectionViewCell {
    private let card = HistoryWeekCardView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        contentView.addSubview(card)
        card.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(with week: HistoryWeek, onOpen: @escaping () -> Void) {
        card.configure(with: week, onOpen: onOpen)
    }
}
