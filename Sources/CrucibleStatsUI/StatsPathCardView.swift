import CrucibleDesign
import UIKit

/// The invitation to walk the page: a slim ember card with a route line, one dot per stop and the
/// period the story covers. Tapping it opens the guided journey.
package final class StatsPathCardView: UIView {
    package var onTap: (() -> Void)?

    private let gradient = CAGradientLayer.ember()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let dots = UIStackView()
    private let button = UIButton(configuration: .plain())

    package init() {
        super.init(frame: .zero)
        layer.cornerRadius = StatsStyle.cornerRadius
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.borderWidth = 1
        layer.borderColor = Theme.Color.artHairline.cgColor
        layer.insertSublayer(gradient, at: 0)

        let eyebrow = UILabel()
        eyebrow.attributedText = NSAttributedString(string: String(localized: "YOUR PATH").uppercased(), attributes: [.kern: 1.2])
        eyebrow.font = Theme.Font.caption2
        eyebrow.adjustsFontForContentSizeCategory = true
        eyebrow.textColor = Theme.Color.emberEyebrow

        titleLabel.font = Theme.Font.headline
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.Color.onArt
        titleLabel.numberOfLines = 2

        subtitleLabel.font = Theme.Font.footnote
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.textColor = Theme.Color.onArtSecondary
        subtitleLabel.numberOfLines = 2

        dots.axis = .horizontal
        dots.spacing = 5
        dots.alignment = .center

        let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 13, weight: .bold)
        chevron.tintColor = Theme.Color.emberEyebrow
        chevron.setContentHuggingPriority(.required, for: .horizontal)

        let route = UIStackView(arrangedSubviews: [dots, chevron])
        route.axis = .horizontal
        route.spacing = 10
        route.alignment = .center
        route.setContentHuggingPriority(.required, for: .horizontal)

        let text = UIStackView(arrangedSubviews: [eyebrow, titleLabel, subtitleLabel])
        text.axis = .vertical
        text.spacing = 4
        text.setCustomSpacing(8, after: eyebrow)

        let row = UIStackView(arrangedSubviews: [text, route])
        row.axis = .horizontal
        row.spacing = 16
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
        ])

        button.translatesAutoresizingMaskIntoConstraints = false
        button.addAction(UIAction { [weak self] _ in
            Haptics.selection()
            self?.onTap?()
        }, for: .primaryActionTriggered)
        #if os(iOS)
        button.isPointerInteractionEnabled = true
        #endif
        addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        accessibilityElements = [button]
        isAccessibilityElement = false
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

    package func configure(title: String, subtitle: String, stops: Int) {
        titleLabel.text = title
        subtitleLabel.text = subtitle
        dots.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for index in 0..<max(1, min(stops, 8)) {
            let dot = UIView()
            dot.backgroundColor = index == 0 ? Theme.Color.emberEyebrow : UIColor.white.withAlphaComponent(0.35)
            dot.layer.cornerRadius = 2.5
            dot.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: 5),
                dot.heightAnchor.constraint(equalToConstant: 5),
            ])
            dots.addArrangedSubview(dot)
        }
        button.accessibilityLabel = [title, subtitle].joined(separator: ", ")
        button.accessibilityHint = String(localized: "Opens a guided walk through your statistics")
        button.accessibilityIdentifier = "stats.path"
        button.accessibilityTraits = .button
    }
}
