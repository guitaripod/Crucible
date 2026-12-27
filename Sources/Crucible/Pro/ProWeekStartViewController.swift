import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// Says that the first play began the Pro Week: until when everything is open, that nothing is charged, and that playing is part of
/// Pro after it. An early copy also hears the price kept for it. It sells nothing, so it has no buy button, only a way back to the app.
final class ProWeekStartViewController: DemoSheetViewController {
    private let endsAt: Date
    private let earlyPrice: String?
    private var didCelebrate = false

    init(endsAt: Date, earlyPrice: String?) {
        self.endsAt = endsAt
        self.earlyPrice = earlyPrice
        super.init(detents: [.large()])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        addHeader(title: ProWeek.startTitle, body: ProWeek.startMessage(endsAt: endsAt))
        if let earlyPrice { contentStack.addArrangedSubview(Self.earlyPriceCard(earlyPrice)) }

        let features = UIStackView(arrangedSubviews: ProFeature.listedHere().map { PaywallFeatureRowView(feature: $0, summary: $0.summary, isHighlighted: false) })
        features.axis = .vertical
        features.spacing = 2
        contentStack.addArrangedSubview(features)

        let done = ThemeButton.primary(title: String(localized: "Start the Week"))
        done.accessibilityIdentifier = "proWeek.start"
        done.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .primaryActionTriggered)
        addAction(done)
    }

    private static func earlyPriceCard(_ price: String) -> UIView {
        let label = UILabel()
        label.text = ProWeek.earlyPriceLine(price)
        label.font = Theme.Font.headline
        label.textColor = Theme.Color.label
        label.textAlignment = .center
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        label.accessibilityIdentifier = "proWeek.earlyPrice"

        let card = UIStackView(arrangedSubviews: [label])
        card.isLayoutMarginsRelativeArrangement = true
        card.layoutMargins = UIEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        card.backgroundColor = Theme.Color.accentTint
        card.layer.cornerRadius = Theme.Radius.m
        card.layer.cornerCurve = .continuous
        return card
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didCelebrate else { return }
        didCelebrate = true
        Haptics.success()
    }

    override func accessibilityPerformEscape() -> Bool {
        dismiss(animated: true)
        return true
    }
}
