import CrucibleCore
import CrucibleDesign
import UIKit

/// What the player's Info tab shows. What moves while the title plays is read again every second while the tab is up.
@MainActor
struct TVPlayerInfo {
    var eyebrow: String?
    var title = ""
    var facts: [String] = []
    var ratings: [DetailRating] = []
    var badges: [String] = []
    var posterPath: String?
    var synopsis: CoverableText?
    var about: [StreamInfoLine] = []
    var stream: [StreamInfoLine] = []
    var library: [StreamInfoLine] = []
}

/// How far the title is: "44 min left", "Ends at 9:41 PM", and the part of it that is over.
struct TVPlayerInfoClock: Equatable {
    var left: String?
    var endsAt: String?
    var progress: Double = 0
}

/// A button of the Info tab.
struct TVPlayerInfoAction {
    let title: String
    let symbol: String
    let identifier: String
    let handler: @MainActor () -> Void
}

/// The player's Info tab under the scrubber, in place of the system's own. The system gives every tab the same height and no more,
/// so it is two rows that the focus moves between: the title with its poster, scores, synopsis and buttons, and under it, its
/// headings already in view, everything there is to know: what it is, how its stream reaches the screen, what the player does with
/// it this second, and what the viewer's library says about it.
final class TVPlayerInfoPanel: UIViewController {
    private static let width = TVMetrics.gridWidth
    /// Taller than the system allows, so the tab gets all there is.
    private static let asked: CGFloat = 900
    /// How much of the second row stands under the first, and how far the rows reach past the tab towards the screen's edges.
    private static let peek: CGFloat = 44
    private static let bleed = UIEdgeInsets(top: 0, left: 40, bottom: 50, right: 40)
    private static let gap = Theme.Space.s

    /// The lines that change while the title plays.
    var liveLines: () -> [StreamInfoLine] = { [] }
    var clock: () -> TVPlayerInfoClock = { TVPlayerInfoClock() }
    /// Shows a synopsis the viewer has blurred.
    var onUncover: () -> Void = {}

    private var info = TVPlayerInfo()
    private let scroll = UIScrollView()
    private let headline = TVPlayerHeadline()
    private let about = TVFactTile(heading: TitleInfo.aboutHeading)
    private let stream = TVFactTile(heading: String(localized: "This Title", comment: "Stream Info heading: how the server sends the title"))
    private let live = TVFactTile(heading: String(localized: "Player", comment: "Stream Info heading: what the player does with the picture and sound now"), labelShare: 0.5)
    private let library = TVFactTile(heading: TitleInfo.libraryHeading, labelShare: 0.46)
    private lazy var tiles = UIStackView(arrangedSubviews: [about, stream, live, library])
    private var ticker: Task<Void, Never>?

