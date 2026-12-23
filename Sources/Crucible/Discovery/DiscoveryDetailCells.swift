import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

// MARK: - Text

/// The title and story Trakt sends in the viewer's language, when they differ from the original.
struct DiscoveryTranslationConfiguration: UIContentConfiguration {
    var title: String?
    var overview: CoverableText?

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
    private let overviewLabel = CoverableLabel()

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
        overviewLabel.show(configuration.overview)
        overviewLabel.accessibilityLabel = overviewLabel.isCovered ? CoverCopy.spokenSynopsis : nil
        overviewLabel.isHidden = configuration.overview == nil
    }
}

// MARK: - Ratings

/// One source's score: its brand, its number and its votes.
struct DiscoveryScoreConfiguration: UIContentConfiguration {
    /// Whether a finger or pointer holds the card down.
    var isPressed = false
    var score: TraktScore
    var highlightsDistribution: Bool
    /// The viewer has scores blurred, and `score` is nobody's.
    var isCovered = false

    /// What choosing the card does.
    var spokenHint: String? {
        if isCovered { return CoverCopy.openHint }
        return highlightsDistribution ? String(localized: "Shows how Trakt's voters spread across the ten points", comment: "Hint on the Trakt score that opens its distribution") : nil
    }

    init(score: TraktScore) {
        self.score = score
        highlightsDistribution = false
    }

    func makeContentView() -> UIView & UIContentView {
        DiscoveryScoreContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryScoreConfiguration {
        var updated = self
        updated.isPressed = state.isPressed
        return updated
    }
}

final class DiscoveryScoreContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let card = UIView()
    private let markView = UIImageView()
    private let valueLabel = CoverableLabel()
    private let detailLabel = CoverableLabel()

    init(configuration: DiscoveryScoreConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        card.backgroundColor = Theme.Color.surface
        card.layer.cornerRadius = Theme.Radius.m
        card.liftsOnHover(cornerRadius: Theme.Radius.m)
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
        card.showsPress(configuration.isPressed)
        let score = configuration.score
        markView.image = BrandMark.image(for: score, isCovered: configuration.isCovered)
        markView.isHidden = markView.image == nil
        valueLabel.show(CoverableText(standIn: TraktCopy.value(score), isCovered: configuration.isCovered))
        detailLabel.show(CoverableText(standIn: TraktCopy.detail(score), isCovered: configuration.isCovered))
        accessibilityLabel = configuration.isCovered ? "\(TraktCopy.sourceName(score.source)), \(CoverCopy.spokenScores)" : TraktCopy.accessibilityLabel(score)
        accessibilityHint = configuration.spokenHint
    }
}

/// The spread of Trakt's votes, a bar for each point from one to ten.
final class DiscoveryDistributionViewController: UIViewController {
    private let detail: DiscoveryDetail
    private let rows = UIStackView()
    private let total = UILabel()
    private lazy var spread = CoverableView(UIStackView(arrangedSubviews: [rows, total]))
    private var coverWatch: CoverWatch?

    init(detail: DiscoveryDetail) {
        self.detail = detail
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
        heading.text = detail.item.title
        heading.numberOfLines = 2

        rows.axis = .vertical
        rows.spacing = Theme.Space.xs + 2
        total.font = Theme.Font.footnote
        total.adjustsFontForContentSizeCategory = true
        total.textColor = Theme.Color.labelSecondary
        (spread.content as? UIStackView)?.axis = .vertical
        (spread.content as? UIStackView)?.spacing = Theme.Space.m
        spread.onOpen = { [detail] in CoverBook.shared.open(.votes, of: CoverSubject(detail.item)) }
        coverWatch = CoverWatch { [weak self] in self?.showVotes() }
        showVotes()

        let stack = UIStackView(arrangedSubviews: [heading, spread])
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

    /// The votes, or ones nobody gave out of focus while the viewer has votes blurred.
    private func showVotes() {
        let visible = detail.visibleScores
        guard let distribution = visible.distribution else { return }
        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for score in stride(from: 10, through: 1, by: -1) { rows.addArrangedSubview(row(for: score, of: distribution)) }
        total.text = DiscoveryCopy.votes(distribution.total)
        spread.cover(visible.coversVotes ? CoverCopy.cover(.votes) : nil)
    }

    /// One point of the scale: its number, the share of the votes it took and the bar that share fills.
    private func row(for score: Int, of distribution: TraktRatingDistribution) -> UIView {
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

// MARK: - Cast and watch rows

/// A person of a title's cast: their headshot, their name and the part they play.
struct DiscoveryCastConfiguration: UIContentConfiguration {
    /// Whether a finger or pointer holds the card down.
    var isPressed = false
    var member: DiscoveryCastMember

    func makeContentView() -> UIView & UIContentView {
        DiscoveryCastContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryCastConfiguration {
        var updated = self
        updated.isPressed = state.isPressed
        return updated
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
        headshot.hoverStyle = UIHoverStyle(effect: .lift, shape: .capsule)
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
        headshot.showsPress(configuration.isPressed)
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
    /// Whether a finger or pointer holds the card down.
    var isPressed = false
    var watch: DiscoveryWatch

    func makeContentView() -> UIView & UIContentView {
        DiscoveryWatchContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryWatchConfiguration {
        var updated = self
        updated.isPressed = state.isPressed
        return updated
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
        card.liftsOnHover(cornerRadius: Theme.Radius.s)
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
        card.showsPress(configuration.isPressed)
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
