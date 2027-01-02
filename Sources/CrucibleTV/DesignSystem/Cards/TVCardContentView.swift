import CrucibleCore
import CrucibleDesign
import UIKit

struct TVCardConfiguration: UIContentConfiguration, Hashable {
    var item: TVCardItem
    var style: TVCardStyle

    func makeContentView() -> UIView & UIContentView {
        TVCardContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> TVCardConfiguration {
        self
    }
}

/// The one card implementation. Artwork on top carries the system focus treatment; the caption sits
/// below and is pinned to the artwork's focused frame, so it slides down with the enlarged picture
/// instead of being covered by it.
final class TVCardContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private var style: TVCardStyle
    private let artwork: TVArtworkView
    private let eyebrowLabel = UILabel()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private var noteLabel: CoverableLabel?
    private let progressBar = ProgressBar()
    private let artCaptionLabel = UILabel()
    private let scrim = TVGradientView.bottomScrim()
    private let unwatchedDot = UIView()
    private let watchedBadge = UIImageView()
    private let badgeLabel = TVBadgeLabel()
    private let ratingLabel = TVBadgeLabel()
    private let rankLabel = UILabel()
    private var applied: TVCardItem?
    /// Whether the focus is on the card's cell, which its montage plays under.
    private var isUnderFocus = false
    private var badgeLeading: NSLayoutConstraint!
    private var badgeTrailing: NSLayoutConstraint!

