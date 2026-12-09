import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// One title as a Discover card draws it: its poster, its place on Trakt's chart, where it stands on the viewer's server and
/// the way to ask for it without leaving the feed.
struct DiscoveryCardConfiguration: UIContentConfiguration, Hashable {
    var item: DiscoveryItem
    var availability: DiscoveryAvailability
    var rank: Int?
    var delta: Int?
    var showsMovement: Bool
    var width: CGFloat
    var artworkAspect: CGFloat
    var isDimmed: Bool
    var onQuickRequest: (() -> Void)?

    init(
        item: DiscoveryItem,
        availability: DiscoveryAvailability = .unknown,
        rank: Int? = nil,
        delta: Int? = nil,
        showsMovement: Bool = false,
        width: CGFloat = Theme.Size.posterRailWidth,
        artworkAspect: CGFloat = Theme.Size.posterAspect,
        isDimmed: Bool = false,
        onQuickRequest: (() -> Void)? = nil
    ) {
        self.item = item
        self.availability = availability
        self.rank = rank
        self.delta = delta
        self.showsMovement = showsMovement
        self.width = width
        self.artworkAspect = artworkAspect
        self.isDimmed = isDimmed
        self.onQuickRequest = onQuickRequest
    }

    static func == (lhs: DiscoveryCardConfiguration, rhs: DiscoveryCardConfiguration) -> Bool {
        lhs.item == rhs.item && lhs.availability == rhs.availability && lhs.rank == rhs.rank && lhs.delta == rhs.delta
            && lhs.showsMovement == rhs.showsMovement && lhs.width == rhs.width && lhs.artworkAspect == rhs.artworkAspect
            && lhs.isDimmed == rhs.isDimmed
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(item)
        hasher.combine(rank)
        hasher.combine(delta)
        hasher.combine(showsMovement)
        hasher.combine(width)
        hasher.combine(artworkAspect)
        hasher.combine(isDimmed)
    }

    func makeContentView() -> UIView & UIContentView {
        DiscoveryCardContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryCardConfiguration {
        self
    }
}

/// A poster card of the Discover feed: the artwork with its rank, movement, score, availability and quick request, and the
/// title and meta line under it on the canvas.
final class DiscoveryCardContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    static let captionGap: CGFloat = 6
    private static let captionMinimum: CGFloat = 46

    private let cardView = UIView()
    private let imageView = UIImageView()
    private let placeholderView = UIImageView()
    private let fadeView = DiscoveryGradientView(
        colors: { [UIColor.clear, UIColor.black.withAlphaComponent(0.72)] },
        locations: [0.55, 1]
    )
    private let rankLabel = UILabel()
    private let movementRow = UIStackView()
    private let movementIcon = UIImageView()
    private let movementLabel = UILabel()
    private let scoreSlot = UIView()
    private let availabilitySlot = UIView()
    private let quickRequestButton = UIButton()
    private let dimView = UIView()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let captionStack = UIStackView()
    private let summary = DiscoverySummaryElement()
    private var artworkAspectConstraint: NSLayoutConstraint?
    private var captionHeightConstraint: NSLayoutConstraint?
    private var availabilityLeadingToCard: NSLayoutConstraint?
    private var availabilityLeadingToRank: NSLayoutConstraint?
    private var imageTask: Task<Void, Never>?
    private var onQuickRequest: (() -> Void)?
    private var currentArtworkKey: String?

    init(configuration: DiscoveryCardConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        setupViews()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { imageTask?.cancel() }

    override func layoutSubviews() {
        super.layoutSubviews()
        ringsFocus(around: cardView, cornerRadius: Theme.Radius.s)
    }

    /// Stops the poster load when the cell is handed to another title, and asks for the artwork again next time.
    func cancelImageTask() {
        imageTask?.cancel()
        imageTask = nil
        currentArtworkKey = nil
    }

    private func setupViews() {
        cardView.liftsOnHover(cornerRadius: Theme.Radius.s)
        cardView.layer.cornerRadius = Theme.Radius.s
        cardView.layer.cornerCurve = .continuous
        cardView.layer.borderWidth = 1
        cardView.layer.borderColor = Theme.Color.artHairline.cgColor
        cardView.clipsToBounds = true
        cardView.backgroundColor = Theme.Color.surfaceRaised

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.ignoreIntrinsicSize()

        placeholderView.image = UIImage(systemName: "film")
        placeholderView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 24, weight: .light)
        placeholderView.tintColor = Theme.Color.labelTertiary
        placeholderView.contentMode = .center

        rankLabel.setContentHuggingPriority(.required, for: .horizontal)
        rankLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        movementIcon.contentMode = .center
        movementLabel.font = Theme.Font.scaled(.caption1, 11, .bold, maximum: 16)
        movementLabel.adjustsFontForContentSizeCategory = true
        movementRow.axis = .horizontal
        movementRow.alignment = .center
        movementRow.spacing = 3
        movementRow.addArrangedSubview(movementIcon)
        movementRow.addArrangedSubview(movementLabel)

        configureQuickRequestButton()

        dimView.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        dimView.isUserInteractionEnabled = false

        titleLabel.font = DiscoveryType.cardTitle
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail

        metaLabel.font = DiscoveryType.cardMeta
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.textColor = Theme.Color.labelSecondary
        metaLabel.numberOfLines = 1
        metaLabel.lineBreakMode = .byTruncatingTail

        captionStack.axis = .vertical
        captionStack.spacing = 1
        captionStack.addArrangedSubview(titleLabel)
        captionStack.addArrangedSubview(metaLabel)
        let captionHeight = captionStack.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.captionHeight())
        captionHeight.isActive = true
        captionHeightConstraint = captionHeight

        let mainStack = UIStackView(arrangedSubviews: [cardView, captionStack])
        mainStack.axis = .vertical
        mainStack.spacing = Self.captionGap
        mainStack.alignment = .fill
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(mainStack)