    init() {
        super.init(nibName: nil, bundle: nil)
        title = TitleInfo.title
        preferredContentSize = CGSize(width: Self.width, height: Self.asked)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [headline] }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.accessibilityIdentifier = "player.info"
        scroll.isScrollEnabled = false
        scroll.contentInsetAdjustmentBehavior = .never
        tiles.spacing = Self.gap
        tiles.alignment = .fill
        headline.onMore = { [weak self] in self?.readSynopsis() }
        for child in [scroll, headline, tiles] { child.translatesAutoresizingMaskIntoConstraints = false }
        view.addSubview(scroll)
        scroll.addSubview(headline)
        scroll.addSubview(tiles)
        let content = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: -Self.bleed.left),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: Self.bleed.right),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: Self.bleed.bottom),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            headline.topAnchor.constraint(equalTo: content.topAnchor),
            headline.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.bleed.left),
            headline.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Self.bleed.right),
            headline.heightAnchor.constraint(equalTo: view.heightAnchor, constant: -Self.peek),
            tiles.topAnchor.constraint(equalTo: headline.bottomAnchor, constant: Self.gap),
            tiles.leadingAnchor.constraint(equalTo: headline.leadingAnchor),
            tiles.trailingAnchor.constraint(equalTo: headline.trailingAnchor),
            tiles.heightAnchor.constraint(greaterThanOrEqualTo: view.heightAnchor, constant: -Self.gap),
            tiles.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -Self.bleed.bottom),
            stream.widthAnchor.constraint(equalTo: about.widthAnchor, multiplier: 1.2),
            live.widthAnchor.constraint(equalTo: about.widthAnchor),
            library.widthAnchor.constraint(equalTo: about.widthAnchor),
        ])
        draw()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        scroll.contentOffset = .zero
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                self?.tick()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        ticker?.cancel()
        ticker = nil
    }

    /// Brings the row the focus is in whole into view, rather than only as much of it as the focus needs.
    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        guard let next = context.nextFocusedView, next.isDescendant(of: scroll) else { return }
        let furthest = max(0, scroll.contentSize.height - scroll.bounds.height)
        let target = next.isDescendant(of: tiles) ? min(tiles.frame.minY - Self.gap, furthest) : 0
        guard abs(scroll.contentOffset.y - target) > 0.5 else { return }
        coordinator.addCoordinatedAnimations { self.scroll.contentOffset.y = target }
    }

    func show(_ info: TVPlayerInfo, actions: [TVPlayerInfoAction]) {
        self.info = info
        headline.show(actions)
        draw()
    }

    private func draw() {
        headline.show(info)
        about.show(info.about)
        stream.show(info.stream)
        library.show(info.library)
        tick()
    }

    private func tick() {
        live.show(liveLines())
        headline.show(clock())
    }

    /// The whole synopsis over the picture, or the synopsis itself while it is blurred.
    private func readSynopsis() {
        guard let synopsis = info.synopsis else { return }
        guard !synopsis.isCovered else { return onUncover() }
        present(TVSynopsisViewController(title: info.title, text: synopsis.text), animated: TVMotion.animationsEnabled)
    }
}

/// The first row of the Info tab: the poster, what the title is and is about with the buttons under it, and how far it is.
private final class TVPlayerHeadline: UIView {
    private static let margin: CGFloat = 28
    private static let corner: CGFloat = 44
    private static let sideWidth: CGFloat = 360
    private static let synopsisLines = 3

    var onMore: () -> Void = {}

    private let poster = TVArtworkView(kind: .poster, nominalSize: CGSize(width: 216, height: 324), shape: .rounded, placeholderSymbol: "film")
    private let eyebrow = UILabel()
    private let name = UILabel()
    private let facts = UILabel()
    private let synopsis = TVSynopsisSurface(lines: TVPlayerHeadline.synopsisLines)
    private let synopsisSlot = UIView()
    private let buttons = UIStackView()
    private let left = UILabel()
    private let end = UILabel()
    private let progress = ProgressBar()
    private let badges = TVBadgeFlow()
    private lazy var words = UIStackView(arrangedSubviews: [eyebrow, name, facts, synopsisSlot, UIView(), buttons])
    private var actionIdentifiers: [String] = []
    private var titles: [String] = []
    private var fittedWidth: CGFloat = 0
    private var guides: [UIFocusGuide] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        build()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { buttons.arrangedSubviews }

    func show(_ info: TVPlayerInfo) {
        eyebrow.text = info.eyebrow?.uppercased(with: Formatters.interfaceLocale)
        eyebrow.isHidden = (info.eyebrow ?? "").isEmpty
        name.text = info.title
        facts.attributedText = Self.line(info, font: facts.font, traits: traitCollection)
        facts.isHidden = facts.attributedText?.length == 0
        synopsis.show(info.synopsis)
        synopsisSlot.isHidden = info.synopsis == nil
        badges.show(info.badges)
        badges.isHidden = info.badges.isEmpty
        poster.setArtwork(path: info.posterPath, placeholderSymbol: "film")
    }

    func show(_ clock: TVPlayerInfoClock) {
        left.text = clock.left
        left.isHidden = clock.left == nil
        end.text = clock.endsAt
        end.isHidden = clock.endsAt == nil
        progress.progress = clock.progress
        progress.isHidden = clock.progress <= 0
    }

