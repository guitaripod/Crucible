import CrucibleCore
import CrucibleDesign
import CrucibleIntelligence
import MidgarCore
@preconcurrency import UIKit

// MARK: - Text and facts

/// A title's story, at the width text reads at.
struct DiscoveryParagraphConfiguration: UIContentConfiguration {
    var text: String

    func makeContentView() -> UIView & UIContentView {
        DiscoveryParagraphContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryParagraphConfiguration {
        self
    }
}

final class DiscoveryParagraphContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let label = UILabel()

    init(configuration: DiscoveryParagraphConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        label.font = Theme.Font.body
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.labelSecondary
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let configuration = configuration as? DiscoveryParagraphConfiguration else { return }
        label.text = configuration.text
    }
}

/// The title and story Trakt sends in the viewer's language, when they differ from the original.
struct DiscoveryTranslationConfiguration: UIContentConfiguration {
    var title: String?
    var overview: String?

    func makeContentView() -> UIView & UIContentView {
        DiscoveryTranslationContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryTranslationConfiguration {
        self
    }
}

final class DiscoveryTranslationContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let eyebrow = UILabel()
    private let titleLabel = UILabel()
    private let overviewLabel = UILabel()

    init(configuration: DiscoveryTranslationConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        eyebrow.font = DiscoveryType.eyebrow
        eyebrow.adjustsFontForContentSizeCategory = true
        eyebrow.textColor = DiscoveryPalette.accentText
        eyebrow.text = DiscoveryCopy.inYourLanguage.uppercased()
        eyebrow.accessibilityTraits = .header

        titleLabel.font = Theme.Font.headline
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = 0

        overviewLabel.font = Theme.Font.body
        overviewLabel.adjustsFontForContentSizeCategory = true
        overviewLabel.textColor = Theme.Color.labelSecondary
        overviewLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [eyebrow, titleLabel, overviewLabel])
        stack.axis = .vertical
        stack.spacing = Theme.Space.xs
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let configuration = configuration as? DiscoveryTranslationConfiguration else { return }
        titleLabel.text = configuration.title
        titleLabel.isHidden = configuration.title == nil
        overviewLabel.text = configuration.overview
        overviewLabel.isHidden = configuration.overview == nil
    }
}

/// One fact of a title: its name over its value.
struct DiscoveryFactConfiguration: UIContentConfiguration {
    var label: String
    var value: String

    func makeContentView() -> UIView & UIContentView {
        DiscoveryFactContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryFactConfiguration {
        self
    }
}

final class DiscoveryFactContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let label = UILabel()
    private let valueLabel = UILabel()

    init(configuration: DiscoveryFactConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        label.font = Theme.Font.caption1Regular
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.labelTertiary
        label.numberOfLines = 1
        valueLabel.font = Theme.Font.subheadlineSemibold
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.textColor = Theme.Color.label
        valueLabel.numberOfLines = 0

        let stack = UIStackView(arrangedSubviews: [label, valueLabel])
        stack.axis = .vertical
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = true
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let configuration = configuration as? DiscoveryFactConfiguration else { return }
        label.text = configuration.label.uppercased()
        valueLabel.text = configuration.value
        accessibilityLabel = "\(configuration.label), \(configuration.value)"
    }
}

// MARK: - Ratings

/// One source's score: its brand, its number and its votes.
struct DiscoveryScoreConfiguration: UIContentConfiguration {
    var score: TraktScore
    var highlightsDistribution: Bool

    init(score: TraktScore) {
        self.score = score
        highlightsDistribution = false
    }

    func makeContentView() -> UIView & UIContentView {
        DiscoveryScoreContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryScoreConfiguration {
        self
    }
}

final class DiscoveryScoreContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let card = UIView()
    private let markView = UIImageView()
    private let valueLabel = UILabel()
    private let detailLabel = UILabel()

