import CrucibleCore
import CrucibleDesign
import UIKit

/// How a Discover title's availability wears on a card badge, in the design system's badge tints.
enum TVDiscoveryBadge {
    @MainActor
    static func tint(for availability: DiscoveryAvailability) -> TVBadgeTint? {
        switch availability {
        case .onServer:
            return .gold
        case .inSeerr(let state):
            switch state {
            case .available, .partiallyAvailable:
                return .ok
            case .declined, .failed, .blocklisted:
                return .neutral
            case .notRequested, .pending, .approved, .downloading:
                return .trakt
            }
        case .notAvailable, .unknown:
            return nil
        }
    }
}

/// One button of a Discover detail screen's action row: the primary request or open action, the
/// Trakt watchlist toggle and an optional trailer.
struct TVDiscoveryActionItem {
    enum Style {
        case primary
        case glass
    }

    let title: String
    let symbol: String?
    let identifier: String
    let style: Style
    var isEnabled: Bool
    let handler: @MainActor () -> Void

    init(
        title: String,
        symbol: String?,
        identifier: String,
        style: Style,
        isEnabled: Bool = true,
        handler: @escaping @MainActor () -> Void
    ) {
        self.title = title
        self.symbol = symbol
        self.identifier = identifier
        self.style = style
        self.isEnabled = isEnabled
        self.handler = handler
    }
}

/// The action row of a Discover detail screen. The cell hosts real buttons, so each gets the system
/// focus and press behaviour and a stable accessibility identifier.
final class TVDiscoveryActionCell: UICollectionViewCell {
    private let primaryButton = TVTraktButton(type: .system)
    private let watchlistButton = UIButton(type: .system)
    private let trailerButton = UIButton(type: .system)
    /// The title's Spoilers & Scores menu.
    private let coversButton = UIButton(type: .system)
    private let stack = UIStackView()
    private var primaryActionID: UIAction.Identifier?
    private var watchlistActionID: UIAction.Identifier?
    private var trailerActionID: UIAction.Identifier?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()
        clipsToBounds = false
        contentView.clipsToBounds = false
        stack.axis = .horizontal
        stack.alignment = .fill
        stack.spacing = Theme.Space.m
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        for button in [primaryButton, watchlistButton, trailerButton, coversButton] {
            button.translatesAutoresizingMaskIntoConstraints = false
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.isHidden = true
            stack.addArrangedSubview(button)
        }
        coversButton.configuration = TVButton.configuration(.glass, title: nil, symbol: "eye.slash")
        coversButton.showsMenuAsPrimaryAction = true
        coversButton.accessibilityLabel = CoverCopy.title
        coversButton.accessibilityIdentifier = "discover.detail.action.covers"
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFocused: Bool { false }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        [primaryButton, watchlistButton, trailerButton, coversButton]
            .filter { !$0.isHidden }
            .map { $0 as UIFocusEnvironment }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        configure(primary: nil, watchlist: nil, trailer: nil, covers: nil)
    }

    func configure(primary: TVDiscoveryActionItem?, watchlist: TVDiscoveryActionItem?, trailer: TVDiscoveryActionItem?, covers: UIMenu?) {
        primaryActionID = configure(button: primaryButton, item: primary, previousID: primaryActionID)
        watchlistActionID = configure(button: watchlistButton, item: watchlist, previousID: watchlistActionID)
        trailerActionID = configure(button: trailerButton, item: trailer, previousID: trailerActionID)
        coversButton.menu = covers
        coversButton.isHidden = covers == nil
    }

    private func configure(
        button: UIButton,
        item: TVDiscoveryActionItem?,
        previousID: UIAction.Identifier?
    ) -> UIAction.Identifier? {
        if let previousID {
            button.removeAction(identifiedBy: previousID, for: .primaryActionTriggered)
        }
        guard let item else {
            button.isHidden = true
            button.configuration = nil
            button.accessibilityIdentifier = nil
            button.accessibilityLabel = nil
            return nil
        }
        button.isHidden = false
        let style: TVButton.Style = item.style == .primary ? .traktPrimary : .glass
        button.configuration = TVButton.configuration(style, title: item.title, symbol: item.symbol)
        if style == .traktPrimary { TVButton.applyTraktHighlight(to: button) } else { TVButton.clearTraktHighlight(on: button) }
        button.isEnabled = item.isEnabled
        button.accessibilityLabel = item.title
        button.accessibilityIdentifier = item.identifier
        button.accessibilityTraits = item.isEnabled ? .button : [.button, .notEnabled]
        let handler = item.handler
        let action = UIAction { _ in handler() }
        button.addAction(action, for: .primaryActionTriggered)
        return action.identifier
    }
}

