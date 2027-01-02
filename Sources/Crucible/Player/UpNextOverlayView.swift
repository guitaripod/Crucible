import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The ember Play Now (or Keep Watching) pill with a darker sweep over its trailing edge that tracks the countdown.
@MainActor
private final class CountdownPlayButton: UIButton {
    let sweep = UIView()
    var sweepFraction: CGFloat = 0 {
        didSet { setNeedsLayout() }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true
        sweep.backgroundColor = UIColor.black.withAlphaComponent(0.14)
        sweep.isUserInteractionEnabled = false
        addSubview(sweep)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width * sweepFraction
        sweep.frame = CGRect(x: bounds.width - width, y: 0, width: width, height: bounds.height)
        bringSubviewToFront(sweep)
    }
}

@MainActor
final class UpNextOverlayView: UIView {
    struct Content {
        let seasonNumber: Int?
        let episodeNumber: Int?
        let episodeTitle: String
        let thumbPath: String?
        let autoplays: Bool
        let asksStillWatching: Bool
        let hasCredits: Bool
    }

    private static let cardWidth: CGFloat = 372
    private static let cornerRadius: CGFloat = 30
    private static let padding: CGFloat = 16
    private static let buttonHeight: CGFloat = 48
    private static let maxSweepFraction: CGFloat = 0.42
    private static let cardWidthPriority = UILayoutPriority(999)

    private let content: Content
    private let countdownLabel = UILabel()
    private let thumbView = UIImageView()
    private let placeholderIcon = UIImageView()
    private let playButton = CountdownPlayButton()
    private var leaveButton: UIButton?
    private let countdownSeconds: Int
    private let onPlayNext: (_ byViewer: Bool) -> Void
    private let onRate: (() -> Void)?
    private let onLeave: (_ endsPlayback: Bool) -> Void
    private var hasEnded = false
    private var countdownTask: Task<Void, Never>?
    private var thumbTask: Task<Void, Never>?
    private var didFinish = false
    private var isHeld = false
    private var remaining: Int
    private var landscapeConstraints: [NSLayoutConstraint] = []
    private var portraitConstraints: [NSLayoutConstraint] = []
    private var isLandscapeLayout: Bool?
    private let buttons = UIStackView()
    private var buttonRatio: NSLayoutConstraint?

    init(
        content: Content,
        countdownSeconds: Int,
        onPlayNext: @escaping (_ byViewer: Bool) -> Void,
        onRate: (() -> Void)? = nil,
        onLeave: @escaping (_ endsPlayback: Bool) -> Void
    ) {
        self.content = content
        self.countdownSeconds = countdownSeconds
        self.remaining = countdownSeconds
        self.onPlayNext = onPlayNext
        self.onRate = onRate
        self.onLeave = onLeave
        super.init(frame: .zero)
        build()
        updateSecondaryText()
        updateLeaveButton()
        loadThumb()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        countdownTask?.cancel()
        thumbTask?.cancel()
    }

    /// Stops the countdown and takes the card off screen without choosing either action.
    func dismiss() {
        countdownTask?.cancel()
        countdownTask = nil
        removeFromSuperview()
    }

    /// The item ended while the card was already up: its second button now closes the player instead of
    /// letting credits that no longer play continue.
    func markPlaybackEnded() {
        hasEnded = true
        updateLeaveButton()
    }

    /// Holds the countdown while the sleep timer has paused playback or will stop it at the end of this item, leaving the card
    /// waiting for the viewer: the next episode must not start under someone asleep. Letting go starts the countdown again from
    /// the top.
    func setCountdownHeld(_ held: Bool) {
        guard held != isHeld, !didFinish else { return }
        isHeld = held
        countdownTask?.cancel()
        countdownTask = nil
        remaining = countdownSeconds
        updateSecondaryText()
        playButton.sweep.isHidden = !isCounting
        playButton.sweepFraction = Self.maxSweepFraction
        if isCounting { begin() }
    }

    /// Whether the second button ends playback: the item has ended or there were no credits to watch.
    private var endsPlayback: Bool { hasEnded || !content.hasCredits }

    /// Whether the card counts down and plays on its own: autoplay is on, nobody needs asking first and no sleep timer has
    /// stopped playback.
    private var isCounting: Bool { content.autoplays && !content.asksStillWatching && !isHeld }