    init(configuration: TVCardConfiguration) {
        self.configuration = configuration
        style = configuration.style
        artwork = TVArtworkView(
            kind: configuration.style.kind,
            nominalSize: configuration.style.artworkSize,
            shape: configuration.style.shape,
            placeholderSymbol: configuration.item.placeholderSymbol
        )
        super.init(frame: .zero)
        buildHierarchy()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// The hierarchy is built for one style, so a card given another shape gets a new content view.
    func supports(_ configuration: UIContentConfiguration) -> Bool {
        (configuration as? TVCardConfiguration)?.style == style
    }

    /// The focus came to the card's cell or left it.
    func focusChanged(_ isFocused: Bool) {
        isUnderFocus = isFocused
        if isFocused { MontageStage.shared.rest(on: self) } else { MontageStage.shared.leave(self) }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { MontageStage.shared.leave(self) }
    }

    private func buildHierarchy() {
        artwork.translatesAutoresizingMaskIntoConstraints = false
        addSubview(artwork)
        buildDecorations()

        let captionStack = UIStackView(arrangedSubviews: [eyebrowLabel, titleLabel, subtitleLabel])
        captionStack.axis = .vertical
        captionStack.spacing = TVMetrics.Card.captionLabelSpacing
        captionStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(captionStack)

        if style.noteLines > 0 { captionStack.addArrangedSubview(makeNoteLabel()) }
        eyebrowLabel.font = TVFont.eyebrow
        eyebrowLabel.textColor = Theme.Color.accentText
        eyebrowLabel.isHidden = !style.showsEyebrow
        titleLabel.font = TVFont.cardTitle
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = style.titleLines
        subtitleLabel.font = TVFont.cardSubtitle
        subtitleLabel.textColor = Theme.Color.labelSecondary
        let alignment: NSTextAlignment = style.centersCaption ? .center : .natural
        [eyebrowLabel, titleLabel, subtitleLabel].forEach {
            $0.textAlignment = alignment
            $0.adjustsFontForContentSizeCategory = false
            $0.lineBreakMode = .byTruncatingTail
        }

        var constraints = [
            artwork.topAnchor.constraint(equalTo: topAnchor),
            artwork.widthAnchor.constraint(equalToConstant: style.artworkSize.width),
            artwork.heightAnchor.constraint(equalToConstant: style.artworkSize.height),
            artwork.centerXAnchor.constraint(equalTo: centerXAnchor),
            captionStack.topAnchor.constraint(equalTo: artwork.focusedFrameGuide.bottomAnchor, constant: TVMetrics.Card.captionSpacing),
            captionStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            captionStack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ]
        if style.shape == .rounded {
            constraints.append(artwork.leadingAnchor.constraint(equalTo: leadingAnchor))
        }
        NSLayoutConstraint.activate(constraints)
    }

    private func makeNoteLabel() -> UILabel {
        let label = CoverableLabel()
        label.font = TVFont.cardSubtitle
        label.textColor = Theme.Color.labelSecondary
        label.numberOfLines = style.noteLines
        label.textAlignment = style.centersCaption ? .center : .natural
        noteLabel = label
        return label
    }

    private func buildDecorations() {
        let overlay = artwork.overlayContentView
        let inset = TVMetrics.Card.badgeInset

        scrim.translatesAutoresizingMaskIntoConstraints = false
        scrim.isHidden = !style.scrimsArtwork
        overlay.addSubview(scrim)

        progressBar.style = .onArt
        progressBar.heightAnchor.constraint(equalToConstant: Theme.Metric.progressBarThickness).isActive = true
        artCaptionLabel.font = TVFont.artCaption
        artCaptionLabel.textColor = Theme.Color.onArt
        artCaptionLabel.adjustsFontForContentSizeCategory = false
        artCaptionLabel.lineBreakMode = .byTruncatingTail
        artCaptionLabel.layer.shadowColor = UIColor.black.cgColor
        artCaptionLabel.layer.shadowOpacity = 0.6
        artCaptionLabel.layer.shadowRadius = 4
        artCaptionLabel.layer.shadowOffset = .zero
        let footer = UIStackView(arrangedSubviews: [artCaptionLabel, progressBar])
        footer.axis = .vertical
        footer.spacing = TVMetrics.Card.artCaptionSpacing
        footer.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(footer)

        unwatchedDot.backgroundColor = Theme.Color.accent
        unwatchedDot.layer.cornerRadius = TVMetrics.Card.dotDiameter / 2
        unwatchedDot.layer.borderWidth = 3
        unwatchedDot.layer.borderColor = UIColor.black.withAlphaComponent(0.5).cgColor
        unwatchedDot.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(unwatchedDot)

        watchedBadge.image = UIImage(
            systemName: "checkmark",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: TVMetrics.Symbol.badge, weight: .heavy)
        )
        watchedBadge.tintColor = Theme.Color.onArt
        watchedBadge.contentMode = .center
        watchedBadge.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        watchedBadge.layer.cornerRadius = TVMetrics.Card.checkDiameter / 2
        watchedBadge.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(watchedBadge)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(badgeLabel)

        ratingLabel.tint = .neutral
        ratingLabel.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(ratingLabel)

        rankLabel.font = UIFont.systemFont(ofSize: 44, weight: .heavy).withSystemDesign(.rounded)
        rankLabel.textColor = .white
        rankLabel.layer.shadowColor = UIColor(hex: 0x6438D0).cgColor
        rankLabel.layer.shadowOpacity = 0.95
        rankLabel.layer.shadowRadius = 3
        rankLabel.layer.shadowOffset = .zero
        rankLabel.isAccessibilityElement = false
        rankLabel.translatesAutoresizingMaskIntoConstraints = false
        overlay.addSubview(rankLabel)

        badgeLeading = badgeLabel.leadingAnchor.constraint(equalTo: overlay.leadingAnchor, constant: inset)
        badgeTrailing = badgeLabel.trailingAnchor.constraint(equalTo: overlay.trailingAnchor, constant: -inset)

        NSLayoutConstraint.activate([
            scrim.leadingAnchor.constraint(equalTo: overlay.leadingAnchor),
            scrim.trailingAnchor.constraint(equalTo: overlay.trailingAnchor),
            scrim.bottomAnchor.constraint(equalTo: overlay.bottomAnchor),
            scrim.heightAnchor.constraint(equalTo: overlay.heightAnchor, multiplier: 0.4),

            footer.leadingAnchor.constraint(equalTo: overlay.leadingAnchor, constant: inset),
            footer.trailingAnchor.constraint(equalTo: overlay.trailingAnchor, constant: -inset),
            footer.bottomAnchor.constraint(equalTo: overlay.bottomAnchor, constant: -inset),

            unwatchedDot.topAnchor.constraint(equalTo: overlay.topAnchor, constant: inset),
            unwatchedDot.trailingAnchor.constraint(equalTo: overlay.trailingAnchor, constant: -inset),
            unwatchedDot.widthAnchor.constraint(equalToConstant: TVMetrics.Card.dotDiameter),
            unwatchedDot.heightAnchor.constraint(equalToConstant: TVMetrics.Card.dotDiameter),

            watchedBadge.trailingAnchor.constraint(equalTo: overlay.trailingAnchor, constant: -inset),
            watchedBadge.bottomAnchor.constraint(equalTo: overlay.bottomAnchor, constant: -inset),
            watchedBadge.widthAnchor.constraint(equalToConstant: TVMetrics.Card.checkDiameter),
            watchedBadge.heightAnchor.constraint(equalToConstant: TVMetrics.Card.checkDiameter),

            badgeLabel.topAnchor.constraint(equalTo: overlay.topAnchor, constant: inset),
            badgeLeading,
            badgeLabel.trailingAnchor.constraint(lessThanOrEqualTo: overlay.trailingAnchor, constant: -inset),

            ratingLabel.leadingAnchor.constraint(equalTo: overlay.leadingAnchor, constant: inset),
            ratingLabel.bottomAnchor.constraint(equalTo: overlay.bottomAnchor, constant: -inset),
            ratingLabel.trailingAnchor.constraint(lessThanOrEqualTo: overlay.trailingAnchor, constant: -inset),

            rankLabel.topAnchor.constraint(equalTo: overlay.topAnchor, constant: inset),
            rankLabel.leadingAnchor.constraint(equalTo: overlay.leadingAnchor, constant: inset),
            rankLabel.trailingAnchor.constraint(lessThanOrEqualTo: overlay.trailingAnchor, constant: -inset),
        ])
    }