/// A full-width read-only block of text, for a title's translation and aliases.
final class TVDiscoveryTextCell: UICollectionViewCell {
    private let titleLabel = UILabel()
    private let bodyLabel = CoverableLabel()
    private var panel: TVReadOnlyPanel!
    private var spoken = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()
        clipsToBounds = false
        contentView.clipsToBounds = false
        titleLabel.font = Theme.Font.title3
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = 0
        bodyLabel.font = Theme.Font.body
        bodyLabel.textColor = Theme.Color.labelSecondary
        bodyLabel.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [titleLabel, bodyLabel])
        stack.axis = .vertical
        stack.spacing = Theme.Space.xs
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel = TVReadOnlyPanel(wrapping: stack, label: { [weak self] in self?.spoken })
        panel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(panel)
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: contentView.topAnchor),
            panel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            panel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            panel.widthAnchor.constraint(equalToConstant: TVMetrics.Column.wide),
            panel.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String?, body: CoverableText?, identifier: String) {
        let heading = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        titleLabel.text = heading
        titleLabel.isHidden = (heading ?? "").isEmpty
        bodyLabel.show(body)
        bodyLabel.isHidden = body == nil
        spoken = [heading, body.map { $0.isCovered ? CoverCopy.spokenSynopsis : $0.text }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
        accessibilityIdentifier = identifier
    }
}

/// A single row of non-interactive genre pills.
final class TVDiscoveryChipStripCell: UICollectionViewCell {
    private let stack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()
        clipsToBounds = false
        contentView.clipsToBounds = false
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = Theme.Space.s
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(chips: [String], identifier: String) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for text in chips {
            stack.addArrangedSubview(Self.pill(text))
        }
        accessibilityIdentifier = identifier
        isAccessibilityElement = true
        accessibilityLabel = chips.joined(separator: ", ")
        accessibilityTraits = .staticText
    }

    private static func pill(_ text: String) -> UIView {
        let container = UIView()
        container.backgroundColor = Theme.Color.surfaceRaised
        container.layer.cornerRadius = 22
        container.layer.cornerCurve = .continuous
        container.translatesAutoresizingMaskIntoConstraints = false
        let label = UILabel()
        label.font = TVFont.cardSubtitle
        label.textColor = Theme.Color.label
        label.text = text
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 22),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -22),
        ])
        return container
    }
}

/// One source's score as a focusable card: its mark, value and votes, opening Trakt's rating spread
/// when Trakt has one. Scores the viewer has blurred are out of focus until Select shows them.
final class TVDiscoveryScoreCard: TVFocusableSurface {
    var onSelect: (@MainActor () -> Void)?
    private let markView = UIImageView()
    private let sourceLabel = UILabel()
    private let valueLabel = CoverableLabel()
    private let detailLabel = CoverableLabel()

    init() {
        super.init(cornerRadius: Theme.Radius.m)
        markView.contentMode = .scaleAspectFit
        markView.isAccessibilityElement = false
        sourceLabel.font = Theme.Font.callout
        sourceLabel.textColor = Theme.Color.labelSecondary
        sourceLabel.numberOfLines = 1
        valueLabel.font = UIFont.systemFont(ofSize: 52, weight: .heavy).withSystemDesign(.rounded)
        valueLabel.textColor = Theme.Color.label
        detailLabel.font = TVFont.cardSubtitle
        detailLabel.textColor = Theme.Color.labelSecondary
        detailLabel.numberOfLines = 2
        let stack = UIStackView(arrangedSubviews: [markView, sourceLabel, valueLabel, detailLabel])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            markView.heightAnchor.constraint(equalToConstant: 24),
            markView.widthAnchor.constraint(lessThanOrEqualToConstant: 150),
            stack.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: contentView.layoutMarginsGuide.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// `score` is nobody's while `isCovered`.
    func apply(score: TraktScore, showsDistribution: Bool, isCovered: Bool) {
        let image = BrandMark.image(for: score, isCovered: isCovered)
        markView.image = image
        let hasMark = image != nil
        markView.isHidden = !hasMark
        sourceLabel.text = TraktCopy.sourceName(score.source)
        sourceLabel.isHidden = hasMark
        valueLabel.show(CoverableText(standIn: TraktCopy.value(score), isCovered: isCovered))
        detailLabel.show(CoverableText(standIn: TraktCopy.detail(score), isCovered: isCovered))
        accessibilityLabel = isCovered ? "\(TraktCopy.sourceName(score.source)), \(CoverCopy.spokenScores)" : TraktCopy.accessibilityLabel(score)
        accessibilityHint = isCovered ? CoverCopy.openHint : showsDistribution
            ? String(localized: "Shows how Trakt's voters spread across the ten points", comment: "Hint on the Trakt score that opens its distribution")
            : nil
        accessibilityIdentifier = "discover.detail.score.\(score.source.rawValue)"
    }
}

/// Trakt's ten-point vote spread as a read-only settings page. Votes the viewer has blurred are out of focus under a row that
/// shows them.
final class TVDiscoveryDistributionViewController: TVSettingsScaffold {
    private static let openID = "distribution.open"

