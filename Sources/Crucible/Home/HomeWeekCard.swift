import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The "This week" watch-time card: total, change against last week and seven daily bars.
struct HomeWeekConfiguration: UIContentConfiguration, Hashable {
    /// Whether a finger or pointer holds the card down.
    var isPressed = false
    var model: HomeWeekCardModel?

    func makeContentView() -> UIView & UIContentView {
        HomeWeekContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> HomeWeekConfiguration {
        var updated = self
        updated.isPressed = state.isPressed
        return updated
    }
}

final class HomeWeekContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private static let barAreaHeight: CGFloat = 56
    private static let minimumBarHeight: CGFloat = 4

    private let cardView = UIView()
    private let captionLabel = UILabel()
    private let totalLabel = UILabel()
    private let deltaLabel = UILabel()
    private let barsStack = UIStackView()
    private var bars: [UIView] = []
    private var barHeights: [NSLayoutConstraint] = []
    private let chevron = UIImageView()

    init(configuration: HomeWeekConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        setupViews()
        apply()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: HomeWeekContentView, _: UITraitCollection) in
            view.applyBorderColor()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func setupViews() {
        cardView.backgroundColor = Theme.Color.veil
        cardView.layer.cornerRadius = 20
        cardView.liftsOnHover(cornerRadius: 20)
        cardView.layer.cornerCurve = .continuous
        cardView.layer.borderWidth = 1
        applyBorderColor()

        captionLabel.attributedText = NSAttributedString(string: String(localized: "THIS WEEK"), attributes: [.kern: 1.0])
        captionLabel.font = Theme.Font.scaled(.caption2, 11, .bold, maximum: 16)
        captionLabel.adjustsFontForContentSizeCategory = true
        captionLabel.textColor = Theme.Color.labelTertiary

        totalLabel.font = Theme.Font.title1
        totalLabel.adjustsFontForContentSizeCategory = true
        totalLabel.textColor = Theme.Color.label
        totalLabel.adjustsFontSizeToFitWidth = true
        totalLabel.minimumScaleFactor = 0.7

        deltaLabel.font = Theme.Font.footnote
        deltaLabel.adjustsFontForContentSizeCategory = true
        deltaLabel.textColor = Theme.Color.labelSecondary
        deltaLabel.numberOfLines = 0

        let textStack = UIStackView(arrangedSubviews: [captionLabel, totalLabel, deltaLabel])
        textStack.axis = .vertical
        textStack.spacing = 0

        barsStack.axis = .horizontal
        barsStack.alignment = .bottom
        barsStack.spacing = 6
        for _ in 0..<7 {
            let bar = UIView()
            bar.layer.cornerRadius = 4
            bar.layer.cornerCurve = .continuous
            bar.translatesAutoresizingMaskIntoConstraints = false
            let height = bar.heightAnchor.constraint(equalToConstant: Self.minimumBarHeight)
            NSLayoutConstraint.activate([bar.widthAnchor.constraint(equalToConstant: 10), height])
            barsStack.addArrangedSubview(bar)
            bars.append(bar)
            barHeights.append(height)
        }
        barsStack.translatesAutoresizingMaskIntoConstraints = false
        barsStack.heightAnchor.constraint(equalToConstant: Self.barAreaHeight).isActive = true
        barsStack.setContentHuggingPriority(.required, for: .horizontal)
        barsStack.setContentCompressionResistancePriority(.required, for: .horizontal)

        chevron.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        chevron.tintColor = Theme.Color.labelTertiary
        chevron.setContentHuggingPriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [textStack, barsStack, chevron])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.m
        row.translatesAutoresizingMaskIntoConstraints = false

        cardView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cardView)
        cardView.addSubview(row)
        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: topAnchor),
            cardView.leadingAnchor.constraint(equalTo: leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: trailingAnchor),
            cardView.bottomAnchor.constraint(equalTo: bottomAnchor),
            cardView.heightAnchor.constraint(greaterThanOrEqualToConstant: 96),
            row.topAnchor.constraint(greaterThanOrEqualTo: cardView.topAnchor, constant: Theme.Space.m),
            row.bottomAnchor.constraint(lessThanOrEqualTo: cardView.bottomAnchor, constant: -Theme.Space.m),
            row.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            row.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 18),
            row.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -18),
        ])

        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = String(localized: "Opens statistics")
    }

    private func applyBorderColor() {
        traitCollection.performAsCurrent {
            cardView.layer.borderColor = Theme.Color.separator.cgColor
        }
    }

    private func apply() {
        guard let config = configuration as? HomeWeekConfiguration, let model = config.model else { return }
        cardView.showsPress(config.isPressed)
        totalLabel.text = model.total
        deltaLabel.text = model.delta
        deltaLabel.isHidden = model.delta == nil

        for (index, view) in bars.enumerated() {
            let bar = model.bars[index]
            barHeights[index].constant = max(Self.minimumBarHeight, (Self.barAreaHeight * CGFloat(bar.ratio)).rounded())
            view.backgroundColor = bar.isToday ? Theme.Color.accent : Theme.Color.labelTertiary.withAlphaComponent(0.45)
        }

        accessibilityLabel = model.accessibilityLabel
    }
}