    private func apply() {
        guard let configuration = configuration as? TVCardConfiguration else { return }
        let item = configuration.item
        defer { showArtwork(of: item) }
        guard item != applied else { return }
        let montageChanged = item.montage != applied?.montage
        applied = item
        if montageChanged { focusChanged(isUnderFocus) }
        eyebrowLabel.text = item.eyebrow?.uppercased()
        eyebrowLabel.isHidden = !style.showsEyebrow
        titleLabel.attributedText = .highlighting(item.title, query: item.highlight, font: TVFont.cardTitle, color: item.isCurrent ? Theme.Color.accentText : Theme.Color.label)
        subtitleLabel.attributedText = .highlighting(
            item.subtitle ?? "", query: item.highlight, font: TVFont.cardSubtitle, color: Theme.Color.labelSecondary
        )
        subtitleLabel.isHidden = (item.subtitle ?? "").isEmpty

        noteLabel?.show(item.note)
        noteLabel?.isHidden = item.note == nil

        let showsProgress = item.hasProgress
        progressBar.isHidden = !showsProgress
        artCaptionLabel.text = item.detail
        artCaptionLabel.isHidden = !style.scrimsArtwork || (item.detail ?? "").isEmpty
        if let progress = item.progress, showsProgress { progressBar.progress = progress }
        unwatchedDot.isHidden = !(item.isUnwatched && !showsProgress && !item.isWatched)
        watchedBadge.isHidden = !item.isWatched || showsProgress
        badgeLabel.text = item.badgeText
        badgeLabel.tint = item.badgeTint
        badgeLabel.isHidden = (item.badgeText ?? "").isEmpty
        let trailing = item.badgeTrailing || item.rankText != nil
        badgeLeading.isActive = !trailing
        badgeTrailing.isActive = trailing
        rankLabel.text = item.rankText
        rankLabel.isHidden = (item.rankText ?? "").isEmpty
        ratingLabel.show(item.rating)
        ratingLabel.isHidden = item.rating == nil
    }

    /// Asked even of a card that shows the same title again, since a picture that failed to load is tried once more.
    private func showArtwork(of item: TVCardItem) {
        if let url = item.artworkURL {
            artwork.setArtwork(url: url, placeholderSymbol: item.placeholderSymbol)
        } else {
            artwork.setArtwork(path: item.artworkPath, placeholderSymbol: item.placeholderSymbol)
        }
    }
}

extension TVCardContentView: MontageCard {
    var montageSubject: MontageSubject? { applied?.montage }
    var montageCornerRadius: CGFloat { TVMetrics.Card.cornerRadius }
    func layMontage(_ scenes: UIView) { lay(scenes, in: artwork.overlayContentView, under: scrim) }
}