        let bottomPin = mainStack.bottomAnchor.constraint(equalTo: bottomAnchor)
        bottomPin.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: topAnchor),
            mainStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            mainStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomPin,
        ])

        [cardView, imageView, placeholderView, fadeView, rankLabel, movementRow, scoreSlot, availabilitySlot, quickRequestButton, dimView].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
        }
        [imageView, placeholderView, fadeView, rankLabel, movementRow, scoreSlot, availabilitySlot, quickRequestButton, dimView].forEach {
            cardView.addSubview($0)
        }

        summary.translatesAutoresizingMaskIntoConstraints = false
        addSubview(summary)
        NSLayoutConstraint.activate([
            summary.topAnchor.constraint(equalTo: topAnchor),
            summary.leadingAnchor.constraint(equalTo: leadingAnchor),
            summary.trailingAnchor.constraint(equalTo: trailingAnchor),
            summary.bottomAnchor.constraint(equalTo: bottomAnchor),

            imageView.topAnchor.constraint(equalTo: cardView.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),

            placeholderView.centerXAnchor.constraint(equalTo: cardView.centerXAnchor),
            placeholderView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            placeholderView.widthAnchor.constraint(equalToConstant: 32),
            placeholderView.heightAnchor.constraint(equalToConstant: 32),

            fadeView.topAnchor.constraint(equalTo: cardView.topAnchor),
            fadeView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            fadeView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            fadeView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),

            rankLabel.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 4),
            rankLabel.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 7),

            movementRow.topAnchor.constraint(equalTo: rankLabel.bottomAnchor, constant: 1),
            movementRow.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 8),

            scoreSlot.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 8),
            scoreSlot.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -8),

            availabilitySlot.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 6),
            availabilitySlot.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -6),

            quickRequestButton.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -6),
            quickRequestButton.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -6),
            quickRequestButton.widthAnchor.constraint(equalToConstant: Theme.Size.minTarget),
            quickRequestButton.heightAnchor.constraint(equalToConstant: Theme.Size.minTarget),

            dimView.topAnchor.constraint(equalTo: cardView.topAnchor),
            dimView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            dimView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            dimView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
        ])

        let leadingToCard = availabilitySlot.leadingAnchor.constraint(greaterThanOrEqualTo: cardView.leadingAnchor, constant: 6)
        let leadingToRank = availabilitySlot.leadingAnchor.constraint(greaterThanOrEqualTo: rankLabel.trailingAnchor, constant: 4)
        leadingToCard.isActive = true
        availabilityLeadingToCard = leadingToCard
        availabilityLeadingToRank = leadingToRank

        summary.onActivate = { [weak self] in self?.activateEnclosingCell() }
        isAccessibilityElement = false
        accessibilityElements = [summary]
        updateLineLimits()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: DiscoveryCardContentView, _: UITraitCollection) in
            view.updateLineLimits()
            view.apply()
        }
    }

    private func configureQuickRequestButton() {
        var config = UIButton.Configuration.filled()
        config.baseBackgroundColor = UIColor.black.withAlphaComponent(0.46)
        config.baseForegroundColor = .white
        config.cornerStyle = .capsule
        config.contentInsets = .zero
        config.background.strokeColor = UIColor.white.withAlphaComponent(0.24)
        config.background.strokeWidth = 1
        config.image = UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .bold))
        quickRequestButton.configuration = config
        quickRequestButton.isPointerInteractionEnabled = true
        quickRequestButton.addAction(UIAction { [weak self] _ in
            Haptics.selection()
            self?.onQuickRequest?()
        }, for: .primaryActionTriggered)
    }

    private func apply() {
        guard let config = configuration as? DiscoveryCardConfiguration else { return }
        onQuickRequest = config.onQuickRequest
        shapeCard(config.artworkAspect)

        titleLabel.text = config.item.title
        metaLabel.text = config.item.metaLine
        metaLabel.isHidden = config.item.metaLine.isEmpty
        titleLabel.alpha = config.isDimmed ? 0.6 : 1
        metaLabel.alpha = config.isDimmed ? 0.6 : 1
        dimView.isHidden = !config.isDimmed

        applyRank(config)
        applyScore(config)
        applyAvailability(config)
        applyQuickRequest(config)

        let spoken = Self.spokenDescription(for: config)
        summary.accessibilityLabel = spoken
        accessibilityElements = quickRequestButton.isHidden ? [summary] : [summary, quickRequestButton]

        loadArtwork(config)
    }

    private func applyRank(_ config: DiscoveryCardConfiguration) {
        guard let rank = config.rank else {
            rankLabel.isHidden = true
            movementRow.isHidden = true
            availabilityLeadingToCard?.isActive = true
            availabilityLeadingToRank?.isActive = false
            return
        }
        rankLabel.isHidden = false
        rankLabel.attributedText = Self.rankText(rank)
        availabilityLeadingToCard?.isActive = false
        availabilityLeadingToRank?.isActive = true
        applyMovement(config)
    }

    private func applyMovement(_ config: DiscoveryCardConfiguration) {
        guard config.showsMovement, let delta = config.delta else {
            movementRow.isHidden = true
            return
        }
        movementRow.isHidden = false
        let color: UIColor
        if delta > 0 {
            color = DiscoveryPalette.accent
            movementIcon.image = UIImage(systemName: "arrowtriangle.up.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 8, weight: .bold))
            movementLabel.text = String(delta)
            movementRow.accessibilityLabel = DiscoveryCopy.movementUp(delta)
        } else if delta < 0 {
            color = UIColor.white.withAlphaComponent(0.78)
            movementIcon.image = UIImage(systemName: "arrowtriangle.down.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 8, weight: .bold))
            movementLabel.text = String(-delta)
            movementRow.accessibilityLabel = DiscoveryCopy.movementDown(-delta)
        } else {
            color = UIColor.white.withAlphaComponent(0.78)
            movementIcon.image = UIImage(systemName: "minus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 9, weight: .bold))
            movementLabel.text = nil
            movementRow.accessibilityLabel = DiscoveryCopy.movementFlat
        }
        movementIcon.tintColor = color
        movementLabel.textColor = color
    }

    private func applyScore(_ config: DiscoveryCardConfiguration) {
        scoreSlot.subviews.forEach { $0.removeFromSuperview() }
        guard let text = DiscoveryCopy.rating(config.item.rating) else { return }
        let pill = DiscoveryStyle.ratingPill(text)
        scoreSlot.addSubview(pill)
        pill.pinEdges(to: scoreSlot)
    }

    private func applyAvailability(_ config: DiscoveryCardConfiguration) {
        availabilitySlot.subviews.forEach { $0.removeFromSuperview() }
        guard let text = DiscoveryCopy.badge(config.availability), let color = discoveryAvailabilityColor(config.availability) else { return }
        let pill = DiscoveryStyle.availabilityPill(text, color: color)
        availabilitySlot.addSubview(pill)
        pill.pinEdges(to: availabilitySlot)
    }

    private func applyQuickRequest(_ config: DiscoveryCardConfiguration) {
        guard config.onQuickRequest != nil, Self.canRequestQuickly(config.availability) else {
            quickRequestButton.isHidden = true
            return
        }
        quickRequestButton.isHidden = false
        quickRequestButton.accessibilityLabel = "\(SeerrCopy.request) \(config.item.title)"
    }

    private func loadArtwork(_ config: DiscoveryCardConfiguration) {
        let key = config.item.posterURL?.absoluteString ?? config.item.thumbURL?.absoluteString
        guard key != currentArtworkKey else { return }
        currentArtworkKey = key
        imageTask?.cancel()
        imageTask = nil
        imageView.image = nil
        placeholderView.isHidden = false
        guard key != nil else { return }
        imageTask = Task { [weak self] in
            let image = await Self.artwork(for: config.item, width: 360)
            guard !Task.isCancelled, let self, let image else { return }
            self.show(image)
        }
    }

    private func show(_ image: UIImage) {
        placeholderView.isHidden = true
        guard !UIAccessibility.isReduceMotionEnabled, imageView.image == nil else {
            imageView.image = image
            return
        }
        UIView.transition(with: imageView, duration: 0.2, options: .transitionCrossDissolve) {
            self.imageView.image = image
        }
    }

    private func shapeCard(_ aspect: CGFloat) {
        if artworkAspectConstraint?.multiplier != aspect {
            artworkAspectConstraint?.isActive = false
            let constraint = cardView.heightAnchor.constraint(equalTo: cardView.widthAnchor, multiplier: aspect)
            constraint.priority = UILayoutPriority(999)
            constraint.isActive = true
            artworkAspectConstraint = constraint
        }
    }

    private func updateLineLimits() {
        let accessibilitySize = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        titleLabel.numberOfLines = accessibilitySize ? 3 : 2
        metaLabel.numberOfLines = accessibilitySize ? 2 : 1
        applyCaptionHeight()
    }

    private func applyCaptionHeight() {
        captionHeightConstraint?.constant = Self.captionHeight(for: traitCollection.preferredContentSizeCategory)
    }

    private func activateEnclosingCell() {
        var view: UIView? = superview
        while let candidate = view {
            if let cell = candidate as? UICollectionViewCell {
                _ = cell.accessibilityActivate()
                return
            }
            view = candidate.superview
        }
    }

    /// The room a card's caption keeps whatever a title's length is: its title lines and the meta line under them.
    static func captionHeight() -> CGFloat {
        captionHeight(for: UITraitCollection.current.preferredContentSizeCategory)
    }

    /// The same room at `category`, with the extra lines the accessibility sizes give the title and the meta line.
    static func captionHeight(for category: UIContentSizeCategory) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        var title: CGFloat = 0
        var meta: CGFloat = 0
        traits.performAsCurrent {
            let accessibility = category.isAccessibilityCategory
            title = DiscoveryType.cardTitle.lineHeight * (accessibility ? 3 : 2)
            meta = DiscoveryType.cardMeta.lineHeight * (accessibility ? 2 : 1)
        }
        return max(captionMinimum, ceil(title + 1 + meta))
    }

    private static func rankText(_ rank: Int) -> NSAttributedString {
        NSAttributedString(string: DiscoveryCopy.rank(rank), attributes: [
            .font: DiscoveryType.rank,
            .foregroundColor: UIColor.white,
            .strokeColor: DiscoveryPalette.accent,
            .strokeWidth: -6,
        ])
    }

    private static func spokenDescription(for config: DiscoveryCardConfiguration) -> String {
        var parts = [config.item.title]
        if let year = config.item.year { parts.append(String(year)) }
        if let percent = percentOnTrakt(config.item.rating) { parts.append(percent) }
        if let badge = DiscoveryCopy.badge(config.availability) { parts.append(badge) }
        return parts.joined(separator: ", ")
    }

    private static func canRequestQuickly(_ availability: DiscoveryAvailability) -> Bool {
        switch availability {
        case .onServer:
            return false
        case .inSeerr(let state):
            return !state.isOnItsWay && state != .available && state != .partiallyAvailable
        case .notAvailable, .unknown:
            return true
        }
    }

    private static func artwork(for item: DiscoveryItem, width: Int) async -> UIImage? {
        if let posterURL = item.posterURL {
            return await RemoteImageLoader.shared.image(at: posterURL)
        }
        guard let thumbURL = item.thumbURL else { return nil }
        guard thumbURL.scheme == nil else {
            return await RemoteImageLoader.shared.image(at: thumbURL)
        }
        return await ImageLoader.shared.loadImage(path: thumbURL.absoluteString, width: width)
    }
}

/// A Discover poster card in a collection: sized with room for its caption, and handing its image load back when it is reused.
final class DiscoveryPosterCell: UICollectionViewCell {
    static let reuseIdentifier = "discovery.poster"

    func configure(_ configuration: DiscoveryCardConfiguration) {
        contentConfiguration = configuration
    }

    /// The cell's size: the poster at `aspect` over its width, and the caption block under it.
    static func size(width: CGFloat, aspect: CGFloat) -> CGSize {
        let poster = ceil(width * aspect)
        let caption = DiscoveryCardContentView.captionHeight()
        return CGSize(width: width, height: poster + DiscoveryCardContentView.captionGap + caption)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cardContentView?.cancelImageTask()
    }

    private var cardContentView: DiscoveryCardContentView? {
        for view in contentView.subviews {
            if let card = view as? DiscoveryCardContentView { return card }
        }
        return nil
    }
}

/// The featured title at the top of the Discover feed: its backdrop, Trakt's rank and score, its story, and the two actions a
/// viewer takes from there.
struct DiscoveryHeroConfiguration: UIContentConfiguration {
    var item: DiscoveryItem
    var rank: Int?
    var availability: DiscoveryAvailability
    var primaryTitle: String
    var primarySymbol: String
    var isPrimaryBusy: Bool
    var watchlisted: Bool
    var onPrimary: () -> Void
    var onWatchlist: () -> Void
    var onOpenTrakt: (() -> Void)?

    init(
        item: DiscoveryItem,
        rank: Int?,
        availability: DiscoveryAvailability,
        primaryTitle: String,
        primarySymbol: String,
        isPrimaryBusy: Bool,
        watchlisted: Bool,
        onPrimary: @escaping () -> Void,
        onWatchlist: @escaping () -> Void,
        onOpenTrakt: (() -> Void)? = nil
    ) {
        self.item = item
        self.rank = rank
        self.availability = availability
        self.primaryTitle = primaryTitle
        self.primarySymbol = primarySymbol
        self.isPrimaryBusy = isPrimaryBusy
        self.watchlisted = watchlisted
        self.onPrimary = onPrimary
        self.onWatchlist = onWatchlist
        self.onOpenTrakt = onOpenTrakt
    }

    func makeContentView() -> UIView & UIContentView {
        DiscoveryHeroContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryHeroConfiguration {
        self
    }
}

/// The hero's content: artwork behind a fade into the canvas, Trakt's eyebrow, the title or its logo, the rank, the story and
/// the Request and Watchlist actions. The two buttons stay separate accessibility elements.
final class DiscoveryHeroContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private static let cornerRadius: CGFloat = 20
    private static let wideInset: CGFloat = 20

    private let cardView = UIView()
    private let imageView = UIImageView()
    private let placeholderView = UIImageView()
    private let fadeView = DiscoveryGradientView(
        colors: {
            [
                UIColor.clear,
                UIColor.clear,
                UIColor.black.withAlphaComponent(0.55),
                UIColor.black.withAlphaComponent(0.72),
                Theme.Color.canvas,
            ]
        },
        locations: [0, 0.28, 0.52, 0.82, 1]
    )
    private let availabilitySlot = UIView()
    private let eyebrowButton = UIButton()
    private let titleSlot = UIView()
    private let titleLabel = UILabel()
    private let logoView = UIImageView()
    private let rankLabel = UILabel()
    private let titleRow = UIStackView()
    private let metaLabel = UILabel()
    private let overviewLabel = UILabel()
    private let primaryButton = UIButton()
    private let watchlistButton = UIButton()
    private let actionRow = UIStackView()
    private let textBlock = UIStackView()
    private let textStack = UIStackView()
    private let summary = DiscoverySummaryElement()
    private var cardLeading: NSLayoutConstraint?
    private var cardTrailing: NSLayoutConstraint?
    private var imageTask: Task<Void, Never>?
    private var logoTask: Task<Void, Never>?
    private var currentArtworkURL: URL?
    private var currentLogoURL: URL?
    private var onPrimary: (() -> Void)?
    private var onWatchlist: (() -> Void)?
    private var onOpenTrakt: (() -> Void)?

    init(configuration: DiscoveryHeroConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        setupViews()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        imageTask?.cancel()
        logoTask?.cancel()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateCardInsets()
        ringsFocus(around: cardView, cornerRadius: Self.cornerRadius)
    }

    /// Stops both artwork loads when the cell is handed to another title, and asks for them again next time.
    func cancelImageTasks() {
        imageTask?.cancel()
        imageTask = nil
        logoTask?.cancel()
        logoTask = nil
        currentArtworkURL = nil
        currentLogoURL = nil
    }

    private func setupViews() {
        cardView.backgroundColor = Theme.Color.surfaceRaised
        cardView.layer.cornerRadius = Self.cornerRadius
        cardView.layer.cornerCurve = .continuous
        cardView.clipsToBounds = true
        cardView.liftsOnHover(cornerRadius: Self.cornerRadius)

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.ignoreIntrinsicSize()

        placeholderView.image = UIImage(systemName: "film")
        placeholderView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 40, weight: .light)
        placeholderView.tintColor = Theme.Color.labelTertiary
        placeholderView.contentMode = .center

        configureEyebrow()
        configureTitle()
        configureNavRow()
        configureMeta()
        configureActions()

        textBlock.axis = .vertical
        textBlock.alignment = .fill
        textBlock.spacing = 0
        textBlock.addArrangedSubview(eyebrowButton)
        textBlock.addArrangedSubview(titleRow)
        textBlock.addArrangedSubview(metaLabel)
        textBlock.addArrangedSubview(overviewLabel)
        textBlock.setCustomSpacing(8, after: eyebrowButton)
        textBlock.setCustomSpacing(6, after: titleRow)
        textBlock.setCustomSpacing(10, after: metaLabel)

        textStack.axis = .vertical
        textStack.alignment = .fill
        textStack.spacing = 0
        textStack.addArrangedSubview(textBlock)
        textStack.addArrangedSubview(actionRow)
        textStack.setCustomSpacing(16, after: textBlock)

        [cardView, imageView, placeholderView, fadeView, availabilitySlot, textBlock, textStack, summary].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
        }
        addSubview(cardView)
        [imageView, placeholderView, fadeView, availabilitySlot, textStack].forEach { cardView.addSubview($0) }
        cardView.addSubview(summary)

        let leading = cardView.leadingAnchor.constraint(equalTo: leadingAnchor)
        let trailing = cardView.trailingAnchor.constraint(equalTo: trailingAnchor)
        cardLeading = leading
        cardTrailing = trailing

        let stackTop = textStack.topAnchor.constraint(greaterThanOrEqualTo: cardView.topAnchor, constant: 16)
        stackTop.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: topAnchor),
            leading,
            trailing,
            cardView.bottomAnchor.constraint(equalTo: bottomAnchor),

            imageView.topAnchor.constraint(equalTo: cardView.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),

            placeholderView.centerXAnchor.constraint(equalTo: cardView.centerXAnchor),
            placeholderView.topAnchor.constraint(equalTo: cardView.topAnchor, constant: Theme.Space.xl),

            fadeView.topAnchor.constraint(equalTo: cardView.topAnchor),
            fadeView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            fadeView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            fadeView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),

            availabilitySlot.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 16),
            availabilitySlot.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -16),
            availabilitySlot.leadingAnchor.constraint(greaterThanOrEqualTo: cardView.leadingAnchor, constant: 16),

            textStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 20),
            textStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -20),
            textStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -20),
            stackTop,

            summary.topAnchor.constraint(equalTo: textBlock.topAnchor),
            summary.leadingAnchor.constraint(equalTo: textBlock.leadingAnchor),
            summary.trailingAnchor.constraint(equalTo: textBlock.trailingAnchor),
            summary.bottomAnchor.constraint(equalTo: textBlock.bottomAnchor),
        ])

        summary.onActivate = { [weak self] in self?.activateEnclosingCell() }

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: DiscoveryHeroContentView, _: UITraitCollection) in
            view.updateActionLayout()
            view.apply()
        }
        updateActionLayout()
    }

    private func configureEyebrow() {
        eyebrowButton.addAction(UIAction { [weak self] _ in self?.onOpenTrakt?() }, for: .primaryActionTriggered)

        eyebrowButton.layer.shadowColor = UIColor.black.cgColor
        eyebrowButton.layer.shadowOpacity = 0.45
        eyebrowButton.layer.shadowRadius = 4
        eyebrowButton.layer.shadowOffset = .zero
    }

    private func configureTitle() {
        titleLabel.font = DiscoveryType.heroTitle
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.layer.shadowColor = UIColor.black.cgColor
        titleLabel.layer.shadowOpacity = 0.35
        titleLabel.layer.shadowRadius = 4
        titleLabel.layer.shadowOffset = .zero

        logoView.contentMode = .scaleAspectFit
        logoView.ignoreIntrinsicSize()
        logoView.isHidden = true

        titleSlot.addSubview(titleLabel)
        titleSlot.addSubview(logoView)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        logoView.translatesAutoresizingMaskIntoConstraints = false

        let logoWidth = logoView.widthAnchor.constraint(equalToConstant: 200)
        logoWidth.priority = UILayoutPriority(500)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: titleSlot.topAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: titleSlot.leadingAnchor),
            titleLabel.trailingAnchor.constraint(equalTo: titleSlot.trailingAnchor),
            titleLabel.bottomAnchor.constraint(equalTo: titleSlot.bottomAnchor),

            logoView.leadingAnchor.constraint(equalTo: titleSlot.leadingAnchor),
            logoView.trailingAnchor.constraint(lessThanOrEqualTo: titleSlot.trailingAnchor),
            logoView.centerYAnchor.constraint(equalTo: titleSlot.centerYAnchor),
            logoView.heightAnchor.constraint(equalToConstant: 54),
            logoView.widthAnchor.constraint(lessThanOrEqualToConstant: 240),
            logoWidth,

            titleSlot.heightAnchor.constraint(greaterThanOrEqualToConstant: 54),
        ])
        titleSlot.setContentHuggingPriority(.defaultLow, for: .horizontal)
    }

    private func configureNavRow() {
        rankLabel.setContentHuggingPriority(.required, for: .horizontal)
        rankLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        rankLabel.isHidden = true

        titleRow.axis = .horizontal
        titleRow.alignment = .bottom
        titleRow.spacing = 12
        titleRow.addArrangedSubview(titleSlot)
        titleRow.addArrangedSubview(rankLabel)
    }

    private func configureMeta() {
        metaLabel.font = DiscoveryType.heroMeta
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.textColor = UIColor.white.withAlphaComponent(0.82)
        metaLabel.numberOfLines = 1

        overviewLabel.font = DiscoveryType.body
        overviewLabel.adjustsFontForContentSizeCategory = true
        overviewLabel.textColor = UIColor.white.withAlphaComponent(0.86)
        overviewLabel.numberOfLines = 2
        overviewLabel.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    }

    private func configureActions() {
        primaryButton.isPointerInteractionEnabled = true
        primaryButton.setContentHuggingPriority(.required, for: .horizontal)
        primaryButton.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        primaryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.primaryButtonHeight).isActive = true
        primaryButton.addAction(UIAction { [weak self] _ in self?.onPrimary?() }, for: .primaryActionTriggered)

        watchlistButton.isPointerInteractionEnabled = true
        watchlistButton.setContentHuggingPriority(.required, for: .horizontal)
        watchlistButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.minTarget).isActive = true
        watchlistButton.addAction(UIAction { [weak self] _ in self?.onWatchlist?() }, for: .primaryActionTriggered)

        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        actionRow.axis = .horizontal
        actionRow.alignment = .center
        actionRow.spacing = Theme.Space.s
        actionRow.addArrangedSubview(primaryButton)
        actionRow.addArrangedSubview(watchlistButton)
        actionRow.addArrangedSubview(spacer)
    }

    private func apply() {
        guard let config = configuration as? DiscoveryHeroConfiguration else { return }
        onPrimary = config.onPrimary
        onWatchlist = config.onWatchlist
        onOpenTrakt = config.onOpenTrakt

        titleLabel.text = config.item.title
        metaLabel.text = Self.metaLine(for: config.item)
        metaLabel.isHidden = (metaLabel.text ?? "").isEmpty
        overviewLabel.text = config.item.overview
        overviewLabel.isHidden = (config.item.overview ?? "").isEmpty

        applyEyebrow(config)
        applyRank(config)
        applyAvailability(config)
        applyPrimary(config)
        applyWatchlist(config)

        summary.accessibilityLabel = Self.spokenDescription(for: config)
        var elements: [UIView] = [summary, primaryButton, watchlistButton]
        if config.onOpenTrakt != nil { elements.insert(eyebrowButton, at: 1) }
        cardView.accessibilityElements = elements
        loadArtwork(config)
    }

    private func applyEyebrow(_ config: DiscoveryHeroConfiguration) {
        var eyebrow = UIButton.Configuration.plain()
        eyebrow.title = DiscoveryCopy.heroEyebrow.uppercased()
        eyebrow.image = BrandMark.trakt.menuImage
        eyebrow.imagePadding = 6
        eyebrow.baseForegroundColor = DiscoveryPalette.accent
        eyebrow.contentInsets = .zero
        eyebrow.titleLineBreakMode = .byTruncatingTail
        eyebrow.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = DiscoveryType.eyebrow
            outgoing.kern = 1.2
            return outgoing
        }
        eyebrowButton.configuration = eyebrow

        let tappable = config.onOpenTrakt != nil
        eyebrowButton.isUserInteractionEnabled = tappable
        eyebrowButton.isAccessibilityElement = tappable
        eyebrowButton.accessibilityTraits = .button
        eyebrowButton.accessibilityLabel = tappable ? DiscoveryCopy.openOnTrakt : nil
    }

    private func applyRank(_ config: DiscoveryHeroConfiguration) {
        guard let rank = config.rank else {
            rankLabel.isHidden = true
            return
        }
        rankLabel.isHidden = false
        rankLabel.attributedText = NSAttributedString(string: DiscoveryCopy.rank(rank), attributes: [
            .font: Self.rankFont,
            .foregroundColor: UIColor.white,
            .strokeColor: DiscoveryPalette.accent,
            .strokeWidth: -5,
        ])
    }

    private func applyAvailability(_ config: DiscoveryHeroConfiguration) {
        availabilitySlot.subviews.forEach { $0.removeFromSuperview() }
        guard let text = DiscoveryCopy.badge(config.availability), let color = discoveryAvailabilityColor(config.availability) else { return }
        let pill = DiscoveryStyle.availabilityPill(text, color: color)
        availabilitySlot.addSubview(pill)
        pill.pinEdges(to: availabilitySlot)
    }

    private func applyPrimary(_ config: DiscoveryHeroConfiguration) {
        DiscoveryStyle.applyPrimary(primaryButton, title: config.primaryTitle, symbol: config.primarySymbol)
        var primary = primaryButton.configuration
        primary?.showsActivityIndicator = config.isPrimaryBusy
        primaryButton.configuration = primary
        primaryButton.isUserInteractionEnabled = !config.isPrimaryBusy
        primaryButton.accessibilityLabel = config.primaryTitle
    }

    private func applyWatchlist(_ config: DiscoveryHeroConfiguration) {
        let symbol = config.watchlisted ? "bookmark.fill" : "bookmark"
        DiscoveryStyle.applySecondary(watchlistButton, title: WatchlistService.title, symbol: symbol)
        watchlistButton.accessibilityLabel = config.watchlisted ? WatchlistService.remove : WatchlistService.add
    }

    private func loadArtwork(_ config: DiscoveryHeroConfiguration) {
        loadBackdrop(config.item)
        loadLogo(config.item)
    }

    private func loadBackdrop(_ item: DiscoveryItem) {
        let url = item.backdropURL ?? item.posterURL
        guard url != currentArtworkURL else { return }
        currentArtworkURL = url
        imageTask?.cancel()
        imageTask = nil
        imageView.image = nil
        placeholderView.isHidden = false
        guard let url else { return }
        imageTask = Task { [weak self] in
            let image = await RemoteImageLoader.shared.image(at: url)
            guard !Task.isCancelled, let self, let image else { return }
            self.show(image)
        }
    }

    private func loadLogo(_ item: DiscoveryItem) {
        guard let url = item.logoURL else {
            currentLogoURL = nil
            logoTask?.cancel()
            logoTask = nil
            logoView.isHidden = true
            titleLabel.isHidden = false
            return
        }
        guard url != currentLogoURL else { return }
        currentLogoURL = url
        logoTask?.cancel()
        logoView.isHidden = true
        titleLabel.isHidden = false
        logoTask = Task { [weak self] in
            let image = await RemoteImageLoader.shared.image(at: url)
            guard !Task.isCancelled, let self, let image else { return }
            self.logoView.image = image
            self.logoView.isHidden = false
            self.titleLabel.isHidden = true
        }
    }

    private func show(_ image: UIImage) {
        placeholderView.isHidden = true
        guard !UIAccessibility.isReduceMotionEnabled else {
            imageView.image = image
            return
        }
        UIView.transition(with: imageView, duration: 0.25, options: .transitionCrossDissolve) {
            self.imageView.image = image
        }
    }

    private func updateCardInsets() {
        let inset = Theme.Room(width: bounds.width) == .compact ? 0 : Self.wideInset
        guard cardLeading?.constant != inset else { return }
        cardLeading?.constant = inset
        cardTrailing?.constant = -inset
    }

    private func updateActionLayout() {
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        actionRow.axis = large ? .vertical : .horizontal
        actionRow.alignment = large ? .leading : .center
    }

    private func activateEnclosingCell() {
        var view: UIView? = superview
        while let candidate = view {
            if let cell = candidate as? UICollectionViewCell {
                _ = cell.accessibilityActivate()
                return
            }
            view = candidate.superview
        }
    }

    private static var rankFont: UIFont {
        Theme.Font.scaled(.largeTitle, 46, .heavy, maximum: 68).withSystemDesign(.rounded)
    }

    private static func metaLine(for item: DiscoveryItem) -> String {
        var parts: [String] = []
        if let year = item.year { parts.append(String(year)) }
        if let runtime = item.runtimeText { parts.append(runtime) }
        if let genre = item.displayGenres.first { parts.append(genre) }
        if let rating = DiscoveryCopy.rating(item.rating) { parts.append(rating) }
        return parts.joined(separator: " · ")
    }

    private static func spokenDescription(for config: DiscoveryHeroConfiguration) -> String {
        var parts = [config.item.title]
        if let rank = config.rank { parts.append(DiscoveryCopy.rank(rank)) }
        if let percent = percentOnTrakt(config.item.rating) { parts.append(percent) }
        if let badge = DiscoveryCopy.badge(config.availability) { parts.append(badge) }
        return parts.joined(separator: ", ")
    }
}