    /// Puts up the buttons, leaving the ones there alone when they are the same, so the focus stays where it is.
    func show(_ actions: [TVPlayerInfoAction]) {
        let identifiers = actions.map(\.identifier)
        guard identifiers != actionIdentifiers else { return }
        actionIdentifiers = identifiers
        buttons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for action in actions {
            let button = TVButton.make(.chip(selected: false), title: action.title, symbol: action.symbol, action: action.handler)
            button.accessibilityIdentifier = action.identifier
            buttons.addArrangedSubview(button)
        }
        titles = actions.map(\.title)
        fittedWidth = 0
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        fitButtons()
    }

    /// Takes the words off the last buttons, leaving their symbols, until the row fits: the largest text in a long language is wider
    /// than the place it has.
    private func fitButtons() {
        let room = words.bounds.width
        guard room > 0, room != fittedWidth else { return }
        fittedWidth = room
        let row = buttons.arrangedSubviews.compactMap { $0 as? UIButton }
        for (button, title) in zip(row, titles) { button.configuration?.title = title }
        for button in row.reversed() where Self.width(of: row, spacing: buttons.spacing) > room {
            button.configuration?.title = nil
        }
    }

    private static func width(of row: [UIButton], spacing: CGFloat) -> CGFloat {
        row.reduce(CGFloat(row.count - 1) * spacing) { $0 + $1.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width }
    }

