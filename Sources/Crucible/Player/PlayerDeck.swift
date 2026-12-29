import AVKit
import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// The player's control deck: the rows of controls the half of the screen under the video holds. On a window tall
/// enough to leave the picture room it is docked in its own region under the video, below the fold when the device is
/// held like a laptop; on a wide, short window it floats over the picture's foot. Every control is at least 44 pt, the
/// transport is sized for a thumb, and the second row is the person's own.
@MainActor
final class PlayerDeck: UIView {
    /// What the deck says about the item playing.
    struct Content {
        var title = ""
        var subtitle: String?
        /// The length of what plays, in seconds on the player's own clock.
        var duration: Double = 0
        /// Where that clock starts on the title's own timeline.
        var offset: Double = 0
        /// Where the chapters begin along the item, from 0 to 1.
        var chapters: [Double] = []
        /// Where the credits begin along the item, from 0 to 1.
        var credits: Double?
    }

    /// The skip the player offers, as the button says it.
    struct Skip: Equatable {
        let title: String
        let compactTitle: String
        let progress: Double
    }

    var onPlayPause: (() -> Void)?
    var onSkipBack: (() -> Void)?
    var onSkipForward: (() -> Void)?
    var onSeek: ((Double) -> Void)?
    var onScrubbing: ((Bool, Double?) -> Void)?
    var onClose: (() -> Void)?
    var onMinimize: (() -> Void)?
    var onSkipShown: (() -> Void)?
    /// What a long press on the skip offers (`SkipPillView.menuElements`).
    var skipMenuElements: (@MainActor () -> [UIMenuElement])? {
        get { skipPill.menuElements }
        set { skipPill.menuElements = newValue }
    }
    var onControl: ((PlayerDeckControl) -> Void)?
    var onVolume: ((Float) -> Void)?
    var onMute: (() -> Void)?
    var onMore: (() -> UIMenu)?
    var onMenu: ((PlayerDeckControl) -> UIMenu?)?

    private(set) var content = Content()
    private(set) var position: Double = 0
    private(set) var isPlaying = false
    private(set) var volume: Float = 1
    private(set) var isMuted = false
    private(set) var speed: Float = 1
    private(set) var isInPictureInPicture = false
    private(set) var skip: Skip?
    private(set) var controls: [PlayerDeckControl] = []
    /// Where the picture is in this view, so the deck keeps off it and puts the title over it.
    private(set) var videoFrame: CGRect = .zero

    private let titleScrim = UIView()
    private let titleStack = UIStackView()
    private let subtitleLabel = UILabel()
    private let titleLabel = UILabel()
    private let panel = Glass.effectView(fallback: .systemThinMaterialDark, interactive: false)
    private let scrubber = PlayerScrubber()
    private let transport = UIView()
    private let backButton = DeckButton(shape: .circle)
    private let playButton = DeckButton(shape: .circle)
    private let forwardButton = DeckButton(shape: .circle)
    private let skipPill = SkipPillView()
    private let chipsRow = UIStackView()
    private let volumePanel = DeckVolumePanel()
    private let closeButton = DeckButton(shape: .circle)
    private let minimizeButton = DeckButton(shape: .circle)
    private let moreButton = DeckButton(shape: .circle)
    private let airPlay = AVRoutePickerView()
    private let airPlayGlass = Glass.effectView(fallback: .systemThinMaterialDark, interactive: false)

    private var chips: [PlayerDeckControl: DeckChip] = [:]
    private var isScrubbing = false
    private var placement: Placement = .floating

    /// The height of the volume row, which is a slider rather than a chip: it is on the deck in
    /// every laptop pose, so turning the sound down never costs a tap or a way back.
    private static let volumeRowHeight: CGFloat = 44

    private struct Metrics {
        let play: CGFloat
        let side: CGFloat
        let chipHeight: CGFloat
        let gap: CGFloat

        static let docked = Metrics(play: 72, side: 56, chipHeight: 50, gap: 18)
        static let floating = Metrics(play: 60, side: 48, chipHeight: 44, gap: 10)
    }

    private enum Placement {
        case docked
        case floating
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Where the picture is on screen, which decides whether the deck sits under it or over its foot.
    func place(video frame: CGRect) {
        guard frame != videoFrame else { return }
        videoFrame = frame
        setNeedsLayout()
    }

    // MARK: - What the deck says

