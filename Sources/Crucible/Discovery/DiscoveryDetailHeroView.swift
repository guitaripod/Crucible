import CrucibleCore
import CrucibleDesign
import CrucibleIntelligence
import MidgarCore
@preconcurrency import UIKit

// MARK: - Hero

/// The title's backdrop, poster, name, score and the actions a viewer takes from its page.
struct DiscoveryDetailHeroConfiguration: UIContentConfiguration {
    var item: DiscoveryItem
    var detail: DiscoveryDetail?
    var availability: DiscoveryAvailability
    var watchlisted: Bool
    var trailer: URL?
    var canPlay: Bool
    var topInset: CGFloat
    var menu: UIMenu?
    var onPrimary: () -> Void
    var onWatchlist: () -> Void
    var onPlay: () -> Void
    var onTrailer: () -> Void

    init(
        item: DiscoveryItem,
        detail: DiscoveryDetail?,
        availability: DiscoveryAvailability,
        watchlisted: Bool,
        trailer: URL?,
        canPlay: Bool,
        topInset: CGFloat = 64,
        menu: UIMenu?,
        onPrimary: @escaping () -> Void = {},
        onWatchlist: @escaping () -> Void = {},
        onPlay: @escaping () -> Void = {},
        onTrailer: @escaping () -> Void = {}
    ) {
        self.item = item
        self.detail = detail
        self.availability = availability
        self.watchlisted = watchlisted
        self.trailer = trailer
        self.canPlay = canPlay
        self.topInset = topInset
        self.menu = menu
        self.onPrimary = onPrimary
        self.onWatchlist = onWatchlist
        self.onPlay = onPlay
        self.onTrailer = onTrailer
    }

    func makeContentView() -> UIView & UIContentView {
        DiscoveryDetailHeroContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryDetailHeroConfiguration {
        self
    }
}

final class DiscoveryDetailHeroContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private static let inset: CGFloat = Theme.Space.m + 4
    private static let wideInset: CGFloat = 28

    private let imageView = UIImageView()
    private let placeholderView = UIImageView()
    private let fadeView = DiscoveryHeroFadeView()
    private let availabilitySlot = UIView()
    private let posterView = UIImageView()
    private let eyebrowLabel = UILabel()
    private let titleLabel = UILabel()
    private let taglineLabel = UILabel()
    private let metaLabel = UILabel()
    private let genresLabel = UILabel()
    private let scoreSlot = UIView()
    private let primaryButton = UIButton()
    private let playButton = UIButton()
    private let progressView = UIProgressView(progressViewStyle: .default)
    private let watchlistButton: UIButton
    private let trailerButton: UIButton
    private let moreButton: UIButton
    private let primaryRow = UIStackView()
    private let iconRow = UIStackView()
    private let actionStack = UIStackView()
    private let textStack = UIStackView()
    private let contentRow = UIStackView()
    private var contentLeading: NSLayoutConstraint?
    private var contentTrailing: NSLayoutConstraint?
    private var posterWidth: NSLayoutConstraint?
    private var availabilityTop: NSLayoutConstraint?
    private var contentTop: NSLayoutConstraint?
    private var imageTask: Task<Void, Never>?
    private var posterTask: Task<Void, Never>?
    private var currentBackdrop: URL?
    private var currentPoster: URL?
    private var onPrimary: (() -> Void)?
    private var onWatchlist: (() -> Void)?
    private var onPlay: (() -> Void)?
    private var onTrailer: (() -> Void)?

    init(configuration: DiscoveryDetailHeroConfiguration) {
        self.configuration = configuration
        watchlistButton = DiscoveryStyle.iconButton(
            symbol: "bookmark",
            accessibilityLabel: String(localized: "Add to Trakt Watchlist", comment: "Button that saves a Discover title to the Trakt watchlist")
        )
        trailerButton = DiscoveryStyle.iconButton(symbol: "play.rectangle", accessibilityLabel: DiscoveryCopy.trailer)
        moreButton = DiscoveryStyle.iconButton(
            symbol: "ellipsis",
            accessibilityLabel: String(localized: "More", comment: "Button that opens the rest of a Discover title's actions")
        )
        super.init(frame: .zero)
        preferContentHeight()
        setupViews()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        imageTask?.cancel()
        posterTask?.cancel()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updatePosterVisibility()
        updateActionLayout()
    }