    init(configuration: DiscoveryScoreConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        card.backgroundColor = Theme.Color.surface
        card.layer.cornerRadius = Theme.Radius.m
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = Theme.Color.separator.cgColor
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        markView.contentMode = .scaleAspectFit
        markView.setContentHuggingPriority(.required, for: .horizontal)

        valueLabel.font = Theme.Font.scaled(.title2, 24, .heavy, maximum: 36).withSystemDesign(.rounded)
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.textColor = Theme.Color.label

        detailLabel.font = Theme.Font.caption1Regular
        detailLabel.adjustsFontForContentSizeCategory = true
        detailLabel.textColor = Theme.Color.labelSecondary
        detailLabel.numberOfLines = 2

        let stack = UIStackView(arrangedSubviews: [markView, valueLabel, detailLabel])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            markView.heightAnchor.constraint(equalToConstant: 20),
            markView.widthAnchor.constraint(lessThanOrEqualToConstant: 108),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: Theme.Space.m),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Theme.Space.m),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -Theme.Space.s),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Theme.Space.m),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let configuration = configuration as? DiscoveryScoreConfiguration else { return }
        let score = configuration.score
        markView.image = BrandMark(score: score).image
        markView.isHidden = markView.image == nil
        valueLabel.text = TraktCopy.value(score)
        detailLabel.text = TraktCopy.detail(score)
        accessibilityLabel = TraktCopy.accessibilityLabel(score)
        accessibilityHint = configuration.highlightsDistribution
            ? String(localized: "Shows how Trakt's voters spread across the ten points", comment: "Hint on the Trakt score that opens its distribution")
            : nil
    }
}

/// The spread of Trakt's votes, a bar for each point from one to ten.
final class DiscoveryDistributionViewController: UIViewController {
    private let distribution: TraktRatingDistribution
    private let titleName: String

    init(distribution: TraktRatingDistribution, titleName: String) {
        self.distribution = distribution
        self.titleName = titleName
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = String(localized: "Rating Distribution", comment: "Title of the sheet that spreads Trakt's votes across its ten points")
        view.backgroundColor = Theme.Color.canvas
        let close = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.rightBarButtonItem = close

        let heading = UILabel()
        heading.font = Theme.Font.title3
        heading.adjustsFontForContentSizeCategory = true
        heading.textColor = Theme.Color.label
        heading.text = titleName
        heading.numberOfLines = 2

        let rows = UIStackView()
        rows.axis = .vertical
        rows.spacing = Theme.Space.xs + 2
        for score in stride(from: 10, through: 1, by: -1) {
            rows.addArrangedSubview(row(for: score))
        }

        let total = UILabel()
        total.font = Theme.Font.footnote
        total.adjustsFontForContentSizeCategory = true
        total.textColor = Theme.Color.labelSecondary
        total.text = DiscoveryCopy.votes(distribution.total)

        let stack = UIStackView(arrangedSubviews: [heading, rows, total])
        stack.axis = .vertical
        stack.spacing = Theme.Space.m
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Theme.Space.m),
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: Theme.Space.l),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -Theme.Space.l),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Theme.Space.m),
        ])
        stack.isAccessibilityElement = false
    }

    /// One point of the scale: its number, the share of the votes it took and the bar that share fills.
    private func row(for score: Int) -> UIView {
        let number = UILabel()
        number.font = Theme.Font.caption1
        number.textColor = Theme.Color.labelSecondary
        number.text = String(score)
        number.textAlignment = .center
        number.widthAnchor.constraint(equalToConstant: 22).isActive = true

        let track = UIView()
        track.backgroundColor = Theme.Color.surfaceRaised
        track.layer.cornerRadius = 3
        track.layer.cornerCurve = .continuous
        track.clipsToBounds = true
        track.translatesAutoresizingMaskIntoConstraints = false

        let fill = UIView()
        fill.backgroundColor = DiscoveryPalette.accentText
        fill.layer.cornerRadius = 3
        fill.layer.cornerCurve = .continuous
        fill.translatesAutoresizingMaskIntoConstraints = false
        track.addSubview(fill)

        let share = distribution.share(of: score)
        let peak = max(distribution.peakShare, 0.0001)
        let fraction = CGFloat(min(1, share / peak))

        let percent = UILabel()
        percent.font = Theme.Font.caption1Regular
        percent.textColor = Theme.Color.labelSecondary
        percent.text = "\(Int((share * 100).rounded()))%"
        percent.textAlignment = .right
        percent.widthAnchor.constraint(equalToConstant: 42).isActive = true

        NSLayoutConstraint.activate([
            track.heightAnchor.constraint(equalToConstant: 10),
            fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
            fill.topAnchor.constraint(equalTo: track.topAnchor),
            fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
            fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: max(fraction, 0.001)),
        ])

        let row = UIStackView(arrangedSubviews: [number, track, percent])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.s
        row.isAccessibilityElement = true
        row.accessibilityLabel = String(
            localized: "\(score) out of 10, \(Int((share * 100).rounded())) percent of votes",
            comment: "A bar of the Trakt rating distribution, read aloud, e.g. 10 out of 10, 54 percent of votes"
        )
        return row
    }
}

