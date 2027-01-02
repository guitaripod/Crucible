import CrucibleCore
import CrucibleDesign
import UIKit

/// What the hero block shows: the focused item's eyebrow, title, facts, badges, synopsis and progress.
struct TVHeroInfo: Equatable, Sendable {
    enum TitleStyle: Sendable {
        case title2
        case title1
    }

    enum Accent: Sendable {
        case `default`
        case trakt
    }

    var eyebrow: String?
    var title: String
    var metaParts: [String]
    /// Scores drawn after the facts, each under its source's mark (`RatingLine`).
    var ratings: [DetailRating]
    var badges: [String]
    /// Puts the badges at the end of the facts instead of on a line of their own.
    var inlinesBadges = false
    /// The title's own lettering, drawn instead of its name once it has loaded.
    var logoPath: String?
    /// What the title is about, out of focus while the viewer has it blurred.
    var synopsis: CoverableText?
    var progress: Double?
    var titleStyle: TitleStyle
    var accent: Accent = .default
    var accessibilityText: String?

    /// `accessibilityText` is what VoiceOver reads for the whole block; when nil it is built from
    /// the visible fields (title, eyebrow, facts, badges, synopsis).
    init(
        eyebrow: String? = nil,
        title: String,
        metaParts: [String] = [],
        ratings: [DetailRating] = [],
        badges: [String] = [],
        synopsis: CoverableText? = nil,
        progress: Double? = nil,
        titleStyle: TitleStyle = .title2,
        accent: Accent = .default,
        accessibilityText: String? = nil
    ) {
        self.eyebrow = eyebrow
        self.title = title
        self.metaParts = metaParts
        self.ratings = ratings
        self.badges = badges
        self.synopsis = synopsis
        self.progress = progress
        self.titleStyle = titleStyle
        self.accent = accent
        self.accessibilityText = accessibilityText
    }

    var spokenText: String {
        if let accessibilityText, !accessibilityText.isEmpty { return accessibilityText }
        let facts = (metaParts.filter { !$0.isEmpty } + ratings.map(\.spoken)).joined(separator: ", ")
        let badgeText = badges.isEmpty ? nil : badges.joined(separator: ", ")
        let about = synopsis.map { $0.isCovered ? CoverCopy.spokenSynopsis : $0.text }
        return [title, eyebrow, facts, badgeText, about].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
    }

    var spokenProgress: String? {
        guard let progress, progress > 0, progress < 1 else { return nil }
        return String(localized: "\(Int((progress * 100).rounded())) percent watched")
    }
}