    /// The episode as VoiceOver hears it when the card asks "Still watching?".
    private var questionText: String {
        UpNextText.stillWatchingAnnouncement(
            code: Formatters.episodeCode(content.seasonNumber, content.episodeNumber),
            title: content.episodeTitle
        )
    }

    /// Starts the countdown, or, when the card asks "Still watching?", tells VoiceOver the question and
    /// waits for an answer instead of counting.
    func begin() {
        if content.asksStillWatching {
            UIAccessibility.post(notification: .announcement, argument: questionText)
        }
        guard isCounting, countdownTask == nil else { return }
        countdownTask = Task { [weak self] in
            guard let self else { return }
            while self.remaining > 0 {
                self.updateSecondaryText()
                self.updateSweep(animatedTo: self.remaining - 1)
                do {
                    try await Task.sleep(for: .seconds(1))
                } catch {
                    return
                }
                self.remaining -= 1
            }
            self.finish(play: true, byViewer: false)
        }
    }

    /// Anchors the card bottom-right in landscape and bottom-center in portrait, over the title and the time bar the system
    /// player draws there, following the host's shape as the device rotates.
    /// Pins the card above the deck when the player has one, so the card and the controls never sit on each other.
    func present(in host: UIView, above deck: UIView? = nil) {
        translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(self)
        let anchor = Self.anchor(deck, sharingTreeWith: host)
        let guide = host.safeAreaLayoutGuide
        let preferredWidth = widthAnchor.constraint(equalToConstant: Self.cardWidth)
        preferredWidth.priority = Self.cardWidthPriority
        landscapeConstraints = [
            trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -44),
            bottomAnchor.constraint(equalTo: anchor?.topAnchor ?? guide.bottomAnchor, constant: anchor == nil ? -44 : -16),
        ]
        portraitConstraints = [
            centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            bottomAnchor.constraint(equalTo: anchor?.topAnchor ?? guide.bottomAnchor, constant: anchor == nil ? -150 : -16),
        ]
        NSLayoutConstraint.activate([
            preferredWidth,
            leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: 16),
            trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -16),
        ])
        applyHostShape()
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        alpha = 0
        UIView.animate(withDuration: 0.25) { self.alpha = 1 }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        applyHostShape()
    }

    /// The deck only when it shares a view tree with the host: a phone without a fold makes a deck it never shows, and pinning the
    /// card to a view in no common tree raises and ends the app.
    private static func anchor(_ deck: UIView?, sharingTreeWith host: UIView) -> UIView? {
        var ancestor = deck?.superview
        while let view = ancestor {
            if host.isDescendant(of: view) { return deck }
            ancestor = view.superview
        }
        return nil
    }

    private func applyHostShape() {
        guard let host = superview, !landscapeConstraints.isEmpty else { return }
        let landscape = host.bounds.width > host.bounds.height
        guard landscape != isLandscapeLayout else { return }
        isLandscapeLayout = landscape
        NSLayoutConstraint.deactivate(landscape ? portraitConstraints : landscapeConstraints)
        NSLayoutConstraint.activate(landscape ? landscapeConstraints : portraitConstraints)
    }

    private func build() {
        let glass = Glass.effectView(fallback: .systemThinMaterialDark, interactive: false)
        glass.clipsToBounds = true
        glass.translatesAutoresizingMaskIntoConstraints = false
        if #available(iOS 26.0, tvOS 26.0, *) {
            glass.cornerConfiguration = .corners(radius: .fixed(Self.cornerRadius))
        } else {
            glass.layer.cornerRadius = Self.cornerRadius
            glass.layer.cornerCurve = .continuous
        }

        let header = UILabel()
        header.text = UpNextText.eyebrow(asksStillWatching: content.asksStillWatching)
        header.font = Theme.Font.caption2
        header.textColor = Theme.Color.accent
        header.adjustsFontForContentSizeCategory = true

        let titleLabel = UILabel()
        titleLabel.text = content.episodeTitle
        titleLabel.font = Theme.Font.headline
        titleLabel.textColor = Theme.Color.onArt
        titleLabel.numberOfLines = 2
        titleLabel.adjustsFontForContentSizeCategory = true

        countdownLabel.font = Theme.Font.footnote
        countdownLabel.textColor = Theme.Color.onArtSecondary
        countdownLabel.numberOfLines = 2
        countdownLabel.adjustsFontForContentSizeCategory = true
        countdownLabel.accessibilityTraits = .updatesFrequently

        let texts = UIStackView(arrangedSubviews: [header, titleLabel, countdownLabel])
        texts.axis = .vertical
        texts.spacing = 2
        texts.setCustomSpacing(4, after: header)

        let topRow = UIStackView(arrangedSubviews: [makeThumb(), texts])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 14

        let leaveButton = makeLeaveButton()
        configurePlayButton()
        buttons.addArrangedSubview(leaveButton)
        buttons.addArrangedSubview(playButton)
        buttons.spacing = 10
        buttonRatio = playButton.widthAnchor.constraint(equalTo: leaveButton.widthAnchor, multiplier: 1.3)
        placeButtons()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: UpNextOverlayView, _: UITraitCollection) in
            view.placeButtons()
        }

        let rateButton = makeRateButton()
        let stack = UIStackView(arrangedSubviews: [topRow, rateButton, buttons].compactMap { $0 })
        stack.axis = .vertical
        stack.spacing = 14
        if let rateButton { stack.setCustomSpacing(10, after: rateButton) }
        stack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(glass)
        glass.contentView.addSubview(stack)
        let pad = Self.padding
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.topAnchor.constraint(equalTo: glass.contentView.topAnchor, constant: pad),
            stack.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: pad),
            stack.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -pad),
            stack.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor, constant: -pad),
        ])

        accessibilityElements = [titleLabel, countdownLabel, rateButton, leaveButton, playButton].compactMap { $0 }
        titleLabel.accessibilityLabel = content.asksStillWatching ? questionText : String(localized: "Up next, \(content.episodeTitle)")
    }

    /// Side by side with Play Now a little wider, except at the largest text sizes, where the two stack so neither label has to wrap.
    private func placeButtons() {
        let stacked = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        buttons.axis = stacked ? .vertical : .horizontal
        buttonRatio?.isActive = !stacked
    }

    /// The 128 by 72 episode thumb with a hairline and a film placeholder until artwork arrives.
    private func makeThumb() -> UIView {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.backgroundColor = Theme.Color.surfaceHigh
        container.layer.cornerRadius = 12
        container.layer.cornerCurve = .continuous
        container.clipsToBounds = true
        container.layer.borderWidth = 1
        container.layer.borderColor = Theme.Color.artHairline.cgColor
        container.isAccessibilityElement = false

        placeholderIcon.image = UIImage(
            systemName: "film",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 22, weight: .regular)
        )
        placeholderIcon.tintColor = Theme.Color.onArtSecondary
        placeholderIcon.contentMode = .center
        placeholderIcon.translatesAutoresizingMaskIntoConstraints = false

        thumbView.contentMode = .scaleAspectFill
        thumbView.clipsToBounds = true
        thumbView.translatesAutoresizingMaskIntoConstraints = false

        container.addSubview(placeholderIcon)
        container.addSubview(thumbView)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: 128),
            container.heightAnchor.constraint(equalToConstant: 72),
            placeholderIcon.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            placeholderIcon.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            thumbView.topAnchor.constraint(equalTo: container.topAnchor),
            thumbView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            thumbView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            thumbView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        return container
    }

    private func loadThumb() {
        guard let path = content.thumbPath else { return }
        thumbTask = Task { [weak self] in
            let image = await ImageLoader.shared.loadBackdrop(path: path, width: 256)
            guard !Task.isCancelled, let self, let image else { return }
            self.thumbView.image = image
            self.placeholderIcon.isHidden = true
        }
    }

    /// The way to the rating and the comments of the episode ending, above the choice between it and the next one.
    private func makeRateButton() -> UIButton? {
        guard onRate != nil else { return nil }
        var config = Self.glassConfiguration()
        config.title = AfterwordCopy.open
        config.image = UIImage(systemName: AfterwordCopy.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        config.imagePadding = 8
        let button = UIButton(configuration: config)
        button.isPointerInteractionEnabled = true
        button.accessibilityIdentifier = "upNext.rate"
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.buttonHeight).isActive = true
        button.addAction(UIAction { [weak self] _ in self?.rate() }, for: .primaryActionTriggered)
        return button
    }

    private func rate() {
        guard !didFinish else { return }
        Haptics.light()
        onRate?()
    }

    private static func glassConfiguration() -> UIButton.Configuration {
        var config = Glass.glassButton {
            var fallback = UIButton.Configuration.filled()
            fallback.baseBackgroundColor = UIColor.white.withAlphaComponent(0.18)
            return fallback
        }
        config.baseForegroundColor = Theme.Color.onArt
        config.cornerStyle = .capsule
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.buttonLabel
            return outgoing
        }
        return config
    }

    private func makeLeaveButton() -> UIButton {
        let button = UIButton(configuration: Self.glassConfiguration())
        button.isPointerInteractionEnabled = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.buttonHeight).isActive = true
        button.addAction(UIAction { [weak self] _ in self?.finish(play: false, byViewer: true) }, for: .primaryActionTriggered)
        leaveButton = button
        return button
    }

    /// The second button lets the credits play on while they still are and closes the player once the item
    /// has ended, the same choice the Apple TV card offers.
    private func updateLeaveButton() {
        let keepsCreditsPlaying = !endsPlayback
        leaveButton?.configuration?.title = UpNextText.leaveTitle(keepsCreditsPlaying: keepsCreditsPlaying)
        leaveButton?.accessibilityLabel = UpNextText.leaveTitle(keepsCreditsPlaying: keepsCreditsPlaying)
        leaveButton?.accessibilityHint = UpNextText.leaveHint(keepsCreditsPlaying: keepsCreditsPlaying)
    }

    private func configurePlayButton() {
        var config = UIButton.Configuration.filled()
        config.title = UpNextText.playTitle(asksStillWatching: content.asksStillWatching)
        config.image = UIImage(
            systemName: "play.fill",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        )
        config.imagePadding = 8
        config.baseBackgroundColor = Theme.Color.accent
        config.baseForegroundColor = Theme.Color.onAccent
        config.cornerStyle = .capsule
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.buttonLabel
            return outgoing
        }
        playButton.configuration = config
        playButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.buttonHeight).isActive = true
        playButton.addAction(UIAction { [weak self] _ in
            Haptics.light()
            self?.finish(play: true, byViewer: true)
        }, for: .primaryActionTriggered)
        playButton.accessibilityLabel = UpNextText.playTitle(asksStillWatching: content.asksStillWatching)

        playButton.sweep.isHidden = !isCounting
        playButton.sweepFraction = Self.maxSweepFraction
    }

    private func episodeCode() -> String? {
        guard let season = content.seasonNumber, let episode = content.episodeNumber else { return nil }
        return String(localized: "S\(season) · E\(episode)", comment: "Season and episode code shown on the Up Next card, for example S2 · E5")
    }

    private func updateSecondaryText() {
        var parts = [String]()
        if let code = episodeCode() { parts.append(code) }
        parts.append(isCounting ? String(localized: "Playing in \(remaining) s", comment: "Up Next countdown, remaining seconds until the next episode plays") : UpNextText.nextWord(isEpisode: episodeCode() != nil))
        countdownLabel.text = parts.joined(separator: " · ")
    }

    /// The darker sweep covers the right of the Play Now pill and shrinks to nothing as the
    /// countdown reaches zero; it glides unless Reduce Motion is on.
    private func updateSweep(animatedTo secondsLeft: Int) {
        let fraction = Self.maxSweepFraction * CGFloat(max(secondsLeft, 0)) / CGFloat(max(countdownSeconds, 1))
        guard !UIAccessibility.isReduceMotionEnabled, window != nil else {
            playButton.sweepFraction = fraction
            return
        }
        UIView.animate(withDuration: 1, delay: 0, options: [.curveLinear, .beginFromCurrentState, .allowUserInteraction]) {
            self.playButton.sweepFraction = fraction
            self.playButton.layoutIfNeeded()
        }
    }

    private func finish(play: Bool, byViewer: Bool) {
        guard !didFinish else { return }
        didFinish = true
        countdownTask?.cancel()
        countdownTask = nil
        if play { onPlayNext(byViewer) } else { onLeave(endsPlayback) }
    }
}