// MARK: - Community, cast and watch rows

/// The way from a title's comments into the whole conversation.
struct DiscoverySeeAllConfiguration: UIContentConfiguration {
    var title: String
    var onAction: () -> Void

    func makeContentView() -> UIView & UIContentView {
        DiscoverySeeAllContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoverySeeAllConfiguration {
        self
    }
}

final class DiscoverySeeAllContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let button: UIButton
    private var onAction: (() -> Void)?

    init(configuration: DiscoverySeeAllConfiguration) {
        self.configuration = configuration
        button = DiscoveryStyle.secondaryButton(title: configuration.title, symbol: "bubble.left.and.bubble.right")
        super.init(frame: .zero)
        preferContentHeight()
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addAction(UIAction { [weak self] _ in self?.onAction?() }, for: .primaryActionTriggered)
        addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.xs),
            button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            button.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Theme.Space.m),
            button.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.xs),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let configuration = configuration as? DiscoverySeeAllConfiguration else { return }
        onAction = configuration.onAction
        button.accessibilityLabel = configuration.title
    }
}

/// A person of a title's cast: their headshot, their name and the part they play.
struct DiscoveryCastConfiguration: UIContentConfiguration {
    var member: DiscoveryCastMember

    func makeContentView() -> UIView & UIContentView {
        DiscoveryCastContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryCastConfiguration {
        self
    }
}

final class DiscoveryCastContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let headshot = UIImageView()
    private let placeholder = UIImageView()
    private let nameLabel = UILabel()
    private let characterLabel = UILabel()
    private var imageTask: Task<Void, Never>?
    private var currentURL: URL?

