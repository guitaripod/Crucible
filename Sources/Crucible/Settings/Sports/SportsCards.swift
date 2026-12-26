import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// The hero: the newest file research matched, or for someone who has none yet, an example of what it does. The file
/// name, its arrow and the title read as one line of provenance above the event.
struct SportsHeroConfiguration: UIContentConfiguration {
    var label: String
    var file: String
    var title: String
    var meta: String
    var posterPath: String?
    var posterWords: SportsPosterWords?
    var kind: SportsKind = .sports
    var isExample: Bool
    var playsChange: Bool
    var isTappable = false
    var isHighlighted = false

    func makeContentView() -> UIView & UIContentView { SportsHeroView(configuration: self) }

    func updated(for state: UIConfigurationState) -> SportsHeroConfiguration {
        var updated = self
        updated.isHighlighted = (state as? UICellConfigurationState)?.isHighlighted == true
        return updated
    }
}

final class SportsHeroView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private static var played = Set<String>()
    private static let posterWidth: CGFloat = 72

    private let card = UIView()
    private let poster = SportsPosterView()
    private let eyebrowLabel = UILabel()
    private let fileLabel = UILabel()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let row = UIStackView()
    private let text = UIStackView()

    init(configuration: SportsHeroConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        build()
        apply()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in self.arrange() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        card.backgroundColor = Theme.Color.surface
        card.layer.cornerRadius = Theme.Radius.l
        card.layer.cornerCurve = .continuous

        eyebrowLabel.font = Theme.Font.badge
        eyebrowLabel.adjustsFontForContentSizeCategory = true
        eyebrowLabel.textColor = Theme.Color.accentText
        eyebrowLabel.numberOfLines = 1

        fileLabel.adjustsFontForContentSizeCategory = true
        fileLabel.numberOfLines = 1
        fileLabel.lineBreakMode = .byTruncatingMiddle
        fileLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        titleLabel.font = Theme.Font.title3
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = 3

        metaLabel.font = Theme.Font.footnote
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.textColor = Theme.Color.labelSecondary
        metaLabel.numberOfLines = 0

        [eyebrowLabel, fileLabel, titleLabel, metaLabel].forEach(text.addArrangedSubview)
        text.axis = .vertical
        text.alignment = .fill
        text.spacing = 2
        text.setCustomSpacing(Theme.Space.xxs, after: eyebrowLabel)
        text.setCustomSpacing(Theme.Space.xs, after: titleLabel)

        row.addArrangedSubview(poster)
        row.addArrangedSubview(text)
        row.axis = .horizontal
        row.alignment = .top
        row.spacing = 14

        for view in [card, row] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(card)
        card.addSubview(row)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: Theme.Space.s),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Theme.Space.s),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Theme.Space.s),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Theme.Space.s),
            poster.widthAnchor.constraint(equalToConstant: Self.posterWidth),
            poster.heightAnchor.constraint(equalToConstant: Self.posterWidth * Theme.Size.posterAspect),
        ])
        isAccessibilityElement = true
        arrange()
    }

    /// The poster beside the words on a phone, above them once the type is large enough to need the width.
    private func arrange() {
        let stacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        row.axis = stacked ? .vertical : .horizontal
        row.alignment = stacked ? .leading : .top
        row.spacing = stacked ? Theme.Space.m : 14
    }

    private func apply() {
        guard let configuration = configuration as? SportsHeroConfiguration else { return }
        eyebrowLabel.text = configuration.label.uppercased(with: .current)
        fileLabel.attributedText = fileLine(configuration.file)
        titleLabel.text = configuration.title
        metaLabel.text = configuration.meta
        metaLabel.isHidden = configuration.meta.isEmpty
        poster.show(path: configuration.posterPath, width: Self.posterWidth, words: configuration.posterWords, kind: configuration.kind)
        card.backgroundColor = configuration.isHighlighted ? Theme.Color.surfaceRaised : Theme.Color.surface
        accessibilityLabel = "\(configuration.label), \(SportsCopy.becomes(configuration.file, configuration.title))"
        accessibilityValue = configuration.meta
        accessibilityTraits = configuration.isTappable ? .button : .staticText
        accessibilityHint = configuration.isTappable ? String(localized: "Opens details") : nil
        playChangeIfNew(configuration)
    }

    /// The arrow and the file it came from, small enough to be provenance rather than a headline.
    private func fileLine(_ file: String) -> NSAttributedString {
        let font = Theme.Font.scaled(.caption1, .monospacedSystemFont(ofSize: 11, weight: .regular), maximum: 15)
        let line = NSMutableAttributedString(string: "↓  ", attributes: [.font: font, .foregroundColor: Theme.Color.accentText])
        line.append(NSAttributedString(string: file, attributes: [.font: font, .foregroundColor: Theme.Color.labelTertiary]))
        return line
    }

    /// A title that arrives once per file, sliding in over the line it came from; never with Reduce Motion.
    private func playChangeIfNew(_ configuration: SportsHeroConfiguration) {
        titleLabel.alpha = 1
        titleLabel.transform = .identity
        metaLabel.alpha = 1
        guard configuration.playsChange, !UIAccessibility.isReduceMotionEnabled else { return }
        let key = configuration.isExample ? "example" : configuration.title
        guard !Self.played.contains(key) else { return }
        Self.played.insert(key)
        titleLabel.alpha = 0
        titleLabel.transform = CGAffineTransform(translationX: 0, y: 6)
        metaLabel.alpha = 0
        UIView.animate(withDuration: 0.4, delay: 0.12, options: .curveEaseOut) {
            self.titleLabel.alpha = 1
            self.titleLabel.transform = .identity
        }
        UIView.animate(withDuration: 0.4, delay: 0.26, options: .curveEaseOut) {
            self.metaLabel.alpha = 1
        }
    }
}

