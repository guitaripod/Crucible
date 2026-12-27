import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// A card of artwork, a 2:3 poster unless its grid gives it another shape, with its caption underneath.
/// Overlay chrome is limited to state badges (unwatched dot or count, progress, downloaded) so the artwork
/// stays legible.
struct PosterContentConfiguration: UIContentConfiguration, Hashable {
    /// Whether a finger or pointer holds the card down.
    var isPressed = false
    var posterPath: String?
    /// Artwork from outside the Plex server (a title only Seerr knows), loaded as is.
    var posterURL: URL?
    /// The card's height over its width, which its grid sets to the shape most of its artwork has. Artwork
    /// of another shape is shown whole inside it instead of being cropped to it.
    var artworkAspect: CGFloat = Theme.Size.posterAspect
    var title: String = ""
    var subtitle: String?
    var progress: Double?
    var placeholderIcon: String = "film"
    var isUnwatched: Bool = false
    var unwatchedCount: Int?
    /// A word for the corner pill when there is no count to show ("New", "New Season").
    var badgeText: String?
    /// The colour that word wears, when its state has one of its own; the accent otherwise.
    var badgeTint: UIColor?
    var isDownloaded: Bool = false
    /// Something listed that cannot be played here, such as an episode the server lacks: the artwork is drawn faint.
    var isDimmed: Bool = false
    var showPlayButton: Bool = false
    /// The glyph and the words of the chip in the artwork's corner, which a grid can use for any one-tap action.
    var quickActionSymbol: String = "play.fill"
    var quickActionLabel: String = String(localized: "Play")
    var onQuickPlay: (() -> Void)?
    /// While its grid picks titles, whether this one is picked (a filled check and an accent rim); nil otherwise. The
    /// cell's editing and selected state set it.
    var selection: Bool?
    /// Whether the title can be picked when its grid picks titles; a card that cannot (a rail above the grid) dims instead and
    /// offers no play button meanwhile.
    var isPickable = true
    /// Whether the title and subtitle show under the artwork; a dense grid shows artwork alone and leaves them to VoiceOver.
    var showsCaption = true
    /// The title whose scenes play over the artwork while a pointer rests on the card or a finger holds it.
    var montage: MontageSubject?

    static func == (lhs: PosterContentConfiguration, rhs: PosterContentConfiguration) -> Bool {
        lhs.posterPath == rhs.posterPath && lhs.posterURL == rhs.posterURL && lhs.artworkAspect == rhs.artworkAspect && lhs.title == rhs.title && lhs.subtitle == rhs.subtitle
            && lhs.progress == rhs.progress && lhs.isUnwatched == rhs.isUnwatched
            && lhs.unwatchedCount == rhs.unwatchedCount && lhs.badgeText == rhs.badgeText && lhs.badgeTint == rhs.badgeTint
            && lhs.isDownloaded == rhs.isDownloaded && lhs.isDimmed == rhs.isDimmed && lhs.showPlayButton == rhs.showPlayButton
            && lhs.quickActionSymbol == rhs.quickActionSymbol && lhs.quickActionLabel == rhs.quickActionLabel
            && lhs.selection == rhs.selection && lhs.isPickable == rhs.isPickable && lhs.showsCaption == rhs.showsCaption
            && lhs.montage == rhs.montage
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(posterPath)
        hasher.combine(posterURL)
        hasher.combine(artworkAspect)
        hasher.combine(title)
        hasher.combine(subtitle)
        hasher.combine(progress)
        hasher.combine(isUnwatched)
        hasher.combine(unwatchedCount)
        hasher.combine(badgeText)
        hasher.combine(badgeTint)
        hasher.combine(isDownloaded)
        hasher.combine(isDimmed)
        hasher.combine(showPlayButton)
        hasher.combine(quickActionSymbol)
        hasher.combine(quickActionLabel)
        hasher.combine(selection)
        hasher.combine(showsCaption)
        hasher.combine(montage)
    }