/// The hero in a collection: its height grows with the room it has, and it hands its artwork loads back when it is reused.
final class DiscoveryHeroCell: UICollectionViewCell {
    static let reuseIdentifier = "discovery.hero"

    func configure(_ configuration: DiscoveryHeroConfiguration) {
        contentConfiguration = configuration
    }

    /// A phone's 380 points, taller with the width up to 520, and never more than 62 percent of the window.
    static func height(width: CGFloat) -> CGFloat {
        let minimum: CGFloat = 380
        let maximum: CGFloat = 520
        let preferred = min(maximum, max(minimum, minimum + (width - 600) * 0.4))
        guard let windowHeight = windowHeight() else { return preferred }
        return min(preferred, windowHeight * 0.62)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        heroContentView?.cancelImageTasks()
    }

    private var heroContentView: DiscoveryHeroContentView? {
        for view in contentView.subviews {
            if let hero = view as? DiscoveryHeroContentView { return hero }
        }
        return nil
    }

    private static func windowHeight() -> CGFloat? {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow?.bounds.height }
            .max()
    }
}

/// The top of a Discover shelf: the red Trakt eyebrow, the shelf's name and subtitle, and the way to its whole chart.
final class DiscoveryShelfHeaderView: UICollectionReusableView {
    static let reuseIdentifier = "discovery.shelf.header"