/// The text block over a backdrop (Home hero, movie, episode and show detail): eyebrow, title,
/// middle-dot meta line, badges, synopsis and an optional thin progress bar. Colours are semantic,
/// so it reads on the canvas-tinted scrim in both Dark and Light.
final class TVHeroInfoView: UIView {
    private let eyebrowLabel = UILabel()
    private let titleLabel = UILabel()
    private let logoView = UIImageView()
    private var logoSize: [NSLayoutConstraint] = []
    private var logoTask: Task<Void, Never>?
    private var logo: TitleLogoImage?
    private let metaLabel = UILabel()
    private let metaRow = UIStackView()
    private let badgeContainer = UIView()
    private let synopsisLabel = CoverableLabel()
    private let progressBar = ProgressBar()
    private let stack = UIStackView()
    private var badgeRow: UIStackView?
    private var currentInfo: TVHeroInfo?
    private var adaptedHeight: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        eyebrowLabel.font = Theme.Font.caption1
        eyebrowLabel.textColor = Theme.Color.accentText
        titleLabel.font = Theme.Font.title2
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = TVMetrics.Hero.titleLines
        metaLabel.font = Theme.Font.callout
        metaLabel.textColor = Theme.Color.labelSecondary
        metaLabel.numberOfLines = 1
        synopsisLabel.font = Theme.Font.body
        synopsisLabel.textColor = Theme.Color.labelSecondary
        synopsisLabel.numberOfLines = TVMetrics.Hero.synopsisLines
        progressBar.style = .onArt
        progressBar.heightAnchor.constraint(equalToConstant: Theme.Metric.progressBarThickness).isActive = true

        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = TVMetrics.Hero.blockSpacing
        metaRow.spacing = Theme.Space.m
        metaRow.alignment = .center
        metaRow.addArrangedSubview(metaLabel)
        metaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        logoView.contentMode = .scaleAspectFit
        logoView.isHidden = true
        logoSize = [logoView.widthAnchor.constraint(equalToConstant: 0), logoView.heightAnchor.constraint(equalToConstant: 0)]
        NSLayoutConstraint.activate(logoSize)
        [eyebrowLabel, logoView, titleLabel, metaRow, badgeContainer, synopsisLabel, progressBar].forEach(stack.addArrangedSubview)
        stack.setCustomSpacing(TVMetrics.Hero.blockSpacing + 6, after: titleLabel)
        stack.setCustomSpacing(TVMetrics.Hero.blockSpacing + 14, after: logoView)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        let width = stack.widthAnchor.constraint(equalToConstant: TVMetrics.Hero.textColumnWidth)
        width.priority = UILayoutPriority(900)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            width,
            progressBar.widthAnchor.constraint(equalToConstant: 420),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: TVHeroInfoView, _: UITraitCollection) in view.drawLogo() }
    }

    deinit { logoTask?.cancel() }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.height > 0, bounds.height != adaptedHeight else { return }
        adaptedHeight = bounds.height
        adaptLines()
    }

    /// Replaces the shown info; `animated` cross-dissolves the text (instant under Reduce Motion).
    func configure(_ info: TVHeroInfo?, animated: Bool = false) {
        guard info != currentInfo else { return }
        currentInfo = info
        let update = { self.apply(info) }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            update()
            return
        }
        UIView.transition(with: self, duration: TVMetrics.Duration.heroText, options: [.transitionCrossDissolve, .allowUserInteraction], animations: update)
    }

    private func apply(_ info: TVHeroInfo?) {
        isHidden = info == nil
        guard let info else { return }
        titleLabel.font = info.titleStyle == .title1 ? Theme.Font.title1 : Theme.Font.title2
        accessibilityLabel = info.spokenText
        accessibilityValue = info.spokenProgress
        eyebrowLabel.textColor = info.accent == .trakt ? TVColor.traktText : Theme.Color.accentText
        eyebrowLabel.text = info.eyebrow?.uppercased()
        eyebrowLabel.isHidden = (info.eyebrow ?? "").isEmpty
        titleLabel.text = info.title
        showLogo(at: info.logoPath)
        let meta = Self.metaLine(info, font: metaLabel.font, traits: traitCollection)
        metaLabel.attributedText = meta
        metaRow.isHidden = meta.length == 0 && !(info.inlinesBadges && !info.badges.isEmpty)
        synopsisLabel.show(info.synopsis)
        synopsisLabel.isHidden = info.synopsis == nil
        let showsProgress = (info.progress ?? 0) > 0 && (info.progress ?? 0) < 1
        progressBar.isHidden = !showsProgress
        if let progress = info.progress, showsProgress { progressBar.progress = progress }
        replaceBadges(info.badges, inline: info.inlinesBadges)
        adaptedHeight = 0
        setNeedsLayout()
    }

    /// The facts, then the scores under their sources' marks, on one middle-dot line. Scores the column has no room for are left out
    /// from the last, so the line does not end in a dot and an ellipsis.
    private static func metaLine(_ info: TVHeroInfo, font: UIFont, traits: UITraitCollection) -> NSAttributedString {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: Theme.Color.labelSecondary]
        let facts = info.metaParts.filter { !$0.isEmpty }.map { NSAttributedString(string: $0, attributes: attributes) }
        var scores = RatingLine.segments(info.ratings, font: font, color: Theme.Color.labelSecondary, traits: traits)
        var line = dotted(facts + scores, attributes: attributes)
        while !scores.isEmpty, line.size().width > TVMetrics.Hero.textColumnWidth {
            scores.removeLast()
            line = dotted(facts + scores, attributes: attributes)
        }
        return line
    }

    private static func dotted(_ segments: [NSAttributedString], attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let line = NSMutableAttributedString()
        for (index, segment) in segments.enumerated() {
            if index > 0 { line.append(NSAttributedString(string: "  ·  ", attributes: attributes)) }
            line.append(segment)
        }
        return line
    }

    /// The block has a fixed height, so a long title plus a long synopsis must give way rather than
    /// overflow into the shelf below: the synopsis loses lines first (3, 2, 1), then the title drops
    /// to one line, then the synopsis goes. Everything else keeps its size.
    private func adaptLines() {
        synopsisLabel.numberOfLines = TVMetrics.Hero.synopsisLines
        titleLabel.numberOfLines = TVMetrics.Hero.titleLines
        synopsisLabel.isHidden = currentInfo?.synopsis == nil
        while contentHeight() > bounds.height + 0.5 {
            if synopsisLabel.numberOfLines > 1 {
                synopsisLabel.numberOfLines -= 1
            } else if titleLabel.numberOfLines > 1 {
                titleLabel.numberOfLines -= 1
            } else if !synopsisLabel.isHidden {
                synopsisLabel.isHidden = true
            } else {
                break
            }
        }
    }

    private func contentHeight() -> CGFloat {
        let width = min(bounds.width, TVMetrics.Hero.textColumnWidth)
        let target = CGSize(width: width, height: UIView.layoutFittingCompressedSize.height)
        return stack.systemLayoutSizeFitting(target, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
    }

    /// Swaps the name for the logo once there is one to draw; the name stands until then, and for good where the server has none.
    private func showLogo(at path: String?) {
        logoTask?.cancel()
        logo = path.flatMap { ImageLoader.shared.cachedLogo(path: $0) }
        drawLogo()
        guard let path, logo == nil else { return }
        logoTask = Task { [weak self] in
            guard let logo = await ImageLoader.shared.loadLogo(path: path), !Task.isCancelled, let self, currentInfo?.logoPath == path else { return }
            self.logo = logo
            guard !UIAccessibility.isReduceMotionEnabled else { return drawLogo() }
            UIView.transition(with: self, duration: TVMetrics.Duration.heroText, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.drawLogo() }
        }
    }

    private func drawLogo() {
        logoView.isHidden = logo == nil
        titleLabel.isHidden = logo != nil
        guard let logo else { return }
        let size = logo.size(in: TVMetrics.Stage.logoBox)
        logoSize[0].constant = size.width
        logoSize[1].constant = size.height
        logoView.image = logo.image(onDark: traitCollection.userInterfaceStyle != .light)
        adaptedHeight = 0
        setNeedsLayout()
    }

    private func replaceBadges(_ badges: [String], inline: Bool) {
        badgeRow?.removeFromSuperview()
        badgeRow = nil
        badgeContainer.isHidden = badges.isEmpty || inline
        guard !badges.isEmpty else { return }
        let row = BadgeChipView.row(badges)
        guard !inline else {
            metaRow.addArrangedSubview(row)
            badgeRow = row
            return
        }
        row.translatesAutoresizingMaskIntoConstraints = false
        badgeContainer.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: badgeContainer.topAnchor),
            row.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor),
            row.bottomAnchor.constraint(equalTo: badgeContainer.bottomAnchor),
            row.trailingAnchor.constraint(lessThanOrEqualTo: badgeContainer.trailingAnchor),
        ])
        badgeRow = row
    }
}

/// Collection cell that hosts the hero block as section 0 of a screen. It never takes focus, so the
/// remote moves straight from the tab bar to the first shelf.
final class TVHeroCell: UICollectionViewCell {
    let infoView = TVHeroInfoView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()
        infoView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(infoView)
        NSLayoutConstraint.activate([
            infoView.topAnchor.constraint(equalTo: contentView.topAnchor),
            infoView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -TVMetrics.Hero.bottomClearance),
            infoView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            infoView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFocused: Bool { false }

    /// The hero is one stable item per screen; `configure` runs on every dequeue so the cell always
    /// shows the screen's current info, and the screen updates `infoView` directly as focus moves.
    static func registration(configure: @escaping @MainActor (TVHeroInfoView) -> Void) -> UICollectionView.CellRegistration<TVHeroCell, Int> {
        UICollectionView.CellRegistration<TVHeroCell, Int> { cell, _, _ in
            configure(cell.infoView)
        }
    }
}