    func show(_ content: Content) {
        let relaid = content.duration != self.content.duration || content.chapters != self.content.chapters
            || content.credits != self.content.credits || content.title != self.content.title
            || content.subtitle != self.content.subtitle || content.offset != self.content.offset
        self.content = content
        titleLabel.text = content.title
        subtitleLabel.text = content.subtitle
        subtitleLabel.isHidden = content.subtitle?.isEmpty != false
        titleStack.isHidden = content.title.isEmpty
        titleScrim.isHidden = content.title.isEmpty
        scrubber.show(chapters: content.chapters, credits: content.credits)
        scrubber.show(playable: content.duration > 0)
        if relaid { setNeedsLayout() }
    }

    /// Where the playhead is on the player's clock, and whether it is running. A drag of the scrubber keeps the
    /// position to itself until it lets go.
    func show(position seconds: Double, playing: Bool) {
        position = seconds
        if isPlaying != playing {
            isPlaying = playing
            updatePlayButton()
        }
        guard !isScrubbing else { return }
        let length = Float(max(content.duration, 1))
        scrubber.slider.maximumValue = length
        scrubber.slider.value = Float(min(max(seconds, 0), Double(length)))
        scrubber.show(elapsed: seconds + content.offset, remaining: content.duration - seconds)
    }

    func show(skip newSkip: Skip?) {
        let wasShowing = skip != nil
        skip = newSkip
        skipPill.isHidden = newSkip == nil
        if let newSkip {
            skipPill.update(
                title: newSkip.title,
                compactTitle: newSkip.compactTitle,
                accessibilityTitle: newSkip.title,
                progress: newSkip.progress
            )
        }
        if wasShowing != (newSkip != nil) { setNeedsLayout() }
    }

    func show(volume level: Float, muted: Bool, speed rate: Float, pictureInPicture: Bool) {
        volume = level
        isMuted = muted
        speed = rate
        isInPictureInPicture = pictureInPicture
        volumePanel.show(level: level, muted: muted)
        chips[.speed]?.show(value: Self.speedLabel(rate))
        chips[.pictureInPicture]?.show(symbol: pictureInPicture ? "pip.exit" : "pip.enter")
    }

    /// The controls in the second row, in the order they are shown.
    func show(controls newControls: [PlayerDeckControl]) {
        guard newControls != controls else { return }
        controls = newControls
        for chip in chips.values { chip.removeFromSuperview() }
        chips.removeAll()
        for (index, control) in newControls.filter({ $0 != .volume }).enumerated() {
            let chip = DeckChip(control)
            chip.onTap = { [weak self] in self?.controlTapped(control) }
            if onMenu?(control) != nil {
                chip.menu = UIMenu(children: [
                    UIDeferredMenuElement.uncached { [weak self] completion in
                        completion(self?.onMenu?(control)?.children ?? [])
                    },
                ])
            }
            chips[control] = chip
            chipsRow.insertArrangedSubview(chip, at: index)
        }
        chips[.speed]?.show(value: Self.speedLabel(speed))
        showEyeComfort()
        setNeedsLayout()
    }

    /// Eye Comfort's chip fills its symbol while the light is on.
    func showEyeComfort() {
        guard let chip = chips[.eyeComfort] else { return }
        chip.show(symbol: EyeComfortCopy.symbol)
        chip.button.accessibilityValue = PreferenceSetting.eyeComfort.valueLabel
    }

    /// Gives the scrub preview the slider it reads, so it works on this scrubber rather than the system player's.
    var scrubberSlider: UISlider { scrubber.slider }

    /// Whether a Picture in Picture button can do anything here, which the simulator's system does not support.
    func show(pictureInPictureAvailable available: Bool) {
        guard !available else { return }
        show(controls: controls.filter { $0 != .pictureInPicture })
    }

    /// Whether the screen can hand the player to the bar, which it cannot do in a window that has none: the button for it is
    /// then not drawn at all rather than drawn and doing nothing.
    func show(minimize available: Bool) {
        minimizeButton.isHidden = !available
    }

    /// Whether the deck has a skip to offer, for the keyboard and the remote.
    var offersSkip: Bool { skip != nil }

    // MARK: - Building