    private func setupViews() {
        backgroundColor = Theme.Color.canvas

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = Theme.Color.surfaceRaised
        imageView.ignoreIntrinsicSize()

        placeholderView.image = UIImage(systemName: "film")
        placeholderView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 40, weight: .light)
        placeholderView.tintColor = Theme.Color.labelTertiary
        placeholderView.contentMode = .center

        posterView.contentMode = .scaleAspectFill
        posterView.clipsToBounds = true
        posterView.layer.cornerRadius = Theme.Radius.s
        posterView.layer.cornerCurve = .continuous
        posterView.layer.borderWidth = 1
        posterView.layer.borderColor = Theme.Color.artHairline.cgColor
        posterView.backgroundColor = Theme.Color.surfaceRaised
        posterView.isHidden = true

        eyebrowLabel.attributedText = NSAttributedString(
            string: TraktCopy.name.uppercased(),
            attributes: [.font: DiscoveryType.eyebrow, .foregroundColor: DiscoveryPalette.accentOnArt, .kern: 1.4]
        )
        eyebrowLabel.isAccessibilityElement = false

        titleLabel.font = DiscoveryType.heroTitle
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 0
        titleLabel.layer.shadowColor = UIColor.black.cgColor
        titleLabel.layer.shadowOpacity = 0.4
        titleLabel.layer.shadowRadius = 5
        titleLabel.layer.shadowOffset = .zero

        taglineLabel.font = Theme.Font.scaled(.subheadline, UIFont.italicSystemFont(ofSize: 15), maximum: 24)
        taglineLabel.adjustsFontForContentSizeCategory = true
        taglineLabel.textColor = UIColor.white.withAlphaComponent(0.86)
        taglineLabel.numberOfLines = 0
        taglineLabel.isHidden = true

        metaLabel.font = DiscoveryType.heroMeta
        metaLabel.adjustsFontForContentSizeCategory = true
        metaLabel.textColor = UIColor.white.withAlphaComponent(0.9)
        metaLabel.numberOfLines = 2

        genresLabel.font = DiscoveryType.shelfSubtitle
        genresLabel.adjustsFontForContentSizeCategory = true
        genresLabel.textColor = UIColor.white.withAlphaComponent(0.72)
        genresLabel.numberOfLines = 0
        genresLabel.isHidden = true

        scoreSlot.isAccessibilityElement = false
        scoreSlot.setContentHuggingPriority(.required, for: .horizontal)
        scoreSlot.setContentCompressionResistancePriority(.required, for: .horizontal)

        configureButtons()
        configureRows()
        configureText()