    init(configuration: DiscoveryCastConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        headshot.contentMode = .scaleAspectFill
        headshot.clipsToBounds = true
        headshot.layer.cornerRadius = 32
        headshot.layer.cornerCurve = .continuous
        headshot.backgroundColor = Theme.Color.surfaceRaised
        headshot.translatesAutoresizingMaskIntoConstraints = false

        placeholder.image = UIImage(systemName: "person.fill")
        placeholder.tintColor = Theme.Color.labelTertiary
        placeholder.contentMode = .center
        placeholder.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = DiscoveryType.cardTitle
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.textColor = Theme.Color.label
        nameLabel.numberOfLines = 2
        nameLabel.textAlignment = .center

        characterLabel.font = DiscoveryType.cardMeta
        characterLabel.adjustsFontForContentSizeCategory = true
        characterLabel.textColor = Theme.Color.labelSecondary
        characterLabel.numberOfLines = 2
        characterLabel.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [headshot, nameLabel, characterLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        headshot.addSubview(placeholder)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            headshot.widthAnchor.constraint(equalToConstant: 64),
            headshot.heightAnchor.constraint(equalToConstant: 64),
            placeholder.centerXAnchor.constraint(equalTo: headshot.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: headshot.centerYAnchor),
            nameLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            characterLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { imageTask?.cancel() }

    private func apply() {
        guard let configuration = configuration as? DiscoveryCastConfiguration else { return }
        let member = configuration.member
        nameLabel.text = member.name
        characterLabel.text = member.character
        characterLabel.isHidden = (member.character ?? "").isEmpty
        accessibilityLabel = [member.name, member.character].compactMap { $0 }.joined(separator: ", ")
        loadHeadshot(member.headshotURL)
    }

    private func loadHeadshot(_ url: URL?) {
        guard url != currentURL else { return }
        currentURL = url
        imageTask?.cancel()
        headshot.image = nil
        placeholder.isHidden = false
        guard let url else { return }
        imageTask = Task { [weak self] in
            let image = await RemoteImageLoader.shared.image(at: url)
            guard !Task.isCancelled, let self, let image else { return }
            self.placeholder.isHidden = true
            self.headshot.image = image
        }
    }
}

/// One service a title streams on, with its mark and the way to open it.
struct DiscoveryWatchConfiguration: UIContentConfiguration {
    var watch: DiscoveryWatch

    func makeContentView() -> UIView & UIContentView {
        DiscoveryWatchContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryWatchConfiguration {
        self
    }
}

final class DiscoveryWatchContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let card = UIView()
    private let logoView = UIImageView()
    private let placeholder = UIImageView()
    private let nameLabel = UILabel()
    private let openLabel = UILabel()
    private let chevron = UIImageView()
    private var imageTask: Task<Void, Never>?
    private var currentURL: URL?

    init(configuration: DiscoveryWatchConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        card.backgroundColor = Theme.Color.surface
        card.layer.cornerRadius = Theme.Radius.s
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = Theme.Color.separator.cgColor
        card.translatesAutoresizingMaskIntoConstraints = false

        logoView.contentMode = .scaleAspectFit
        logoView.layer.cornerRadius = 6
        logoView.clipsToBounds = true
        logoView.isAccessibilityElement = false

        placeholder.image = UIImage(systemName: "play.tv")
        placeholder.tintColor = Theme.Color.labelTertiary
        placeholder.contentMode = .center

        nameLabel.font = Theme.Font.body
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.textColor = Theme.Color.label
        nameLabel.numberOfLines = 2

        openLabel.font = Theme.Font.footnote
        openLabel.adjustsFontForContentSizeCategory = true
        openLabel.textColor = Theme.Color.labelSecondary
        openLabel.text = String(localized: "Open", comment: "Word beside a service a Discover title streams on, which opens its link")

        chevron.image = UIImage(systemName: "arrow.up.right", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1, scale: .small))
        chevron.tintColor = Theme.Color.labelTertiary
        chevron.setContentHuggingPriority(.required, for: .horizontal)

        let logoSlot = UIView()
        logoSlot.translatesAutoresizingMaskIntoConstraints = false
        logoView.translatesAutoresizingMaskIntoConstraints = false
        placeholder.translatesAutoresizingMaskIntoConstraints = false
        logoSlot.addSubview(logoView)
        logoSlot.addSubview(placeholder)

        let text = UIStackView(arrangedSubviews: [nameLabel, openLabel])
        text.axis = .vertical
        text.spacing = 1
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [logoSlot, text, chevron])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.s
        row.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(row)
        addSubview(card)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.topAnchor.constraint(equalTo: card.topAnchor, constant: Theme.Space.s),
            row.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Theme.Space.s),
            row.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Theme.Space.m),
            row.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Theme.Space.m),
            logoSlot.widthAnchor.constraint(equalToConstant: 32),
            logoSlot.heightAnchor.constraint(equalToConstant: 32),
            logoView.centerXAnchor.constraint(equalTo: logoSlot.centerXAnchor),
            logoView.centerYAnchor.constraint(equalTo: logoSlot.centerYAnchor),
            logoView.widthAnchor.constraint(lessThanOrEqualTo: logoSlot.widthAnchor),
            logoView.heightAnchor.constraint(equalToConstant: 24),
            placeholder.centerXAnchor.constraint(equalTo: logoSlot.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: logoSlot.centerYAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { imageTask?.cancel() }

    private func apply() {
        guard let configuration = configuration as? DiscoveryWatchConfiguration else { return }
        nameLabel.text = configuration.watch.source
        chevron.isHidden = configuration.watch.url == nil
        openLabel.isHidden = configuration.watch.url == nil
        accessibilityLabel = configuration.watch.url == nil
            ? configuration.watch.source
            : String(localized: "Open on \(configuration.watch.source)", comment: "Accessibility label of a streaming service row that opens its link")
        loadLogo(configuration.watch.logoURL)
    }

    private func loadLogo(_ url: URL?) {
        guard url != currentURL else { return }
        currentURL = url
        imageTask?.cancel()
        logoView.image = nil
        placeholder.isHidden = false
        guard let url else { return }
        imageTask = Task { [weak self] in
            let image = await RemoteImageLoader.shared.image(at: url)
            guard !Task.isCancelled, let self, let image else { return }
            self.placeholder.isHidden = true
            self.logoView.image = image
        }
    }
}