    private func build() {
        backgroundColor = .clear
        accessibilityIdentifier = "player.deck"

        titleScrim.isUserInteractionEnabled = false
        titleScrim.isHidden = true
        titleScrim.clipsToBounds = true
        addSubview(titleScrim)

        subtitleLabel.font = Theme.Font.caption1
        subtitleLabel.textColor = Theme.Color.onArtSecondary
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.font = Theme.Font.title3
        titleLabel.textColor = Theme.Color.onArt
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        for label in [subtitleLabel, titleLabel] {
            label.layer.shadowColor = UIColor.black.cgColor
            label.layer.shadowOpacity = 0.45
            label.layer.shadowRadius = 5
            label.layer.shadowOffset = CGSize(width: 0, height: 1)
        }
        titleStack.axis = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 2
        titleStack.addArrangedSubview(subtitleLabel)
        titleStack.addArrangedSubview(titleLabel)
        titleStack.isHidden = true
        addSubview(titleStack)

        panel.isUserInteractionEnabled = false
        panel.isHidden = true
        panel.clipsToBounds = true
        if #available(iOS 26.0, *) {
            panel.cornerConfiguration = .corners(radius: .fixed(28))
        } else {
            panel.layer.cornerRadius = 28
            panel.layer.cornerCurve = .continuous
        }
        addSubview(panel)

        scrubber.slider.addAction(UIAction { [weak self] _ in self?.scrubbingBegan() }, for: .touchDown)
        scrubber.slider.addAction(UIAction { [weak self] _ in self?.sliderChanged() }, for: .valueChanged)
        for event in [UIControl.Event.touchUpInside, .touchUpOutside, .touchCancel] {
            scrubber.slider.addAction(UIAction { [weak self] _ in self?.scrubbingEnded() }, for: event)
        }
        addSubview(scrubber)

        backButton.label = String(localized: "Skip back", comment: "Accessibility label of the player's back button")
        backButton.identifier = "player.deck.back"
        backButton.onTap = { [weak self] in self?.onSkipBack?() }
        playButton.identifier = "player.deck.play"
        playButton.onTap = { [weak self] in self?.onPlayPause?() }
        forwardButton.label = String(localized: "Skip forward", comment: "Accessibility label of the player's forward button")
        forwardButton.identifier = "player.deck.forward"
        forwardButton.onTap = { [weak self] in self?.onSkipForward?() }
        transport.addSubview(backButton)
        transport.addSubview(playButton)
        transport.addSubview(forwardButton)
        addSubview(transport)

        skipPill.onTap = { [weak self] in self?.onSkipShown?() }
        skipPill.isHidden = true
        addSubview(skipPill)

        chipsRow.axis = .horizontal
        chipsRow.alignment = .fill
        chipsRow.distribution = .fillEqually
        chipsRow.spacing = 8
        addSubview(chipsRow)

        volumePanel.onVolume = { [weak self] level in self?.onVolume?(level) }
        volumePanel.onMute = { [weak self] in self?.onMute?() }
        volumePanel.isHidden = false
        addSubview(volumePanel)

        closeButton.label = String(localized: "Close Player", comment: "Accessibility label of the player's close button")
        closeButton.identifier = "player.deck.close"
        closeButton.hint = String(localized: "Stops playback", comment: "Hint of the player's close button")
        closeButton.show(symbol: "xmark")
        closeButton.onTap = { [weak self] in self?.onClose?() }
        addSubview(closeButton)

        minimizeButton.label = String(localized: "Minimize", comment: "Accessibility label of the player's minimize button")
        minimizeButton.identifier = "player.deck.minimize"
        minimizeButton.hint = String(localized: "Keeps playing in the mini player", comment: "Hint of the player's minimize button")
        minimizeButton.show(symbol: "chevron.down")
        minimizeButton.onTap = { [weak self] in self?.onMinimize?() }
        addSubview(minimizeButton)

