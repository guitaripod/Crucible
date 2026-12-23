import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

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
    private let metaRow = UIStackView()
    private let metaLabel = UILabel()
    private let ratingLabel = CoverableLabel()
    private let overviewLabel = CoverableLabel()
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
        textBlock.addArrangedSubview(metaRow)
        textBlock.addArrangedSubview(overviewLabel)
        textBlock.setCustomSpacing(8, after: eyebrowButton)
        textBlock.setCustomSpacing(6, after: titleRow)
        textBlock.setCustomSpacing(10, after: metaRow)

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
        for label in [metaLabel, ratingLabel] {
            label.font = DiscoveryType.heroMeta
            label.adjustsFontForContentSizeCategory = true
            label.textColor = UIColor.white.withAlphaComponent(0.82)
            label.numberOfLines = 1
        }
        metaLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        ratingLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        ratingLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        metaRow.axis = .horizontal
        metaRow.alignment = .firstBaseline
        metaRow.spacing = Self.metaSpacing
        metaRow.addArrangedSubview(metaLabel)
        metaRow.addArrangedSubview(ratingLabel)
        metaRow.addArrangedSubview(UIView())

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
        showMeta(for: config.item)
        overviewLabel.show(config.item.visibleOverview)
        overviewLabel.isHidden = config.item.visibleOverview == nil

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
        eyebrow.baseForegroundColor = DiscoveryPalette.accentOnArt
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
            .strokeColor: DiscoveryPalette.accentOnArt,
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

    private static let metaSpacing: CGFloat = 4

    /// The year, the format and the genre, and Trakt's score after them in a label of its own, which can be out of focus.
    private func showMeta(for item: DiscoveryItem) {
        let rating = item.visibleRating
        let facts = [item.year.map(String.init), item.formatText, item.displayGenres.first].compactMap { $0 }.joined(separator: " · ")
        metaLabel.text = rating == nil || facts.isEmpty ? facts : facts + " ·"
        metaLabel.isHidden = facts.isEmpty
        ratingLabel.show(rating)
        ratingLabel.isHidden = rating == nil
        metaRow.isHidden = facts.isEmpty && rating == nil
    }

    private static func spokenDescription(for config: DiscoveryHeroConfiguration) -> String {
        var parts = [config.item.title]
        if let rank = config.rank { parts.append(DiscoveryCopy.rank(rank)) }
        if let percent = spokenScore(of: config.item) { parts.append(percent) }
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