    private let detail: DiscoveryDetail
    private let heading = TVSettingsHeading(
        title: String(localized: "Rating Distribution", comment: "Title of the sheet that spreads Trakt's votes across its ten points")
    )

    init(detail: DiscoveryDetail) {
        self.detail = detail
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHeading(heading)
        showVotes()
    }

    override func coversChanged() {
        showVotes()
    }

    override func rowDidSelect(_ id: String) {
        guard id == Self.openID else { return }
        CoverBook.shared.open(.votes, of: CoverSubject(detail.item))
    }

    private func showVotes() {
        let visible = detail.visibleScores
        guard let distribution = visible.distribution else { return }
        let cover = visible.coversVotes ? CoverCopy.cover(.votes) : nil
        heading.setBody(detail.item.title + "\n\n" + (cover ?? DiscoveryCopy.votes(distribution.total)))
        var rows = stride(from: 10, through: 1, by: -1).map { score in
            let share = Int((distribution.share(of: score) * 100).rounded())
            var row = TVRowItem(
                id: "distribution.\(score)",
                title: String(score),
                value: "\(share)%",
                symbol: cover == nil && score == distribution.mode ? "star.fill" : nil,
                isStatic: true
            )
            row.valueCover = cover
            return row
        }
        if cover != nil { rows.insert(TVRowItem(id: Self.openID, title: CoverCopy.openVotes, symbol: "eye"), at: 0) }
        setRows(rows)
    }
}

/// One service a Discover title streams on, with its logo and the link that opens it.
final class TVDiscoveryWatchCard: TVFocusableSurface {
    var onOpen: (@MainActor (DiscoveryWatch) -> Void)?
    private(set) var watch: DiscoveryWatch?
    private let logoView = UIImageView()
    private let placeholder = UIImageView()
    private let nameLabel = UILabel()
    private let openLabel = UILabel()
    private let chevron = UIImageView()
    private var imageTask: Task<Void, Never>?
    private var currentURL: URL?

    init() {
        super.init(cornerRadius: Theme.Radius.s)
        logoView.contentMode = .scaleAspectFit
        logoView.layer.cornerRadius = 6
        logoView.clipsToBounds = true
        logoView.isAccessibilityElement = false
        placeholder.image = UIImage(systemName: "play.tv")
        placeholder.tintColor = Theme.Color.labelTertiary
        placeholder.contentMode = .center
        nameLabel.font = TVFont.cardTitle
        nameLabel.textColor = Theme.Color.label
        nameLabel.numberOfLines = 2
        openLabel.font = TVFont.cardSubtitle
        openLabel.textColor = Theme.Color.labelSecondary
        openLabel.text = String(localized: "Open", comment: "Word beside a service a Discover title streams on, which opens its link")
        chevron.image = UIImage(systemName: "arrow.up.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold))
        chevron.tintColor = Theme.Color.labelTertiary
        chevron.setContentHuggingPriority(.required, for: .horizontal)

        let logoSlot = UIView()
        logoSlot.translatesAutoresizingMaskIntoConstraints = false
        for view in [logoView, placeholder] {
            view.translatesAutoresizingMaskIntoConstraints = false
            logoSlot.addSubview(view)
        }
        let text = UIStackView(arrangedSubviews: [nameLabel, openLabel])
        text.axis = .vertical
        text.spacing = 1
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [logoSlot, text, chevron])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.s
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentView.layoutMarginsGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: contentView.layoutMarginsGuide.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
            logoSlot.widthAnchor.constraint(equalToConstant: 48),
            logoSlot.heightAnchor.constraint(equalToConstant: 48),
            logoView.centerXAnchor.constraint(equalTo: logoSlot.centerXAnchor),
            logoView.centerYAnchor.constraint(equalTo: logoSlot.centerYAnchor),
            logoView.widthAnchor.constraint(lessThanOrEqualTo: logoSlot.widthAnchor),
            logoView.heightAnchor.constraint(equalToConstant: 32),
            placeholder.centerXAnchor.constraint(equalTo: logoSlot.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: logoSlot.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        imageTask?.cancel()
    }

    func apply(_ watch: DiscoveryWatch, identifier: String) {
        self.watch = watch
        nameLabel.text = watch.source
        let hasLink = watch.url != nil
        openLabel.isHidden = !hasLink
        chevron.isHidden = !hasLink
        accessibilityLabel = hasLink
            ? String(localized: "Open on \(watch.source)", comment: "Accessibility label of a streaming service row that opens its link")
            : watch.source
        accessibilityIdentifier = identifier
        loadLogo(watch.logoURL)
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