        moreButton.label = String(localized: "More", comment: "Accessibility label of the player's own menu button")
        moreButton.identifier = "player.deck.more"
        moreButton.show(symbol: "ellipsis")
        moreButton.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                completion(self?.onMore?().children ?? [])
            },
        ])
        chipsRow.addArrangedSubview(moreButton)

        airPlay.prioritizesVideoDevices = true
        airPlay.tintColor = .white
        airPlay.accessibilityIdentifier = "player.deck.airplay"
        airPlay.translatesAutoresizingMaskIntoConstraints = false
        airPlayGlass.clipsToBounds = true
        if #available(iOS 26.0, *) {
            airPlayGlass.cornerConfiguration = .capsule()
        } else {
            airPlayGlass.layer.cornerRadius = 22
        }
        airPlayGlass.contentView.addSubview(airPlay)
        addSubview(airPlayGlass)
        NSLayoutConstraint.activate([
            airPlay.leadingAnchor.constraint(equalTo: airPlayGlass.contentView.leadingAnchor, constant: 11),
            airPlay.trailingAnchor.constraint(equalTo: airPlayGlass.contentView.trailingAnchor, constant: -11),
            airPlay.topAnchor.constraint(equalTo: airPlayGlass.contentView.topAnchor, constant: 11),
            airPlay.bottomAnchor.constraint(equalTo: airPlayGlass.contentView.bottomAnchor, constant: -11),
        ])

        updatePlayButton()
        refreshSkipIntervals()
        show(controls: Preferences.playerDeckControls)
    }

    private func updatePlayButton() {
        playButton.show(symbol: isPlaying ? "pause.fill" : "play.fill", prominent: true)
        playButton.label = isPlaying
            ? String(localized: "Pause", comment: "Accessibility label of the player's pause button")
            : String(localized: "Play", comment: "Accessibility label of the player's play button")
    }

    /// The skip distances are the player's, which Settings and the deck's own sheet both write, so the marks follow them.
    func refreshSkipIntervals() {
        let back = Preferences.skipBackSeconds
        let forward = Preferences.skipForwardSeconds
        backButton.show(symbol: "gobackward.\(back)")
        backButton.label = String(localized: "Back \(SkipRule.label(for: back))", comment: "Accessibility label of the player's back button, e.g. Back 10 Seconds")
        forwardButton.show(symbol: "goforward.\(forward)")
        forwardButton.label = String(localized: "Ahead \(SkipRule.label(for: forward))", comment: "Accessibility label of the player's forward button, e.g. Ahead 30 Seconds")
        setNeedsLayout()
    }

    // MARK: - The second row

    private func controlTapped(_ control: PlayerDeckControl) {
        onControl?(control)
    }

    // MARK: - The scrubber

    private func scrubbingBegan() {
        isScrubbing = true
        onScrubbing?(true, nil)
    }

    private func sliderChanged() {
        let seconds = Double(scrubber.slider.value)
        scrubber.show(elapsed: seconds + content.offset, remaining: content.duration - seconds)
        guard isScrubbing else { return }
        onScrubbing?(true, seconds + content.offset)
    }

    private func scrubbingEnded() {
        guard isScrubbing else { return }
        isScrubbing = false
        let seconds = Double(scrubber.slider.value)
        onScrubbing?(false, seconds + content.offset)
        onSeek?(seconds)
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if let superview, superview.subviews.last !== self { superview.bringSubviewToFront(self) }
        let safe = superview?.safeAreaInsets ?? safeAreaInsets
        let crease = FoldRegion.division(in: self).flatMap { FoldRegion.isHorizontal($0) ? $0 : nil }
        let usableBottom = bounds.height - max(safe.bottom, 0) - 12
        let dockedTop = max(videoFrame.maxY + 10, (crease.map { $0.maxY + 10 }) ?? 0)
        let contentWidth = min(bounds.width - 40, 620)
        let contentX = (bounds.width - contentWidth) / 2
        placement = usableBottom - dockedTop >= dockedHeight ? .docked : .floating
        let metrics = placement == .docked ? Metrics.docked : Metrics.floating
        layoutTopBar(safe: safe)
        layoutTitle(x: contentX, width: contentWidth, safe: safe)
        if placement == .docked {
            layoutDocked(from: dockedTop, to: usableBottom, x: contentX, width: contentWidth, metrics: metrics)
        } else {
            layoutFloating(x: contentX, width: contentWidth, bottom: usableBottom, metrics: metrics)
        }
        #if DEBUG
        if ProcessInfo.processInfo.environment["CRUCIBLE_DECK_LOG"] == "1" {
            MidgarLog.notice("DECKLAYOUT bounds=\(bounds) safe=\(safe) video=\(videoFrame) crease=\(String(describing: crease)) placement=\(placement)", category: .playback)
        }
        #endif
    }

    private var dockedHeight: CGFloat {
        PlayerScrubber.height + Metrics.docked.play + Self.volumeRowHeight + Metrics.docked.chipHeight
            + Metrics.docked.gap * 3 + 24
    }

    private func layoutTitle(x: CGFloat, width: CGFloat, safe: UIEdgeInsets) {
        guard !titleStack.isHidden else {
            titleScrim.isHidden = true
            return
        }
        let titleWidth = min(width, 520)
        let size = titleStack.systemLayoutSizeFitting(
            CGSize(width: titleWidth, height: 0),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        let y = max(safe.top + 60, videoFrame.minY + 16)
        titleStack.frame = CGRect(x: x, y: y, width: titleWidth, height: size.height)
        titleScrim.frame = CGRect(x: 0, y: 0, width: bounds.width, height: titleStack.frame.maxY + 28)
        titleScrim.isHidden = false
        applyScrim()
    }

    /// The soft dark band the title sits on, so it reads over a bright picture.
    private func applyScrim() {
        let gradient: CAGradientLayer
        if let existing = titleScrim.layer.sublayers?.first as? CAGradientLayer {
            gradient = existing
        } else {
            gradient = CAGradientLayer()
            titleScrim.layer.addSublayer(gradient)
        }
        let dark = UIColor.black.withAlphaComponent(0.6).cgColor
        let clear = UIColor.clear.cgColor
        gradient.frame = titleScrim.bounds
        gradient.colors = [dark, clear]
        gradient.locations = [0, 1]
    }

    /// The corner the thumb reaches first is the one that shrinks the player, as it is in every other player; the close that ends
    /// playback is the next one along, where a mis-reach costs nothing.
    private func layoutTopBar(safe: UIEdgeInsets) {
        let size: CGFloat = 44
        let top = max(safe.top, 0) + 8
        minimizeButton.frame = CGRect(x: 20, y: top, width: size, height: size)
        closeButton.frame = CGRect(x: 20 + size + 8, y: top, width: size, height: size)
        airPlayGlass.frame = CGRect(x: bounds.width - 20 - size, y: top, width: size, height: size)
    }

    private func layoutDocked(from top: CGFloat, to bottom: CGFloat, x: CGFloat, width: CGFloat, metrics: Metrics) {
        let scrub = PlayerScrubber.height
        let available = bottom - top - 12
        let spare = available - (scrub + metrics.play + Self.volumeRowHeight + metrics.chipHeight)
        let gap = min(max(spare / 3, metrics.gap), 84)
        let block = scrub + metrics.play + Self.volumeRowHeight + metrics.chipHeight + gap * 3
        let blockTop = top + max((available - block) / 2, 0)

        scrubber.frame = CGRect(x: x, y: blockTop, width: width, height: scrub)
        transport.frame = CGRect(x: x, y: scrubber.frame.maxY + gap, width: width, height: metrics.play)
        layoutTransport(x: x, width: width, metrics: metrics)
        volumePanel.frame = CGRect(
            x: x, y: transport.frame.maxY + gap, width: width, height: Self.volumeRowHeight)
        chipsRow.frame = CGRect(
            x: x, y: volumePanel.frame.maxY + gap, width: width, height: metrics.chipHeight)
        chipsRow.isHidden = false
        layoutChips(width: width)
        layoutSkip(x: x, width: width)
        panel.isHidden = true
    }

    private func layoutFloating(x: CGFloat, width: CGFloat, bottom: CGFloat, metrics: Metrics) {
        let showsChips = bounds.height >= 600
        let scrub = PlayerScrubber.height
        let height = 12 + scrub + metrics.gap + metrics.play + metrics.gap + Self.volumeRowHeight
            + (showsChips ? metrics.gap + metrics.chipHeight : 0) + 12
        let panelFrame = CGRect(x: x, y: bottom - height, width: width, height: height)
        panel.frame = panelFrame
        panel.isHidden = false
        let inner = panelFrame.insetBy(dx: 16, dy: 0)
        scrubber.frame = CGRect(x: inner.minX, y: panelFrame.minY + 12, width: inner.width, height: scrub)
        transport.frame = CGRect(x: inner.minX, y: scrubber.frame.maxY + metrics.gap, width: inner.width, height: metrics.play)
        layoutTransport(x: inner.minX, width: inner.width, metrics: metrics)
        volumePanel.frame = CGRect(
            x: inner.minX, y: transport.frame.maxY + metrics.gap, width: inner.width,
            height: Self.volumeRowHeight)
        chipsRow.isHidden = !showsChips
        if showsChips {
            chipsRow.frame = CGRect(
                x: inner.minX, y: volumePanel.frame.maxY + metrics.gap, width: inner.width,
                height: metrics.chipHeight)
            layoutChips(width: inner.width)
        }
        layoutSkip(x: inner.minX, width: inner.width, shows: showsChips)
    }

    /// The transport keeps its play button on the deck's centre line, the three buttons a thumb's width apart.
    private func layoutTransport(x: CGFloat, width: CGFloat, metrics: Metrics) {
        let trio = metrics.side * 2 + metrics.play + 28
        let centre = x + width / 2
        transport.frame = CGRect(x: centre - trio / 2, y: transport.frame.minY, width: trio, height: metrics.play)
        backButton.frame = CGRect(x: 0, y: (metrics.play - metrics.side) / 2, width: metrics.side, height: metrics.side)
        playButton.frame = CGRect(x: metrics.side + 14, y: 0, width: metrics.play, height: metrics.play)
        forwardButton.frame = CGRect(
            x: metrics.side + metrics.play + 28,
            y: (metrics.play - metrics.side) / 2,
            width: metrics.side,
            height: metrics.side
        )
    }

    /// The skip sits at the trailing edge of the transport row, shortening to its compact word when the row is narrow,
    /// so it never reaches the transport.
    private func layoutSkip(x: CGFloat, width: CGFloat, shows: Bool = true) {
        guard shows, skip != nil else {
            skipPill.isHidden = true
            return
        }
        skipPill.isHidden = false
        let leading = transport.frame.maxX + 14
        let room = max(x + width - leading, 0)
        skipPill.showsCompactTitle = room < 132
        let pillWidth = min(room, room < 132 ? 108 : 172)
        let height = min(SkipPillView.height, transport.frame.height + 8)
        skipPill.frame = CGRect(x: x + width - pillWidth, y: transport.frame.midY - height / 2, width: pillWidth, height: height)
    }

    /// Every chip gets the same slot, and they carry their names only when the narrowest slot holds the widest word:
    /// a row of controls never draws a word cut in half or a chip on top of its neighbour.
    private func layoutChips(width: CGFloat) {
        let spacing: CGFloat = 10
        chipsRow.spacing = spacing
        let count = CGFloat(max(chipsRow.arrangedSubviews.count, 1))
        let slot = (width - spacing * (count - 1)) / count
        let widest = chips.values.map(\.labelWidth).max() ?? 0
        let showsText = slot >= widest + Self.chipChrome + 14
        for chip in chips.values { chip.showsText = showsText }
    }

    /// What a chip spends beside its word: the symbol, the gap after it, and the capsule's insets.
    private static let chipChrome: CGFloat = 20 + 7 + 16

    // MARK: - The words on the chips

    private static func volumeSymbol(level: Float, muted: Bool) -> String {
        if muted || level <= 0.001 { return "speaker.slash.fill" }
        if level < 0.34 { return "speaker.wave.1.fill" }
        if level < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private static func speedLabel(_ rate: Float) -> String {
        let value = Double(rate)
        let text = value == value.rounded() ? String(format: "%.0f", value) : String(format: "%.2f", value)
            .replacingOccurrences(of: "0$", with: "")
        return "\(text)×"
    }
}

/// The volume control the volume chip opens: a mute button and a slider across the row.
@MainActor
private final class DeckVolumePanel: UIView {
    var onVolume: ((Float) -> Void)?
    var onMute: (() -> Void)?

    private let mute = DeckButton(shape: .circle)
    private let slider = UISlider()
    private let value = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        mute.show(symbol: "speaker.slash.fill")
        mute.label = String(localized: "Mute", comment: "Accessibility label of the player's mute button")
        mute.onTap = { [weak self] in self?.onMute?() }
        slider.minimumTrackTintColor = Theme.Color.accent
        slider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.26)
        slider.addAction(UIAction { [weak self] _ in self?.changed() }, for: .valueChanged)
        slider.accessibilityLabel = String(localized: "Volume", comment: "Accessibility label of the player's volume slider")
        value.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedDigitSystemFont(ofSize: 13, weight: .regular))
        value.adjustsFontForContentSizeCategory = true
        value.textColor = Theme.Color.onArtSecondary
        value.textAlignment = .right
        addSubview(mute)
        addSubview(slider)
        addSubview(value)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = min(bounds.height, 44)
        mute.frame = CGRect(x: 0, y: (bounds.height - side) / 2, width: side, height: side)
        value.frame = CGRect(x: bounds.width - 52, y: 0, width: 52, height: bounds.height)
        slider.frame = CGRect(
            x: mute.frame.maxX + 12,
            y: (bounds.height - 44) / 2,
            width: max(value.frame.minX - mute.frame.maxX - 24, 0),
            height: 44
        )
    }

    func show(level: Float, muted: Bool) {
        slider.value = level
        value.text = muted
            ? String(localized: "Muted", comment: "Volume as the player's volume control shows it")
            : "\(Int((level * 100).rounded()))%"
        mute.show(symbol: level <= 0.001 || muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
    }

    private func changed() {
        onVolume?(slider.value)
    }
}