    func makeContentView() -> UIView & UIContentView {
        PosterContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> PosterContentConfiguration {
        guard let cell = state as? UICellConfigurationState else { return self }
        var updated = self
        updated.isPressed = cell.isHighlighted
        guard isPickable else {
            if cell.isEditing {
                updated.isDimmed = true
                updated.showPlayButton = false
            }
            return updated
        }
        updated.selection = cell.isEditing ? cell.isSelected : nil
        return updated
    }
}

/// The room a poster card keeps under its artwork for the title and the subtitle. Cards and the grids that lay them out both take
/// it from here, so a grid knows its rows' exact height without measuring a card and nothing moves as cards are drawn.
@MainActor
enum PosterCaption {
    /// Between the artwork and the title.
    static let gap: CGFloat = 7
    static let lineSpacing: CGFloat = 1

    static func titleLines(_ traits: UITraitCollection) -> Int {
        traits.preferredContentSizeCategory.isAccessibilityCategory ? 3 : 2
    }

    static func subtitleLines(_ traits: UITraitCollection) -> Int {
        traits.preferredContentSizeCategory.isAccessibilityCategory ? 2 : 1
    }

    static func height(_ traits: UITraitCollection) -> CGFloat {
        var title: CGFloat = 0
        var subtitle: CGFloat = 0
        traits.performAsCurrent {
            title = Theme.Font.caption1.lineHeight
            subtitle = Theme.Font.caption2Regular.lineHeight
        }
        return ceil(title * CGFloat(titleLines(traits)) + lineSpacing + subtitle * CGFloat(subtitleLines(traits)))
    }
}

final class PosterContentView: UIView, UIContentView {
    /// The width in pixels every poster is asked for.
    static let artworkWidth = 360

    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let cardView = UIView()
    private let imageView = UIImageView()
    private let placeholderView = UIImageView()
    private let progressBar = ProgressBar()
    private let unwatchedDot = UIView()
    private let countPill = UIView()
    private let countLabel = UILabel()
    private let downloadChip = Glass.effectView(fallback: .systemThinMaterialDark)
    private let playChip = UIButton()
    private let selectionMark = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let captionStack = UIStackView()
    private var captionHeightConstraint: NSLayoutConstraint?
    private var artworkAspectConstraint: NSLayoutConstraint?
    private var imageTask: Task<Void, Never>?
    private var onQuickPlay: (() -> Void)?
    private var currentPosterPath: String? = "__unset__"
    private var applied: PosterContentConfiguration?

    init(configuration: PosterContentConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        setupViews()
        apply()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: PosterContentView, _: UITraitCollection) in
            view.updateLineLimits()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { imageTask?.cancel() }

    override func layoutSubviews() {
        super.layoutSubviews()
        ringsFocus(around: cardView, cornerRadius: Theme.Radius.s)
    }

    private func setupViews() {
        cardView.liftsOnHover(cornerRadius: Theme.Radius.s)
        cardView.addGestureRecognizer(MontageHover(card: self))
        cardView.layer.cornerRadius = Theme.Radius.s
        cardView.layer.cornerCurve = .continuous
        cardView.layer.borderWidth = 1
        cardView.layer.borderColor = Theme.Color.artHairline.cgColor
        cardView.clipsToBounds = true
        cardView.backgroundColor = Theme.Color.surfaceRaised

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true

        placeholderView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 24, weight: .light)
        placeholderView.tintColor = Theme.Color.labelTertiary
        placeholderView.contentMode = .scaleAspectFit

        unwatchedDot.backgroundColor = Theme.Color.accent
        unwatchedDot.layer.cornerRadius = 5.5
        unwatchedDot.layer.borderWidth = 2
        unwatchedDot.layer.borderColor = UIColor.black.withAlphaComponent(0.45).cgColor

