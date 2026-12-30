import CrucibleCore
import CrucibleDesign
import UIKit

/// Home's Tonight I have row: the prompt, or the latest end once a time is chosen, over one chip per time, with Clips at the
/// end of the prompt's line, whose scenes keep to the same time.
struct TonightChoiceConfiguration: UIContentConfiguration {
    var budget = TonightBudget.any
    var now = Date()
    var onSelect: ((TonightBudget) -> Void)?
    var onClips: (() -> Void)?

    func makeContentView() -> UIView & UIContentView {
        TonightChoiceView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> TonightChoiceConfiguration { self }
}

/// The four times share one row of equal chips, so every choice shows on the narrowest phone without scrolling; where a
/// language's word for any length needs more than a quarter of it, each chip is as wide as its words ask instead. On a wide
/// screen the row stops at a comfortable width, and at the largest text sizes the chips stack.
final class TonightChoiceView: UIView, UIContentView {
    private static let rowMaxWidth: CGFloat = 520
    private let symbolView = UIImageView()
    private let captionLabel = UILabel()
    private let captionRow = UIStackView()
    private let chipRow = UIStackView()
    private let clipsButton = UIButton(configuration: .plain())
    private var chips: [TonightBudget: UIButton] = [:]
    private var captionLeading: NSLayoutConstraint!
    private var rowLeading: NSLayoutConstraint!
    private var rowTrailing: NSLayoutConstraint!
    private var current: TonightChoiceConfiguration

    var configuration: UIContentConfiguration {
        get { current }
        set {
            guard let newValue = newValue as? TonightChoiceConfiguration else { return }
            current = newValue
            apply(newValue)
        }
    }