        [imageView, placeholderView, fadeView, availabilitySlot, contentRow].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }

        let backdropHeight = imageView.heightAnchor.constraint(equalTo: imageView.widthAnchor, multiplier: 0.66)
        backdropHeight.priority = UILayoutPriority(750)
        let contentLeading = contentRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.inset)
        let contentTrailing = contentRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.inset)
        let availabilityTop = availabilitySlot.topAnchor.constraint(equalTo: topAnchor, constant: 76)
        let contentTop = contentRow.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 88)
        self.contentLeading = contentLeading
        self.contentTrailing = contentTrailing
        self.availabilityTop = availabilityTop
        self.contentTop = contentTop

        let posterWidth = posterView.widthAnchor.constraint(equalToConstant: 132)
        self.posterWidth = posterWidth
        NSLayoutConstraint.activate([
            posterWidth,
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            backdropHeight,

            placeholderView.centerXAnchor.constraint(equalTo: imageView.centerXAnchor),
            placeholderView.topAnchor.constraint(equalTo: imageView.topAnchor, constant: 96),

            fadeView.topAnchor.constraint(equalTo: imageView.topAnchor),
            fadeView.leadingAnchor.constraint(equalTo: imageView.leadingAnchor),
            fadeView.trailingAnchor.constraint(equalTo: imageView.trailingAnchor),
            fadeView.bottomAnchor.constraint(equalTo: imageView.bottomAnchor),

            availabilityTop,
            availabilitySlot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -(Self.inset)),
            availabilitySlot.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: Self.inset),

            contentLeading,
            contentTrailing,
            contentRow.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.l),
            contentTop,

            posterView.heightAnchor.constraint(equalTo: posterView.widthAnchor, multiplier: Theme.Size.posterAspect),
        ])

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: DiscoveryDetailHeroContentView, _: UITraitCollection) in
            view.updateActionLayout()
        }
        updateActionLayout()
    }

    private func configureButtons() {
        primaryButton.isPointerInteractionEnabled = true
        primaryButton.setContentHuggingPriority(.required, for: .horizontal)
        primaryButton.titleLabel?.numberOfLines = 0
        primaryButton.configuration?.titleLineBreakMode = .byWordWrapping
        primaryButton.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        primaryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.primaryButtonHeight).isActive = true
        primaryButton.addAction(UIAction { [weak self] _ in self?.onPrimary?() }, for: .primaryActionTriggered)

        playButton.isPointerInteractionEnabled = true
        playButton.setContentHuggingPriority(.required, for: .horizontal)
        playButton.titleLabel?.numberOfLines = 0
        playButton.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        playButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.minTarget).isActive = true
        playButton.addAction(UIAction { [weak self] _ in self?.onPlay?() }, for: .primaryActionTriggered)
        DiscoveryStyle.applySecondary(playButton, title: DiscoveryCopy.playingOnPlex, symbol: "play.fill")
        playButton.configuration?.titleLineBreakMode = .byWordWrapping
        playButton.accessibilityLabel = DiscoveryCopy.playingOnPlex

        progressView.trackTintColor = UIColor.white.withAlphaComponent(0.24)
        progressView.progressTintColor = DiscoveryPalette.accentOnArt
        progressView.isHidden = true
        progressView.heightAnchor.constraint(equalToConstant: 4).isActive = true

        watchlistButton.addAction(UIAction { [weak self] _ in self?.onWatchlist?() }, for: .primaryActionTriggered)
        trailerButton.addAction(UIAction { [weak self] _ in self?.onTrailer?() }, for: .primaryActionTriggered)
        moreButton.showsMenuAsPrimaryAction = true
    }

    private func configureRows() {
        let primarySpacer = UIView()
        primarySpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        primaryRow.axis = .horizontal
        primaryRow.alignment = .center
        primaryRow.spacing = Theme.Space.s
        primaryRow.addArrangedSubview(primaryButton)
        primaryRow.addArrangedSubview(playButton)
        primaryRow.addArrangedSubview(primarySpacer)

        let iconSpacer = UIView()
        iconSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        iconRow.axis = .horizontal
        iconRow.alignment = .center
        iconRow.spacing = Theme.Space.xs
        iconRow.addArrangedSubview(watchlistButton)
        iconRow.addArrangedSubview(trailerButton)
        iconRow.addArrangedSubview(moreButton)
        iconRow.addArrangedSubview(iconSpacer)

        actionStack.axis = .vertical
        actionStack.alignment = .fill
        actionStack.spacing = Theme.Space.xs
        actionStack.addArrangedSubview(primaryRow)
        actionStack.addArrangedSubview(progressView)
        actionStack.addArrangedSubview(iconRow)
        actionStack.setCustomSpacing(Theme.Space.s, after: progressView)
    }

    private func configureText() {
        let scoreRow = UIStackView(arrangedSubviews: [scoreSlot, metaLabel, UIView()])
        scoreRow.axis = .horizontal
        scoreRow.alignment = .center
        scoreRow.spacing = Theme.Space.xs
        scoreRow.arrangedSubviews.last?.setContentHuggingPriority(.defaultLow, for: .horizontal)

        textStack.axis = .vertical
        textStack.alignment = .fill
        textStack.spacing = 6
        textStack.addArrangedSubview(eyebrowLabel)
        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(taglineLabel)
        textStack.addArrangedSubview(scoreRow)
        textStack.addArrangedSubview(genresLabel)
        textStack.addArrangedSubview(actionStack)
        textStack.setCustomSpacing(10, after: eyebrowLabel)
        textStack.setCustomSpacing(10, after: taglineLabel)
        textStack.setCustomSpacing(Theme.Space.m, after: genresLabel)
        textStack.setCustomSpacing(Theme.Space.s, after: scoreRow)

        contentRow.axis = .horizontal
        contentRow.alignment = .bottom
        contentRow.spacing = Theme.Space.m
        contentRow.addArrangedSubview(posterView)
        contentRow.addArrangedSubview(textStack)
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textStack.setContentCompressionResistancePriority(.required, for: .vertical)
        [eyebrowLabel, titleLabel, taglineLabel, metaLabel, genresLabel, actionStack].forEach {
            $0.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        textStack.widthAnchor.constraint(lessThanOrEqualToConstant: Theme.readableWidth).isActive = true
    }

    private func apply() {
        guard let config = configuration as? DiscoveryDetailHeroConfiguration else { return }
        onPrimary = config.onPrimary
        onWatchlist = config.onWatchlist
        onPlay = config.onPlay
        onTrailer = config.onTrailer

        let target = config.detail?.item ?? config.item
        titleLabel.text = target.title
        taglineLabel.text = target.tagline
        taglineLabel.isHidden = (target.tagline ?? "").isEmpty
        metaLabel.text = Self.metaLine(target)
        metaLabel.isHidden = (metaLabel.text ?? "").isEmpty
        genresLabel.text = target.displayGenres.prefix(3).joined(separator: " · ")
        genresLabel.isHidden = target.genres.isEmpty
        availabilityTop?.constant = config.topInset + 12
        contentTop?.constant = config.topInset + 12

        applyScore(target)
        applyAvailability(config.availability)
        applyPrimary(config)
        applyWatchlist(config.watchlisted)
        applyTrailer(config.trailer)
        applyMenu(config.menu)
        loadArtwork(target)
    }

    private func applyScore(_ item: DiscoveryItem) {
        scoreSlot.subviews.forEach { $0.removeFromSuperview() }
        scoreSlot.isAccessibilityElement = false
        guard let text = DiscoveryCopy.rating(item.rating) else { return }
        let pill = DiscoveryStyle.ratingPill(text)
        scoreSlot.addSubview(pill)
        pill.pinEdges(to: scoreSlot)
        scoreSlot.accessibilityLabel = String(
            localized: "\(Int((item.rating ?? 0) * 10)) percent on Trakt",
            comment: "A Trakt score read aloud on a Discover title page, e.g. 84 percent on Trakt"
        )
        scoreSlot.isAccessibilityElement = true
    }

    private func applyAvailability(_ availability: DiscoveryAvailability) {
        availabilitySlot.subviews.forEach { $0.removeFromSuperview() }
        availabilitySlot.isAccessibilityElement = false
        if case .inSeerr(.notRequested) = availability { return }
        guard let text = DiscoveryCopy.badge(availability) else { return }
        let tint = discoveryAvailabilityColor(availability) ?? DiscoveryPalette.accentOnArt
        let pill = DiscoveryStyle.availabilityPill(text, color: tint)
        availabilitySlot.addSubview(pill)
        pill.pinEdges(to: availabilitySlot)
        availabilitySlot.isAccessibilityElement = true
        availabilitySlot.accessibilityLabel = text
    }

    private func applyPrimary(_ config: DiscoveryDetailHeroConfiguration) {
        let state = DiscoveryRequestState(config.availability)
        if state == .request {
            DiscoveryStyle.applyPrimary(primaryButton, title: state.title, symbol: "plus")
        } else {
            DiscoveryStyle.applySecondary(primaryButton, title: state.title, symbol: state.symbol)
        }
        primaryButton.accessibilityLabel = state.title
        primaryButton.accessibilityHint = state.opensSheet
            ? String(localized: "Opens the request sheet", comment: "Hint on a Discover request button that opens Seerr's request sheet")
            : nil
        if let progress = state.progress {
            progressView.isHidden = false
            progressView.progress = Float(progress)
        } else {
            progressView.isHidden = true
        }
        playButton.isHidden = !config.canPlay
        playButton.accessibilityHint = String(localized: "Opens this title on your server", comment: "Hint on a Discover button that opens a title already on the server")
    }

    private func applyWatchlist(_ watchlisted: Bool) {
        var configuration = watchlistButton.configuration
        configuration?.image = UIImage(systemName: watchlisted ? "bookmark.fill" : "bookmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium))
        configuration?.baseForegroundColor = watchlisted ? DiscoveryPalette.accentOnArt : Theme.Color.label
        watchlistButton.configuration = configuration
        watchlistButton.accessibilityLabel = watchlisted ? Self.removeWatchlistTitle : DiscoveryCopy.addToTraktWatchlist
        watchlistButton.accessibilityValue = watchlisted
            ? String(localized: "On your watchlist", comment: "Accessibility value of a filled watchlist button")
            : String(localized: "Not on your watchlist", comment: "Accessibility value of an empty watchlist button")
    }

    private func applyTrailer(_ url: URL?) {
        trailerButton.isHidden = url == nil
    }

    private func applyMenu(_ menu: UIMenu?) {
        moreButton.menu = menu
        moreButton.isHidden = menu == nil
    }

    private func loadArtwork(_ item: DiscoveryItem) {
        loadBackdrop(item.backdropURL ?? item.posterURL)
        loadPoster(item.posterURL)
    }

    private func loadBackdrop(_ url: URL?) {
        guard url != currentBackdrop else { return }
        currentBackdrop = url
        imageTask?.cancel()
        imageView.image = nil
        placeholderView.isHidden = false
        guard let url else { return }
        imageTask = Task { [weak self] in
            let image = await RemoteImageLoader.shared.image(at: url)
            guard !Task.isCancelled, let self, let image else { return }
            self.placeholderView.isHidden = true
            if UIAccessibility.isReduceMotionEnabled {
                self.imageView.image = image
            } else {
                UIView.transition(with: self.imageView, duration: 0.25, options: .transitionCrossDissolve) {
                    self.imageView.image = image
                }
            }
        }
    }

    private func loadPoster(_ url: URL?) {
        guard url != currentPoster else { return }
        currentPoster = url
        posterTask?.cancel()
        posterView.image = nil
        guard let url else { return }
        posterTask = Task { [weak self] in
            let image = await RemoteImageLoader.shared.image(at: url)
            guard !Task.isCancelled, let self, let image else { return }
            self.posterView.image = image
        }
    }

    private func updatePosterVisibility() {
        let wide = Theme.Room(width: bounds.width) != .compact
        contentLeading?.constant = wide ? Self.wideInset : Self.inset
        contentTrailing?.constant = -(wide ? Self.wideInset : Self.inset)
        posterWidth?.constant = wide ? 132 : 96
        posterView.isHidden = false
    }

    private func updateActionLayout() {
        let stacked = bounds.width < 600 || traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        guard primaryRow.axis != (stacked ? .vertical : .horizontal) || primaryRow.alignment != (stacked ? .fill : .center) else { return }
        primaryRow.axis = stacked ? .vertical : .horizontal
        primaryRow.alignment = stacked ? .fill : .center
        primaryRow.distribution = .fill
        primaryRow.spacing = Theme.Space.xs
    }

    private static var removeWatchlistTitle: String {
        String(localized: "Remove from Trakt Watchlist", comment: "Action that takes a Discover title off the viewer's Trakt watchlist")
    }

    private static func metaLine(_ item: DiscoveryItem) -> String {
        var parts: [String] = []
        if let year = item.year { parts.append(String(year)) }
        if let runtime = item.runtimeText { parts.append(runtime) }
        if let certification = item.certification, !certification.isEmpty { parts.append(certification) }
        return parts.joined(separator: " · ")
    }
}

/// The hero's fade into the canvas, resolved again for each interface style so the page's bottom edge follows the theme.
private final class DiscoveryHeroFadeView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        guard let gradient = layer as? CAGradientLayer else { return }
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        gradient.locations = [0, 0.18, 0.4, 0.7, 0.92, 1]
        applyColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: DiscoveryHeroFadeView, _: UITraitCollection) in
            view.applyColors()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func applyColors() {
        traitCollection.performAsCurrent {
            (layer as? CAGradientLayer)?.colors = [
                UIColor.black.withAlphaComponent(0.5).cgColor,
                UIColor.clear.cgColor,
                UIColor.black.withAlphaComponent(0.3).cgColor,
                UIColor.black.withAlphaComponent(0.7).cgColor,
                UIColor.black.withAlphaComponent(0.85).cgColor,
                Theme.Color.canvas.cgColor,
            ]
        }
    }
}