    var onAction: (() -> Void)?

    private let eyebrowLabel = UILabel()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let actionButton = UIButton(configuration: .plain())
    private var shelfTitle = ""
    private var actionTitle: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        onAction = nil
        shelfTitle = ""
        actionTitle = nil
        titleLabel.text = nil
        subtitleLabel.text = nil
        subtitleLabel.isHidden = true
        actionButton.isHidden = true
    }

    func configure(title: String, subtitle: String?, actionTitle: String?) {
        shelfTitle = title
        self.actionTitle = actionTitle
        titleLabel.text = title
        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = (subtitle ?? "").isEmpty
        applyActionTitle()
    }

    private func setupViews() {
        applyEyebrow()

        titleLabel.font = DiscoveryType.shelfTitle
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = 2
        titleLabel.accessibilityTraits = .header
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        subtitleLabel.font = DiscoveryType.shelfSubtitle
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.textColor = Theme.Color.labelSecondary
        subtitleLabel.numberOfLines = 2
        subtitleLabel.isHidden = true

        actionButton.setContentHuggingPriority(.required, for: .horizontal)
        actionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        actionButton.isPointerInteractionEnabled = true
        actionButton.isHidden = true
        actionButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.minTarget).isActive = true
        actionButton.addAction(UIAction { [weak self] _ in self?.onAction?() }, for: .primaryActionTriggered)

        let titleRow = UIStackView(arrangedSubviews: [titleLabel, actionButton])
        titleRow.axis = .horizontal
        titleRow.alignment = .center
        titleRow.spacing = 8

        let stack = UIStackView(arrangedSubviews: [eyebrowLabel, titleRow, subtitleLabel])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 2
        stack.setCustomSpacing(2, after: eyebrowLabel)
        stack.setCustomSpacing(2, after: titleRow)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: DiscoveryShelfHeaderView, _: UITraitCollection) in
            view.applyEyebrow()
            view.applyActionTitle()
        }
    }

    private func applyEyebrow() {
        eyebrowLabel.attributedText = NSAttributedString(
            string: TraktCopy.name.uppercased(),
            attributes: [.font: DiscoveryType.eyebrow, .foregroundColor: DiscoveryPalette.accentText, .kern: 1.4]
        )
    }

    private func applyActionTitle() {
        guard let actionTitle, !actionTitle.isEmpty else {
            actionButton.isHidden = true
            actionButton.configuration = nil
            return
        }
        actionButton.isHidden = false
        var config = UIButton.Configuration.plain()
        config.title = actionTitle
        config.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        config.imagePlacement = .trailing
        config.imagePadding = 3
        config.baseForegroundColor = DiscoveryPalette.accentText
        config.contentInsets = NSDirectionalEdgeInsets(top: 11, leading: 8, bottom: 11, trailing: 0)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = DiscoveryType.cardTitle
            return outgoing
        }
        actionButton.configuration = config
        actionButton.accessibilityLabel = "\(actionTitle) \(shelfTitle)"
    }
}