// MARK: - Skeleton

/// The title page while its first answer is on its way, in the page's own shape: the artwork, the name over its bottom edge,
/// the actions, the story and a rail of posters, dissolved into the real page once it lands.
struct DiscoveryDetailSkeletonConfiguration: SkeletonConfiguration, Hashable {
    func makeContentView() -> UIView & UIContentView {
        DiscoveryDetailSkeletonView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryDetailSkeletonConfiguration {
        self
    }
}

private final class DiscoveryDetailSkeletonView: SkeletonCanvasView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { setNeedsLayout() }
    }

    private var artwork: UIView!
    private var artworkHeight: NSLayoutConstraint?

    init(configuration: UIContentConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        clipsToBounds = true
        artwork = artworkArea()
        artwork.translatesAutoresizingMaskIntoConstraints = false
        addSubview(artwork)

        let titleLines = UIStackView()
        titleLines.axis = .vertical
        titleLines.spacing = 10
        titleLines.translatesAutoresizingMaskIntoConstraints = false
        addLine(0.2, to: titleLines, height: 12, cornerRadius: 4)
        addLine(0.7, to: titleLines, height: 30, cornerRadius: 8)
        addLine(0.5, to: titleLines, height: 14, cornerRadius: 5)
        add(titleLines, to: artwork, inset: Theme.Space.m)

        let actions = UIStackView()
        actions.axis = .horizontal
        actions.spacing = Theme.Space.s
        actions.translatesAutoresizingMaskIntoConstraints = false
        actions.addArrangedSubview(makeBlock(width: 128, height: 48, cornerRadius: 24))
        for _ in 0..<3 { actions.addArrangedSubview(makeBlock(width: 44, height: 44, cornerRadius: 22)) }

        let story = UIStackView()
        story.axis = .vertical
        story.spacing = 9
        story.translatesAutoresizingMaskIntoConstraints = false
        addLine(1, to: story, height: 13)
        addLine(0.94, to: story, height: 13)
        addLine(0.6, to: story, height: 13)

        let posters = UIStackView()
        posters.axis = .horizontal
        posters.spacing = Theme.Space.s
        posters.distribution = .fillEqually
        posters.translatesAutoresizingMaskIntoConstraints = false
        for _ in 0..<4 {
            let column = UIStackView()
            column.axis = .vertical
            column.spacing = 6
            column.addArrangedSubview(makeBlock(height: 160, cornerRadius: Theme.Radius.s))
            addLine(0.9, to: column, height: 12)
            addLine(0.55, to: column, height: 10)
            posters.addArrangedSubview(column)
        }

        [actions, story, posters].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }

        let height = artwork.heightAnchor.constraint(equalToConstant: 0)
        artworkHeight = height
        NSLayoutConstraint.activate([
            artwork.topAnchor.constraint(equalTo: topAnchor),
            artwork.leadingAnchor.constraint(equalTo: leadingAnchor),
            artwork.trailingAnchor.constraint(equalTo: trailingAnchor),
            height,
            actions.topAnchor.constraint(equalTo: artwork.bottomAnchor, constant: Theme.Space.m),
            actions.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            actions.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Theme.Space.m),
            story.topAnchor.constraint(equalTo: actions.bottomAnchor, constant: Theme.Space.l),
            story.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            story.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m),
            posters.topAnchor.constraint(equalTo: story.bottomAnchor, constant: Theme.Space.l),
            posters.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            posters.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m),
            posters.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -Theme.Space.m),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        artworkHeight?.constant = min(bounds.width * 0.62, bounds.height * 0.6)
        super.layoutSubviews()
    }

    private func add(_ block: UIView, to artwork: UIView, inset: CGFloat) {
        artwork.addSubview(block)
        NSLayoutConstraint.activate([
            block.leadingAnchor.constraint(equalTo: artwork.leadingAnchor, constant: inset),
            block.trailingAnchor.constraint(equalTo: artwork.trailingAnchor, constant: -inset),
            block.bottomAnchor.constraint(equalTo: artwork.bottomAnchor, constant: -Theme.Space.l),
        ])
    }
}