        countPill.backgroundColor = Theme.Color.accent
        countPill.layer.cornerRadius = 10
        countPill.layer.cornerCurve = .continuous
        countLabel.font = Theme.Font.scaled(.caption2, 11, .heavy, maximum: 14)
        countLabel.textColor = Theme.Color.onAccent
        countLabel.textAlignment = .center

        configureChip(downloadChip, symbol: "arrow.down", pointSize: 11, weight: .bold)
        configurePlayChip()

        titleLabel.font = Theme.Font.caption1
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.Color.label
        titleLabel.lineBreakMode = .byTruncatingTail

        subtitleLabel.font = Theme.Font.caption2Regular
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.textColor = Theme.Color.labelSecondary
        subtitleLabel.lineBreakMode = .byTruncatingTail

        let captionSpacer = UIView()
        captionSpacer.setContentHuggingPriority(.fittingSizeLevel, for: .vertical)
        [titleLabel, subtitleLabel, captionSpacer].forEach { captionStack.addArrangedSubview($0) }
        captionStack.axis = .vertical
        captionStack.spacing = PosterCaption.lineSpacing
        let captionHeight = captionStack.heightAnchor.constraint(greaterThanOrEqualToConstant: 0)
        captionHeight.isActive = true
        captionHeightConstraint = captionHeight

        let mainStack = UIStackView(arrangedSubviews: [cardView, captionStack])
        mainStack.axis = .vertical
        mainStack.spacing = PosterCaption.gap
        mainStack.alignment = .fill
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(mainStack)

        selectionMark.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        selectionMark.contentMode = .center
        selectionMark.layer.shadowColor = UIColor.black.cgColor
        selectionMark.layer.shadowOpacity = 0.45
        selectionMark.layer.shadowRadius = 3
        selectionMark.layer.shadowOffset = .zero
        selectionMark.isHidden = true

        [imageView, placeholderView, progressBar, unwatchedDot, countPill, downloadChip, playChip, selectionMark].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            cardView.addSubview($0)
        }
        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countPill.addSubview(countLabel)
        cardView.translatesAutoresizingMaskIntoConstraints = false