/// The Discover feed while Trakt is not connected: Trakt's mark, what the tab gives, the way to connect it, and a line for
/// whatever else has to be said about this build.
final class DiscoveryConnectView: UIView {
    var secondaryLine: String? {
        didSet { applySecondaryLine() }
    }

    private let onConnect: () -> Void
    private let card = UIView()
    private let mark = UIImageView()
    private let titleLabel = UILabel()
    private let storyLabel = UILabel()
    private let connectButton = UIButton()
    private let secondaryLabel = UILabel()

    init(onConnect: @escaping () -> Void) {
        self.onConnect = onConnect
        super.init(frame: .zero)
        setupViews()
        applySecondaryLine()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func setupViews() {
        card.backgroundColor = Theme.Color.surface
        card.layer.cornerRadius = Theme.Radius.m
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = Theme.Color.separator.cgColor

        mark.image = BrandMark.trakt.image
        mark.contentMode = .scaleAspectFit
        mark.isAccessibilityElement = false
        mark.heightAnchor.constraint(equalToConstant: 40).isActive = true

        titleLabel.text = DiscoveryCopy.connectTitle
        titleLabel.font = DiscoveryType.shelfTitle
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.Color.label
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityTraits = .header

        storyLabel.text = DiscoveryCopy.connectStory
        storyLabel.font = DiscoveryType.body
        storyLabel.adjustsFontForContentSizeCategory = true
        storyLabel.textColor = Theme.Color.labelSecondary
        storyLabel.textAlignment = .center
        storyLabel.numberOfLines = 0

        DiscoveryStyle.applyPrimary(connectButton, title: TraktCopy.connect, symbol: "link")
        connectButton.isPointerInteractionEnabled = true
        connectButton.accessibilityIdentifier = "discover.connect"
        connectButton.addAction(UIAction { [weak self] _ in self?.onConnect() }, for: .primaryActionTriggered)
        connectButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.primaryButtonHeight).isActive = true

        secondaryLabel.font = Theme.Font.footnote
        secondaryLabel.adjustsFontForContentSizeCategory = true
        secondaryLabel.textColor = Theme.Color.labelTertiary
        secondaryLabel.textAlignment = .center
        secondaryLabel.numberOfLines = 0
        secondaryLabel.isHidden = true

        let stack = UIStackView(arrangedSubviews: [mark, titleLabel, storyLabel, connectButton, secondaryLabel])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 8
        stack.setCustomSpacing(12, after: titleLabel)
        stack.setCustomSpacing(20, after: storyLabel)
        stack.setCustomSpacing(12, after: connectButton)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        let fill = card.widthAnchor.constraint(equalTo: widthAnchor, constant: -32)
        fill.priority = .defaultHigh

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            card.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 8),
            card.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
            fill,

            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -24),
        ])
    }

    private func applySecondaryLine() {
        secondaryLabel.text = secondaryLine
        secondaryLabel.isHidden = (secondaryLine ?? "").isEmpty
    }
}

