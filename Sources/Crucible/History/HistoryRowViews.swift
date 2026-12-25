import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// A 36pt glass button whose touch area extends to the 44pt minimum.
final class ExpandedHitButton: UIButton {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: min(0, (bounds.width - Theme.Size.minTarget) / 2), dy: min(0, (bounds.height - Theme.Size.minTarget) / 2)).contains(point)
    }
}

struct HistoryRowConfiguration: UIContentConfiguration {
    var posterPath: String?
    var title: String
    var subtitle: String
    var meta: String?
    var isBusy: Bool
    var userRating: UserRating?
    /// The viewer has their stars blurred, so the button only says there is a rating.
    var coversRating = false
    var rateIdentifier: String?
    var onPlay: () -> Void
    var onRate: (UIView) -> Void

    func makeContentView() -> UIView & UIContentView { HistoryRowContentView(configuration: self) }
    func updated(for state: UIConfigurationState) -> HistoryRowConfiguration { self }
}

final class HistoryRowContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration { didSet { apply() } }

    private static let posterWidth: CGFloat = 44

    private let posterView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let metaLabel = UILabel()
    private let rateButton = ExpandedHitButton()
    private let playButton = ExpandedHitButton()
    private var onPlay: () -> Void = {}
    private var onRate: ((UIView) -> Void)?
    private var imageTask: Task<Void, Never>?
    private var loadedPath: String?

    init(configuration: HistoryRowConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()

        posterView.contentMode = .scaleAspectFill
        posterView.clipsToBounds = true
        posterView.backgroundColor = Theme.Color.surfaceRaised
        posterView.layer.cornerRadius = 7
        posterView.layer.cornerCurve = .continuous
        posterView.layer.borderWidth = 1
        posterView.layer.borderColor = Theme.Color.artHairline.cgColor
        posterView.isAccessibilityElement = false
        posterView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            posterView.widthAnchor.constraint(equalToConstant: Self.posterWidth),
            posterView.heightAnchor.constraint(equalToConstant: Self.posterWidth * Theme.Size.posterAspect),
        ])

        titleLabel.font = Theme.Font.scaled(.callout, 16, .semibold)
        titleLabel.textColor = Theme.Color.label
        subtitleLabel.font = Theme.Font.footnote
        subtitleLabel.textColor = Theme.Color.labelSecondary
        metaLabel.font = Theme.Font.caption1Regular
        metaLabel.textColor = Theme.Color.labelTertiary
        for label in [titleLabel, subtitleLabel, metaLabel] {
            label.adjustsFontForContentSizeCategory = true
            label.numberOfLines = 2
        }

        let texts = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel, metaLabel])
        texts.axis = .vertical
        texts.spacing = 1

        var config = ThemeButton.glassConfiguration(symbol: "play.fill")
        config.image = UIImage(systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        config.contentInsets = .zero
        playButton.configuration = config
        playButton.accessibilityLabel = String(localized: "Play again")
        playButton.addAction(UIAction { [weak self] _ in self?.onPlay() }, for: .primaryActionTriggered)
        playButton.translatesAutoresizingMaskIntoConstraints = false

        var star = ThemeButton.glassConfiguration(symbol: "star")
        star.contentInsets = .zero
        star.image = UIImage(systemName: "star", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
        rateButton.configuration = star
        rateButton.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.onRate?(self.rateButton)
        }, for: .primaryActionTriggered)
        rateButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            rateButton.widthAnchor.constraint(equalToConstant: 36),
            rateButton.heightAnchor.constraint(equalToConstant: 36),
            playButton.widthAnchor.constraint(equalToConstant: 36),
            playButton.heightAnchor.constraint(equalToConstant: 36),
        ])

        let buttons = UIStackView(arrangedSubviews: [rateButton, playButton])
        buttons.axis = .horizontal
        buttons.spacing = Theme.Space.xs
        buttons.alignment = .center

        let root = UIStackView(arrangedSubviews: [posterView, texts, buttons])
        root.spacing = 14
        root.alignment = .center
        root.pin(to: self, insets: NSDirectionalEdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))

        accessibilityElements = [titleLabel, subtitleLabel, metaLabel, rateButton, playButton]
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { imageTask?.cancel() }

    private func apply() {
        guard let config = configuration as? HistoryRowConfiguration else { return }
        titleLabel.text = config.title
        subtitleLabel.text = config.subtitle
        subtitleLabel.isHidden = config.subtitle.isEmpty
        metaLabel.text = config.meta
        metaLabel.isHidden = config.meta == nil
        onPlay = config.onPlay
        onRate = config.onRate
        var button = ThemeButton.glassConfiguration(symbol: config.isBusy ? nil : "play.fill")
        button.contentInsets = .zero
        button.showsActivityIndicator = config.isBusy
        button.image = config.isBusy ? nil : UIImage(systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        playButton.configuration = button
        playButton.isEnabled = !config.isBusy
        playButton.accessibilityLabel = String(localized: "Play \(config.title) again")

        let symbol = config.userRating == nil ? "star" : "star.fill"
        var star = ThemeButton.glassConfiguration(symbol: symbol)
        star.contentInsets = .zero
        var image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium))
        if config.userRating != nil {
            image = image?.withTintColor(Theme.Color.accent, renderingMode: .alwaysOriginal)
        }
        star.image = image
        rateButton.configuration = star
        rateButton.accessibilityIdentifier = config.rateIdentifier
        rateButton.accessibilityLabel = "\(UserRatingCopy.accessibilityLabel(for: config.userRating, isCovered: config.coversRating && config.userRating != nil)), \(config.title)"
        loadPoster(path: config.posterPath)
    }

    private func loadPoster(path: String?) {
        guard path != loadedPath else { return }
        loadedPath = path
        imageTask?.cancel()
        posterView.image = path.flatMap { ImageLoader.shared.cachedImage(path: $0, width: Int(Self.posterWidth * 3)) }
        guard let path, posterView.image == nil else { return }
        imageTask = Task { [weak self] in
            let image = await ImageLoader.shared.loadImage(path: path, width: Int(Self.posterWidth * 3))
            guard !Task.isCancelled, let self, loadedPath == path else { return }
            posterView.image = image
        }
    }
}

