import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// One title as a Discover card draws it: its poster, its place on Trakt's chart, where it stands on the viewer's server and
/// the way to ask for it without leaving the feed.
struct DiscoveryCardConfiguration: UIContentConfiguration, Hashable {
    /// Whether a finger or pointer holds the card down.
    var isPressed = false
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
        var updated = self
        updated.isPressed = state.isPressed
        return updated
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
    private(set) var montageSubject: MontageSubject?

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

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { MontageStage.shared.leave(self) }
    }

    /// Stops the poster load when the cell is handed to another title, and asks for the artwork again next time.
    func cancelImageTask() {
        imageTask?.cancel()
        imageTask = nil
        currentArtworkKey = nil
    }

    private func setupViews() {
        cardView.liftsOnHover(cornerRadius: Theme.Radius.s)
        addGestureRecognizer(MontageHover(card: self))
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
        let montage = MontageSubject(config.item, availability: config.availability)
        if montage != montageSubject {
            MontageStage.shared.leave(self)
            montageSubject = montage
        }
        cardView.showsPress(config.isPressed)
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
            color = DiscoveryPalette.accentOnArt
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
        guard let text = config.item.visibleRating else { return }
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
        imageView.image = Self.cachedArtwork(for: config.item, width: 360)
        placeholderView.isHidden = imageView.image != nil
        guard key != nil, imageView.image == nil else { return }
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
            .strokeColor: DiscoveryPalette.accentOnArt,
            .strokeWidth: -6,
        ])
    }

    private static func spokenDescription(for config: DiscoveryCardConfiguration) -> String {
        var parts = [config.item.title]
        if let year = config.item.year { parts.append(String(year)) }
        if let percent = spokenScore(of: config.item) { parts.append(percent) }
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

    private static func cachedArtwork(for item: DiscoveryItem, width: Int) -> UIImage? {
        guard let url = item.posterURL ?? item.thumbURL else { return nil }
        guard item.posterURL == nil, url.scheme == nil else { return RemoteImageLoader.shared.cachedImage(at: url) }
        return ImageLoader.shared.cachedImage(path: url.absoluteString, width: width)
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

extension DiscoveryCardContentView: MontageCard {
    var montageCornerRadius: CGFloat { Theme.Radius.s }
    func layMontage(_ scenes: UIView) { lay(scenes, in: cardView, under: fadeView) }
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