/// A poster place while the Discover feed is on its way: the artwork block and the room its caption takes, under one light.
final class DiscoverySkeletonCell: UICollectionViewCell {
    static let reuseIdentifier = "discovery.skeleton"

    private let canvas = SkeletonCanvasView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func setupViews() {
        contentView.backgroundColor = .clear
        canvas.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(canvas)
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: contentView.topAnchor),
            canvas.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])

        let poster = canvas.makeBlock(cornerRadius: Theme.Radius.s)
        let titleHeight = ceil(DiscoveryType.cardTitle.lineHeight)
        let metaHeight = ceil(DiscoveryType.cardMeta.lineHeight)
        let lines = UIStackView()
        lines.axis = .vertical
        lines.spacing = 6
        lines.translatesAutoresizingMaskIntoConstraints = false

        canvas.addSubview(poster)
        canvas.addSubview(lines)
        poster.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            poster.topAnchor.constraint(equalTo: canvas.topAnchor),
            poster.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
            poster.trailingAnchor.constraint(equalTo: canvas.trailingAnchor),
            poster.heightAnchor.constraint(equalTo: poster.widthAnchor, multiplier: Theme.Size.posterAspect),

            lines.topAnchor.constraint(equalTo: poster.bottomAnchor, constant: 8),
            lines.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
            lines.trailingAnchor.constraint(equalTo: canvas.trailingAnchor),
        ])

        canvas.addLine(0.92, to: lines, height: titleHeight, cornerRadius: 4)
        canvas.addLine(0.6, to: lines, height: titleHeight, cornerRadius: 4)
        canvas.addLine(0.45, to: lines, height: metaHeight, cornerRadius: 4)
    }
}