/// A day's header: the day on the left and its plays and runtime on the right, so the two ends of the line read as one
/// measure instead of a sentence that trails off.
struct HistoryDayHeaderConfiguration: UIContentConfiguration {
    var title: String
    var detail: String?

    func makeContentView() -> UIView & UIContentView {
        HistoryDayHeaderContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> HistoryDayHeaderConfiguration {
        self
    }
}

final class HistoryDayHeaderContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let titleLabel = UILabel()
    private let detailLabel = UILabel()

    init(configuration: HistoryDayHeaderConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()

        titleLabel.font = Theme.Font.footnoteSemibold
        titleLabel.textColor = Theme.Color.labelSecondary
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        detailLabel.font = Theme.Font.caption1Regular
        detailLabel.textColor = Theme.Color.labelTertiary
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.textAlignment = .right
        detailLabel.setContentHuggingPriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [titleLabel, detailLabel])
        row.axis = .horizontal
        row.alignment = .firstBaseline
        row.spacing = Theme.Space.s
        row.pin(to: self, insets: NSDirectionalEdgeInsets(top: 6, leading: Theme.Space.m, bottom: 6, trailing: Theme.Space.m))

        isAccessibilityElement = true
        accessibilityTraits = .header
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let configuration = configuration as? HistoryDayHeaderConfiguration else { return }
        let title = configuration.title.uppercased(with: Formatters.displayLocale)
        titleLabel.text = title
        detailLabel.text = configuration.detail
        detailLabel.isHidden = configuration.detail?.isEmpty ?? true
        accessibilityLabel = [configuration.title, configuration.detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

struct HistoryControlsConfiguration: UIContentConfiguration {
    var chips: [FilterChipsView.Chip]
    var summary: String?
    var onSelect: (String) -> Void

    func makeContentView() -> UIView & UIContentView { HistoryControlsContentView(configuration: self) }
    func updated(for state: UIConfigurationState) -> HistoryControlsConfiguration { self }
}

final class HistoryControlsContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration { didSet { apply() } }

    private let chipsView = FilterChipsView()
    private let summaryLabel = UILabel()

    init(configuration: HistoryControlsConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        chipsView.order = ControlOrder(scope: "history")

        summaryLabel.font = Theme.Font.footnote
        summaryLabel.textColor = Theme.Color.labelSecondary
        summaryLabel.adjustsFontForContentSizeCategory = true
        summaryLabel.numberOfLines = 0

        let summaryHolder = UIView()
        summaryLabel.translatesAutoresizingMaskIntoConstraints = false
        summaryHolder.addSubview(summaryLabel)
        NSLayoutConstraint.activate([
            summaryLabel.topAnchor.constraint(equalTo: summaryHolder.topAnchor),
            summaryLabel.bottomAnchor.constraint(equalTo: summaryHolder.bottomAnchor),
            summaryLabel.leadingAnchor.constraint(equalTo: summaryHolder.leadingAnchor, constant: Theme.Space.m),
            summaryLabel.trailingAnchor.constraint(equalTo: summaryHolder.trailingAnchor, constant: -Theme.Space.m),
        ])

        let root = UIStackView(arrangedSubviews: [chipsView, summaryHolder])
        root.axis = .vertical
        root.spacing = Theme.Space.s
        root.pin(to: self, insets: NSDirectionalEdgeInsets(top: Theme.Space.s, leading: 0, bottom: Theme.Space.xs, trailing: 0))
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let config = configuration as? HistoryControlsConfiguration else { return }
        chipsView.onSelect = config.onSelect
        chipsView.setChips(config.chips)
        summaryLabel.text = config.summary
        summaryLabel.superview?.isHidden = config.summary == nil
    }
}