    /// The facts, then the scores under their sources' marks.
    private static func line(_ info: TVPlayerInfo, font: UIFont, traits: UITraitCollection) -> NSAttributedString {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: Theme.Color.labelSecondary]
        let parts = info.facts.map { NSAttributedString(string: $0, attributes: attributes) }
            + RatingLine.segments(info.ratings, font: font, color: Theme.Color.label, traits: traits)
        let line = NSMutableAttributedString()
        for (index, part) in parts.enumerated() {
            if index > 0 { line.append(NSAttributedString(string: "  ·  ", attributes: attributes)) }
            line.append(part)
        }
        return line
    }

    private func build() {
        let plate = Glass.effectView(fallback: .dark)
        plate.layer.cornerRadius = Self.corner
        plate.layer.cornerCurve = .continuous
        plate.clipsToBounds = true
        poster.adjustsImageWhenAncestorFocused = false
        style()
        words.axis = .vertical
        words.alignment = .leading
        words.spacing = Theme.Space.xxs
        words.setCustomSpacing(Theme.Space.xs, after: facts)
        let side = UIStackView(arrangedSubviews: [left, end, progress, badges])
        side.axis = .vertical
        side.spacing = Theme.Space.xxs
        side.setCustomSpacing(Theme.Space.xs, after: end)
        side.setCustomSpacing(Theme.Space.s, after: progress)
        synopsis.translatesAutoresizingMaskIntoConstraints = false
        synopsisSlot.addSubview(synopsis)
        for child in [plate, poster, words, side] {
            child.translatesAutoresizingMaskIntoConstraints = false
            addSubview(child)
        }
        NSLayoutConstraint.activate([
            plate.topAnchor.constraint(equalTo: topAnchor),
            plate.bottomAnchor.constraint(equalTo: bottomAnchor),
            plate.leadingAnchor.constraint(equalTo: leadingAnchor),
            plate.trailingAnchor.constraint(equalTo: trailingAnchor),
            poster.topAnchor.constraint(equalTo: topAnchor, constant: Self.margin),
            poster.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.margin),
            poster.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.margin),
            poster.widthAnchor.constraint(equalTo: poster.heightAnchor, multiplier: 2 / 3),
            words.topAnchor.constraint(equalTo: poster.topAnchor),
            words.bottomAnchor.constraint(equalTo: poster.bottomAnchor),
            words.leadingAnchor.constraint(equalTo: poster.trailingAnchor, constant: Theme.Space.m),
            words.trailingAnchor.constraint(equalTo: side.leadingAnchor, constant: -Theme.Space.l),
            synopsis.topAnchor.constraint(equalTo: synopsisSlot.topAnchor, constant: -TVSynopsisSurface.margin),
            synopsis.bottomAnchor.constraint(equalTo: synopsisSlot.bottomAnchor, constant: TVSynopsisSurface.margin),
            synopsis.leadingAnchor.constraint(equalTo: synopsisSlot.leadingAnchor, constant: -TVSynopsisSurface.margin),
            synopsis.trailingAnchor.constraint(equalTo: synopsisSlot.trailingAnchor, constant: TVSynopsisSurface.margin),
            side.topAnchor.constraint(equalTo: poster.topAnchor),
            side.bottomAnchor.constraint(lessThanOrEqualTo: poster.bottomAnchor),
            side.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.margin),
            side.widthAnchor.constraint(equalToConstant: Self.sideWidth),
            progress.heightAnchor.constraint(equalToConstant: Theme.Metric.progressBarThickness),
        ])
        guideFocus(over: poster)
        guideFocus(over: side)
    }

    private func style() {
        eyebrow.font = TVFont.eyebrow
        eyebrow.textColor = Theme.Color.accentText
        name.font = Theme.Font.title3
        name.textColor = Theme.Color.label
        name.adjustsFontSizeToFitWidth = true
        name.minimumScaleFactor = 0.6
        facts.font = TVFont.cardSubtitle
        facts.adjustsFontSizeToFitWidth = true
        facts.minimumScaleFactor = 0.8
        synopsis.addAction(UIAction { [weak self] _ in self?.onMore() }, for: .primaryActionTriggered)
        left.font = Theme.Font.title3
        left.textColor = Theme.Color.label
        left.adjustsFontSizeToFitWidth = true
        left.minimumScaleFactor = 0.6
        end.font = TVFont.cardSubtitle
        end.textColor = Theme.Color.accentText
        end.accessibilityIdentifier = "player.endsAt"
        buttons.spacing = Theme.Space.s
        buttons.alignment = .center
    }

    /// Leads a move up from the row below, or down from the tabs, to the buttons where none of them stands in the way.
    private func guideFocus(over view: UIView) {
        let guide = UIFocusGuide()
        guide.preferredFocusEnvironments = [self]
        addLayoutGuide(guide)
        guides.append(guide)
        NSLayoutConstraint.activate([
            guide.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            guide.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            guide.topAnchor.constraint(equalTo: topAnchor),
            guide.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
}

/// The synopsis, which a press opens in full, or shows while the viewer has it blurred. It takes the focus only when a press does
/// either, or for VoiceOver, which reads what has the focus.
private final class TVSynopsisSurface: TVFocusableSurface {
    /// How far the lit surface reaches past its words.
    static let margin: CGFloat = 12

    private let label = CoverableLabel()

    init(lines: Int) {
        super.init(cornerRadius: Theme.Radius.s)
        isBareAtRest = true
        growthLimit = 6
        accessibilityIdentifier = "player.info.synopsis"
        label.font = TVFont.cardSubtitle
        label.textColor = Theme.Color.label
        label.numberOfLines = lines
        label.lineBreakMode = .byTruncatingTail
        label.showsOneThing = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Self.margin),
            label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Self.margin),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.margin),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Self.margin),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFocused: Bool { label.isCovered || isCut || UIAccessibility.isVoiceOverRunning }

    func show(_ text: CoverableText?) {
        label.show(text)
        accessibilityLabel = label.isCovered ? CoverCopy.spokenSynopsis : text?.text
        accessibilityHint = label.isCovered ? CoverCopy.openHint : String(localized: "Shows the full synopsis")
    }

    /// Whether the text has more to say than the lines it was given.
    private var isCut: Bool {
        guard let text = label.text, !text.isEmpty, label.bounds.width > 0 else { return false }
        let whole = (text as NSString).boundingRect(
            with: CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: label.font as Any], context: nil
        ).height
        return whole > label.bounds.height + label.font.lineHeight / 2
    }
}

/// One card of the Info tab's second row: a heading over its facts. Nothing happens when it is pressed; it takes the focus so that
/// the row can be reached and read out.
private final class TVFactTile: TVFocusableSurface {
    private static let margin: CGFloat = 28

    private let facts: TVFactColumn
    private let name: String