        let bottomPin = mainStack.bottomAnchor.constraint(equalTo: bottomAnchor)
        bottomPin.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: topAnchor),
            mainStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            mainStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomPin,

            imageView.topAnchor.constraint(equalTo: cardView.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),

            placeholderView.centerXAnchor.constraint(equalTo: cardView.centerXAnchor),
            placeholderView.centerYAnchor.constraint(equalTo: cardView.centerYAnchor),
            placeholderView.widthAnchor.constraint(equalToConstant: 32),
            placeholderView.heightAnchor.constraint(equalToConstant: 32),

            progressBar.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            progressBar.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            progressBar.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
            progressBar.heightAnchor.constraint(equalToConstant: 4),

            unwatchedDot.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 7),
            unwatchedDot.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -7),
            unwatchedDot.widthAnchor.constraint(equalToConstant: 11),
            unwatchedDot.heightAnchor.constraint(equalToConstant: 11),

            countPill.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 6),
            countPill.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -6),
            countPill.heightAnchor.constraint(equalToConstant: 20),
            countPill.widthAnchor.constraint(greaterThanOrEqualToConstant: 22),
            countLabel.leadingAnchor.constraint(equalTo: countPill.leadingAnchor, constant: 6),
            countLabel.trailingAnchor.constraint(equalTo: countPill.trailingAnchor, constant: -6),
            countLabel.centerYAnchor.constraint(equalTo: countPill.centerYAnchor),

            downloadChip.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 6),
            downloadChip.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -10),
            downloadChip.widthAnchor.constraint(equalToConstant: 22),
            downloadChip.heightAnchor.constraint(equalToConstant: 22),

            selectionMark.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 6),
            selectionMark.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -6),
            selectionMark.widthAnchor.constraint(equalToConstant: 28),
            selectionMark.heightAnchor.constraint(equalToConstant: 28),

            playChip.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -6),
            playChip.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -10),
            playChip.widthAnchor.constraint(equalToConstant: 28),
            playChip.heightAnchor.constraint(equalToConstant: 28),
        ])

        isAccessibilityElement = true
        accessibilityTraits = .button
        updateLineLimits()
    }

    private func configureChip(_ chip: UIVisualEffectView, symbol: String, pointSize: CGFloat, weight: UIImage.SymbolWeight) {
        chip.layer.cornerRadius = 11
        chip.layer.cornerCurve = .continuous
        chip.clipsToBounds = true
        let glyph = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)))
        glyph.tintColor = .white
        glyph.contentMode = .center
        glyph.translatesAutoresizingMaskIntoConstraints = false
        chip.contentView.addSubview(glyph)
        NSLayoutConstraint.activate([
            glyph.centerXAnchor.constraint(equalTo: chip.contentView.centerXAnchor),
            glyph.centerYAnchor.constraint(equalTo: chip.contentView.centerYAnchor),
        ])
    }

    private func configurePlayChip() {
        var config = Glass.glassButton {
            var fallback = UIButton.Configuration.filled()
            fallback.baseBackgroundColor = UIColor.black.withAlphaComponent(0.45)
            return fallback
        }
        config.image = UIImage(systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        config.baseForegroundColor = .white
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8)
        playChip.configuration = config
        playChip.accessibilityLabel = String(localized: "Play")
        playChip.isPointerInteractionEnabled = true
        playChip.addAction(UIAction { [weak self] _ in self?.onQuickPlay?() }, for: .primaryActionTriggered)
    }

    /// Titles wrap to a second line before they truncate, and the caption always reserves the room
    /// for it, so a rail or grid row never changes height as artwork and titles load.
    private func updateLineLimits() {
        titleLabel.numberOfLines = PosterCaption.titleLines(traitCollection)
        subtitleLabel.numberOfLines = PosterCaption.subtitleLines(traitCollection)
        captionHeightConstraint?.constant = PosterCaption.height(traitCollection)
    }

    private func apply() {
        guard let config = configuration as? PosterContentConfiguration else { return }
        onQuickPlay = config.onQuickPlay
        guard config != applied || config.isPressed != applied?.isPressed else { return }
        let before = applied
        applied = config
        if before?.montage != config.montage || config.selection != nil { MontageStage.shared.leave(self) }
        cardView.showsPress(config.isPressed)
        shapeCard(config.artworkAspect)

        showCaption(config.showsCaption)
        titleLabel.text = config.title
        subtitleLabel.text = config.subtitle
        subtitleLabel.isHidden = (config.subtitle ?? "").isEmpty

        let hasProgress = (config.progress ?? 0) > 0
        progressBar.isHidden = !hasProgress
        if let progress = config.progress, hasProgress { progressBar.progress = progress }

        let showsCount = (config.unwatchedCount ?? 0) > 0
        let pillText = showsCount ? config.unwatchedCount.map(String.init) : config.badgeText?.localizedUppercase
        countPill.isHidden = (pillText ?? "").isEmpty
        countLabel.text = pillText
        countPill.backgroundColor = config.badgeTint ?? Theme.Color.accent
        unwatchedDot.isHidden = !(config.isUnwatched && countPill.isHidden && !hasProgress)
        downloadChip.isHidden = !config.isDownloaded
        playChip.isHidden = !config.showPlayButton
        if (before?.quickActionSymbol ?? "play.fill") != config.quickActionSymbol {
            playChip.configuration?.image = UIImage(systemName: config.quickActionSymbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        }
        playChip.accessibilityLabel = config.quickActionLabel
        cardView.alpha = config.isDimmed ? 0.4 : 1
        titleLabel.alpha = config.isDimmed ? 0.65 : 1
        applySelection(config.selection)

        accessibilityLabel = Self.spokenDescription(for: config)

        let newPath = config.posterURL?.absoluteString ?? config.posterPath
        guard newPath != currentPosterPath else { return }
        imageTask?.cancel()
        imageTask = nil
        currentPosterPath = newPath
        if config.posterURL == nil, let newPath, let ready = ImageLoader.shared.cachedImage(path: newPath, width: Self.artworkWidth) {
            placeholderView.isHidden = true
            imageView.image = ready
            return
        }
        imageView.image = nil
        placeholderView.isHidden = false
        placeholderView.image = UIImage(systemName: config.placeholderIcon)

        if let posterURL = config.posterURL {
            imageTask = Task { [weak self] in
                let image = await RemoteImageLoader.shared.image(at: posterURL)
                guard !Task.isCancelled, let self, let image else { return }
                self.show(image)
            }
            return
        }
        guard let posterPath = newPath else { return }
        imageTask = Task { [weak self] in
            let image = await ImageLoader.shared.loadImage(path: posterPath, width: Self.artworkWidth)
            guard !Task.isCancelled, let self, let image else { return }
            self.show(image)
        }
    }

    /// A picked title wears a filled check and an accent rim; one not picked an empty ring, so the whole grid reads as
    /// choosable. The corner badges step aside for the mark.
    private func applySelection(_ selection: Bool?) {
        selectionMark.isHidden = selection == nil
        cardView.layer.borderWidth = selection == true ? 3 : 1
        cardView.layer.borderColor = (selection == true ? Theme.Color.accent : Theme.Color.artHairline).cgColor
        accessibilityTraits = selection == true ? [.button, .selected] : .button
        guard let selection else { return }
        unwatchedDot.isHidden = true
        countPill.isHidden = true
        playChip.isHidden = true
        selectionMark.image = UIImage(systemName: selection ? "checkmark.circle.fill" : "circle")
        selectionMark.tintColor = selection ? Theme.Color.accent : .white
    }

    /// Hides the caption for a dense grid, dropping its reserved height with it so the stack can collapse it.
    private func showCaption(_ shows: Bool) {
        guard captionStack.isHidden == shows else { return }
        captionHeightConstraint?.isActive = shows
        captionStack.isHidden = !shows
    }

    /// Gives the card `aspect`, keeping the constraint when the shape is unchanged; the artwork always fills the card.
    private func shapeCard(_ aspect: CGFloat) {
        if artworkAspectConstraint?.multiplier != aspect {
            artworkAspectConstraint?.isActive = false
            let constraint = cardView.heightAnchor.constraint(equalTo: cardView.widthAnchor, multiplier: aspect)
            constraint.priority = UILayoutPriority(999)
            constraint.isActive = true
            artworkAspectConstraint = constraint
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

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { MontageStage.shared.leave(self) }
    }

    #if DEBUG
    /// What the card is meant to show and whether it does yet, for the debug walk's `rush`.
    var debugArtwork: String? { currentPosterPath }
    var debugHasPicture: Bool { imageView.image != nil }
    #endif

    private static func spokenDescription(for config: PosterContentConfiguration) -> String {
        var parts = [config.title]
        if let subtitle = config.subtitle, !subtitle.isEmpty { parts.append(subtitle) }
        if let badge = config.badgeText, !badge.isEmpty { parts.append(badge) }
        if let count = config.unwatchedCount, count > 0 {
            parts.append(String(localized: "\(count) unwatched"))
        } else if config.isUnwatched {
            parts.append(String(localized: "unwatched"))
        }
        if let progress = config.progress, progress > 0 { parts.append(String(localized: "\(Int(progress * 100)) percent watched")) }
        if config.isDownloaded { parts.append(String(localized: "downloaded")) }
        return parts.joined(separator: ", ")
    }
}

extension PosterContentView: MontageCard {
    var montageSubject: MontageSubject? { applied?.selection == nil ? applied?.montage : nil }
    var montageCornerRadius: CGFloat { Theme.Radius.s }
    func layMontage(_ scenes: UIView) { lay(scenes, in: cardView, under: progressBar) }
}