/// The status pill: what the server is doing, how far setup is, when it last looked, and the way to show or hide setup.
struct SportsPillConfiguration: UIContentConfiguration {
    var symbol: String
    var tint: UIColor
    var title: String
    var detail: String
    var progress: Double?
    var working: Bool
    var action: String?
    var expanded: Bool?

    func makeContentView() -> UIView & UIContentView { SportsPillView(configuration: self) }
    func updated(for state: UIConfigurationState) -> SportsPillConfiguration { self }
}

final class SportsPillView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let glass = Glass.effectView(fallback: .systemThinMaterial)
    private let icon = UIImageView()
    private let well = UIView()
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let bar = ProgressBar()
    private let actionLabel = UILabel()
    private let chevron = UIImageView()
    private let titleRow = UIStackView()
    private let actionRow = UIStackView()
    private let row = UIStackView()
    private let text = UIStackView()

    init(configuration: SportsPillConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        build()
        apply()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in self.arrangeAction() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        glass.layer.cornerRadius = Theme.Radius.l
        glass.layer.cornerCurve = .continuous
        glass.clipsToBounds = true
        well.layer.cornerRadius = 15
        well.translatesAutoresizingMaskIntoConstraints = false
        icon.contentMode = .scaleAspectFit
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        icon.translatesAutoresizingMaskIntoConstraints = false
        well.addSubview(icon)
        titleLabel.font = Theme.Font.headline
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = 2
        detailLabel.font = Theme.Font.subheadline
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.textColor = Theme.Color.labelSecondary
        detailLabel.numberOfLines = 3
        bar.style = .onSurface
        actionLabel.font = Theme.Font.footnoteSemibold
        actionLabel.adjustsFontForContentSizeCategory = true
        actionLabel.textColor = Theme.Color.accentText
        actionLabel.numberOfLines = 1
        actionLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        chevron.tintColor = Theme.Color.accentText
        chevron.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 11, weight: .bold)
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        [actionLabel, chevron].forEach(actionRow.addArrangedSubview)
        actionRow.axis = .horizontal
        actionRow.alignment = .center
        actionRow.spacing = 4
        actionRow.setContentHuggingPriority(.required, for: .horizontal)
        let actionSpacer = UIView()
        actionSpacer.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
        actionSpacer.setContentCompressionResistancePriority(.fittingSizeLevel, for: .horizontal)
        actionRow.addArrangedSubview(actionSpacer)
        let spacer = UIView()
        spacer.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.fittingSizeLevel, for: .horizontal)
        [titleLabel, spacer].forEach(titleRow.addArrangedSubview)
        titleRow.axis = .horizontal
        titleRow.alignment = .center
        titleRow.spacing = Theme.Space.xs
        titleRow.addArrangedSubview(actionRow)
        [titleRow, detailLabel, bar].forEach(text.addArrangedSubview)
        text.axis = .vertical
        text.spacing = Theme.Space.xxs
        text.setCustomSpacing(Theme.Space.xs, after: detailLabel)
        row.addArrangedSubview(well)
        row.addArrangedSubview(text)
        row.alignment = .center
        row.spacing = Theme.Space.s
        for view in [glass, row] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(glass)
        glass.contentView.addSubview(row)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.topAnchor.constraint(equalTo: glass.contentView.topAnchor, constant: Theme.Space.s),
            row.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor, constant: -Theme.Space.s),
            row.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: Theme.Space.m),
            row.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -Theme.Space.m),
            well.widthAnchor.constraint(equalToConstant: 30),
            well.heightAnchor.constraint(equalToConstant: 30),
            icon.centerXAnchor.constraint(equalTo: well.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: well.centerYAnchor),
        ])
        isAccessibilityElement = true
        arrangeAction()
    }

    /// The action sits at the end of the title line, or under it when the type is too large for both.
    private func arrangeAction() {
        let stacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        row.alignment = stacked ? .top : .center
        guard stacked != actionRow.superview.flatMap({ $0 === text }) else { return }
        actionRow.removeFromSuperview()
        if stacked {
            text.addArrangedSubview(actionRow)
        } else {
            titleRow.addArrangedSubview(actionRow)
        }
    }

    private func apply() {
        guard let configuration = configuration as? SportsPillConfiguration else { return }
        icon.image = UIImage(systemName: configuration.symbol)
        icon.tintColor = configuration.tint
        well.backgroundColor = configuration.tint.withAlphaComponent(0.14)
        titleLabel.text = configuration.title
        detailLabel.text = configuration.detail
        detailLabel.isHidden = configuration.detail.isEmpty
        bar.isHidden = configuration.progress == nil
        bar.progress = configuration.progress ?? 0
        actionLabel.text = configuration.action
        actionRow.isHidden = configuration.action == nil
        chevron.isHidden = configuration.expanded == nil
        chevron.image = UIImage(systemName: configuration.expanded == true ? "chevron.up" : "chevron.down")
        accessibilityLabel = configuration.title
        accessibilityValue = configuration.detail
        accessibilityHint = configuration.action
        accessibilityTraits = configuration.action == nil ? .staticText : .button
        pulse(configuration.working)
    }

    /// The words wrap at the width the cell is really measured at, so a long detail grows the pill instead of ending in
    /// an ellipsis.
    override func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority horizontalFittingPriority: UILayoutPriority, verticalFittingPriority: UILayoutPriority) -> CGSize {
        let textWidth = targetSize.width - Theme.Space.m * 2 - 30 - Theme.Space.s
        if textWidth > 0, textWidth.isFinite {
            detailLabel.preferredMaxLayoutWidth = textWidth
        }
        return super.systemLayoutSizeFitting(targetSize, withHorizontalFittingPriority: horizontalFittingPriority, verticalFittingPriority: verticalFittingPriority)
    }

    /// A slow breathing of the icon while the server works, never with Reduce Motion; one that already breathes keeps its
    /// rhythm through a refresh.
    private func pulse(_ on: Bool) {        let breathing = well.layer.animation(forKey: "pulse") != nil
        guard on != breathing || UIAccessibility.isReduceMotionEnabled else { return }
        well.layer.removeAnimation(forKey: "pulse")
        guard on, !UIAccessibility.isReduceMotionEnabled else { return }
        let breathe = CABasicAnimation(keyPath: "opacity")
        breathe.preferredFrameRateRange = MidgarFrameRate.ambient.range()
        breathe.fromValue = 1
        breathe.toValue = 0.45
        breathe.duration = 0.9
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        well.layer.add(breathe, forKey: "pulse")
    }
}