    init(heading: String, labelShare: CGFloat = 0.4) {
        facts = TVFactColumn(heading: heading, labelShare: labelShare)
        name = heading
        super.init(cornerRadius: Theme.Radius.l)
        restingColor = UIColor.black.withAlphaComponent(0.5)
        accessibilityTraits = .staticText
        facts.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(facts)
        NSLayoutConstraint.activate([
            facts.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Self.margin),
            facts.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.margin),
            facts.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -Self.margin),
            facts.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -Self.margin),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ lines: [StreamInfoLine]) {
        facts.show(lines)
        alpha = lines.isEmpty ? 0 : 1
        accessibilityLabel = ([name] + lines.map { "\($0.label), \($0.value)" }).joined(separator: ". ")
    }
}

/// The format badges, as many to a row as fit.
private final class TVBadgeFlow: UIView {
    private var chips: [BadgeChipView] = []
    private var laidHeight: CGFloat = 0

    func show(_ texts: [String]) {
        chips.forEach { $0.removeFromSuperview() }
        chips = texts.map { BadgeChipView(text: $0) }
        chips.forEach(addSubview)
        setNeedsLayout()
    }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: laidHeight) }

    override func systemLayoutSizeFitting(
        _ targetSize: CGSize,
        withHorizontalFittingPriority horizontal: UILayoutPriority,
        verticalFittingPriority vertical: UILayoutPriority
    ) -> CGSize {
        CGSize(width: targetSize.width, height: place(within: targetSize.width))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let height = place(within: bounds.width)
        guard height != laidHeight else { return }
        laidHeight = height
        invalidateIntrinsicContentSize()
    }

    @discardableResult
    private func place(within width: CGFloat) -> CGFloat {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for chip in chips {
            let size = chip.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            if x > 0, x + size.width > width {
                x = 0
                y += row + Theme.Space.xs
                row = 0
            }
            chip.frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
            x += size.width + Theme.Space.xs
            row = max(row, size.height)
        }
        return y + row
    }
}

/// A heading over facts, the label of each beside its value.
private final class TVFactColumn: UIStackView {
    private let heading = UILabel()
    private var rows: [TVFactRow] = []

    private let labelShare: CGFloat

    /// `labelShare` is how much of the column the labels take, more where they are long and the values are numbers.
    init(heading text: String, labelShare: CGFloat = 0.4) {
        self.labelShare = labelShare
        super.init(frame: .zero)
        axis = .vertical
        spacing = Theme.Space.xxs
        heading.font = TVFont.eyebrow
        heading.textColor = Theme.Color.labelSecondary
        heading.text = text.uppercased(with: Formatters.interfaceLocale)
        heading.accessibilityTraits = .header
        addArrangedSubview(heading)
        setCustomSpacing(Theme.Space.xs, after: heading)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    /// Draws the lines in the rows already there, so a value that changes every second changes in place.
    func show(_ lines: [StreamInfoLine]) {
        while rows.count > lines.count { rows.removeLast().removeFromSuperview() }
        while rows.count < lines.count {
            let row = TVFactRow(labelShare: labelShare)
            rows.append(row)
            addArrangedSubview(row)
        }
        zip(rows, lines).forEach { $0.show($1) }
        alpha = lines.isEmpty ? 0 : 1
    }
}

private final class TVFactRow: UIStackView {
    private static var font: UIFont { Theme.Font.scaled(.caption2, 23, .regular, maximum: 26) }

    private let label = UILabel()
    private let value = UILabel()

    init(labelShare: CGFloat) {
        super.init(frame: .zero)
        spacing = Theme.Space.xs
        alignment = .firstBaseline
        label.textColor = Theme.Color.labelSecondary
        value.textColor = Theme.Color.label
        for text in [label, value] {
            text.font = Self.font
            text.numberOfLines = 2
            addArrangedSubview(text)
        }
        label.widthAnchor.constraint(equalTo: widthAnchor, multiplier: labelShare).isActive = true
        isAccessibilityElement = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    /// A long heading in a narrow card breaks between syllables instead of wherever the line ends.
    private static let hyphenated: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.hyphenationFactor = 1
        style.lineBreakMode = .byWordWrapping
        return style
    }()

    func show(_ line: StreamInfoLine) {
        label.attributedText = NSAttributedString(string: line.label, attributes: [.paragraphStyle: Self.hyphenated])
        value.text = line.value
        accessibilityLabel = "\(line.label), \(line.value)"
    }
}