    init(configuration: TonightChoiceConfiguration) {
        current = configuration
        super.init(frame: .zero)
        buildCaption()
        buildChips()
        buildClips()
        captionLeading = captionRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m)
        rowLeading = chipRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m)
        rowTrailing = chipRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m)
        rowTrailing.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            captionRow.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.xs),
            captionLeading,
            captionRow.trailingAnchor.constraint(lessThanOrEqualTo: clipsButton.leadingAnchor, constant: -Theme.Space.s),
            clipsButton.trailingAnchor.constraint(equalTo: chipRow.trailingAnchor),
            clipsButton.centerYAnchor.constraint(equalTo: captionRow.centerYAnchor),
            chipRow.topAnchor.constraint(equalTo: captionRow.bottomAnchor, constant: Theme.Space.xs),
            chipRow.topAnchor.constraint(greaterThanOrEqualTo: clipsButton.bottomAnchor, constant: Theme.Space.xxs),
            rowLeading,
            rowTrailing,
            chipRow.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Theme.Space.m),
            chipRow.widthAnchor.constraint(lessThanOrEqualToConstant: Self.rowMaxWidth),
            chipRow.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.xs),
        ])
        accessibilityIdentifier = "home.tonight"
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: TonightChoiceView, _) in
            view.fitTextSize()
        }
        fitTextSize()
        apply(configuration)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The caption and the first chip start at the screen's side margin, beside a vertical bar rather than under it.
    override func layoutSubviews() {
        let room = Theme.Room(width: bounds.width, height: window?.bounds.height ?? .greatestFiniteMagnitude)
        let bar = Theme.barInsets(of: self)
        captionLeading.constant = room.gutter + bar.leading
        rowLeading.constant = room.gutter + bar.leading
        rowTrailing.constant = -(room.gutter + bar.trailing)
        shareRow(width: min(Self.rowMaxWidth, bounds.width - rowLeading.constant + rowTrailing.constant))
        super.layoutSubviews()
    }

    private func shareRow(width: CGFloat) {
        let gaps = chipRow.spacing * CGFloat(chips.count - 1)
        let share = (width - gaps) / CGFloat(max(chips.count, 1))
        let fits = chipRow.axis == .vertical || chips.values.allSatisfy { $0.intrinsicContentSize.width <= share }
        let distribution: UIStackView.Distribution = fits ? .fillEqually : .fillProportionally
        if chipRow.distribution != distribution { chipRow.distribution = distribution }
    }

    private func buildCaption() {
        symbolView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)
        symbolView.tintColor = Theme.Color.accentText
        symbolView.setContentHuggingPriority(.required, for: .horizontal)
        captionLabel.font = Theme.Font.scaled(.footnote, 13, .semibold, maximum: 22)
        captionLabel.adjustsFontForContentSizeCategory = true
        captionLabel.numberOfLines = 0
        captionRow.addArrangedSubview(symbolView)
        captionRow.addArrangedSubview(captionLabel)
        captionRow.axis = .horizontal
        captionRow.alignment = .center
        captionRow.spacing = 6
        captionRow.isAccessibilityElement = true
        captionRow.accessibilityTraits = .header
        captionRow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(captionRow)
    }

    private func buildChips() {
        chipRow.distribution = .fillEqually
        chipRow.spacing = Theme.Space.xs
        chipRow.translatesAutoresizingMaskIntoConstraints = false
        for budget in TonightBudget.allCases {
            let chip = UIButton(configuration: .plain())
            chip.isPointerInteractionEnabled = true
            chip.accessibilityIdentifier = "chip.\(budget.rawValue)"
            chip.accessibilityHint = TonightCopy.hint(budget)
            chip.heightAnchor.constraint(greaterThanOrEqualToConstant: 34).isActive = true
            chip.addAction(UIAction { [weak self] _ in
                Haptics.selection()
                self?.current.onSelect?(budget)
            }, for: .primaryActionTriggered)
            chips[budget] = chip
            chipRow.addArrangedSubview(chip)
        }
        addSubview(chipRow)
    }

    /// Clips as a quiet text button with its mark, sized to its words, at the end of the prompt's line.
    private func buildClips() {
        var config = UIButton.Configuration.plain()
        config.title = ClipsCopy.title
        config.image = UIImage(systemName: "play.rectangle.on.rectangle")
        config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .footnote, scale: .medium)
        config.imagePadding = 6
        config.baseForegroundColor = Theme.Color.accentText
        config.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.xxs, leading: Theme.Space.xs, bottom: Theme.Space.xxs, trailing: 0)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = Theme.Font.scaled(.footnote, 13, .semibold, maximum: 22)
            return attributes
        }
        clipsButton.configuration = config
        clipsButton.isPointerInteractionEnabled = true
        clipsButton.accessibilityIdentifier = "home.clips"
        clipsButton.accessibilityHint = ClipsCopy.subtitle
        clipsButton.setContentHuggingPriority(.required, for: .horizontal)
        clipsButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        clipsButton.translatesAutoresizingMaskIntoConstraints = false
        clipsButton.addAction(UIAction { [weak self] _ in self?.current.onClips?() }, for: .primaryActionTriggered)
        addSubview(clipsButton)
    }

    /// One row of four at every everyday text size; a column at the accessibility sizes, where four would not fit across.
    private func fitTextSize() {
        let stacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        chipRow.axis = stacked ? .vertical : .horizontal
    }

    private func apply(_ configuration: TonightChoiceConfiguration) {
        let budget = configuration.budget
        let endsBy = TonightCopy.endsBy(budget, now: configuration.now)
        symbolView.image = UIImage(systemName: budget == .any ? "clock" : "moon.stars.fill")
        captionLabel.text = endsBy ?? TonightCopy.prompt
        captionLabel.textColor = budget == .any ? Theme.Color.labelSecondary : Theme.Color.accentText
        clipsButton.isHidden = configuration.onClips == nil
        captionRow.accessibilityLabel = endsBy.map { "\(TonightCopy.prompt) \(budget.title). \($0)" } ?? TonightCopy.prompt
        for (choice, chip) in chips {
            var config = FilterChipsView.chipConfiguration(title: choice.title, isSelected: choice == budget)
            config.contentInsets.leading = Theme.Space.xs
            config.contentInsets.trailing = Theme.Space.xs
            if choice != budget { config.background.backgroundColor = Theme.Color.veil }
            config.titleLineBreakMode = .byTruncatingTail
            chip.configuration = config
            chip.titleLabel?.adjustsFontSizeToFitWidth = true
            chip.titleLabel?.minimumScaleFactor = 0.75
            chip.accessibilityTraits = choice == budget ? [.button, .selected] : .button
        }
    }
}