/// An invisible element that reads a card or a hero as one sentence and hands its activation to the cell it sits in.
private final class DiscoverySummaryElement: UIView {
    var onActivate: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityActivate() -> Bool {
        guard let onActivate else { return false }
        onActivate()
        return true
    }
}

/// A vertical gradient whose colours are resolved again for each interface style, so a fade into the canvas follows the canvas.
private final class DiscoveryGradientView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    private let colors: () -> [UIColor]
    private var locations: [CGFloat] {
        didSet { applyLocations() }
    }

    init(colors: @escaping () -> [UIColor], locations: [CGFloat]) {
        self.colors = colors
        self.locations = locations
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        guard let gradient = layer as? CAGradientLayer else { return }
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        applyColors()
        applyLocations()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: DiscoveryGradientView, _: UITraitCollection) in
            view.applyColors()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func applyColors() {
        traitCollection.performAsCurrent {
            (layer as? CAGradientLayer)?.colors = colors().map(\.cgColor)
        }
    }

    private func applyLocations() {
        (layer as? CAGradientLayer)?.locations = locations.map { NSNumber(value: Double($0)) }
    }
}

/// The colour a title's availability wears: Plex gold on the server, green once ready, Trakt red on its way, muted when refused.
private func discoveryAvailabilityColor(_ availability: DiscoveryAvailability) -> UIColor? {
    switch availability {
    case .onServer:
        return DiscoveryPalette.gold
    case .inSeerr(let state):
        switch state {
        case .available, .partiallyAvailable:
            return DiscoveryPalette.ok
        case .declined, .failed, .blocklisted:
            return UIColor.white.withAlphaComponent(0.7)
        case .notRequested, .pending, .approved, .downloading:
            return DiscoveryPalette.accent
        }
    case .notAvailable, .unknown:
        return nil
    }
}

/// The Trakt score as a card and a hero read it aloud.
private func percentOnTrakt(_ rating: Double?) -> String? {
    guard let text = DiscoveryCopy.rating(rating), let value = Int(text.dropLast()) else { return nil }
    return String(localized: "\(value) percent on Trakt", comment: "A Trakt score read aloud on a Discover card, e.g. 84 percent on Trakt")
}

private extension UIView {
    /// Lays this view over all four edges of the view that holds it.
    func pinEdges(to container: UIView) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: container.topAnchor),
            leadingAnchor.constraint(equalTo: container.leadingAnchor),
            trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }
}
