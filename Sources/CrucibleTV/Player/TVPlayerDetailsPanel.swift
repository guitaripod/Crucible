import CrucibleCore
import CrucibleDesign
import UIKit

/// What the player's Details tab shows. The live lines and the time it ends are read again every second while the tab is up.
@MainActor
struct TVPlayerDetails {
    var badges: [String] = []
    var summary: String?
    var about: [StreamInfoLine] = []
    var stream: [StreamInfoLine] = []
}

/// The player's Details tab under the scrubber, four columns side by side: the formats, the synopsis and when the title ends, then
/// what it is, how its stream reaches the screen, and what the player does with it this second. The system gives a tab little more
/// than 400 points, so the type is the smallest the television reads well and only a title with a great deal to say scrolls.
final class TVPlayerDetailsPanel: UIViewController {
    private static let width = TVMetrics.gridWidth
    private static let margin = Theme.Space.m
    private static let corner: CGFloat = 44
    private static let tallest: CGFloat = 760

    /// The lines that change while the title plays.
    var liveLines: () -> [StreamInfoLine] = { [] }
    /// "Ends at 9:41 PM", from where the playhead is now.
    var endsAt: () -> String? = { nil }

    private var details = TVPlayerDetails()
    private let scroll = TVPanelScrollView()
    private let badges = TVBadgeFlow()
    private let synopsis = UILabel()
    private let end = UILabel()
    private let about = TVFactColumn(heading: TitleInfo.aboutHeading)
    private let stream = TVFactColumn(heading: String(localized: "This Title", comment: "Stream Info heading: how the server sends the title"))
    private let live = TVFactColumn(heading: String(localized: "Player", comment: "Stream Info heading: what the player does with the picture and sound now"),
                                    labelShare: 0.48)
    private lazy var page = makePage()
    private var ticker: Task<Void, Never>?

    init() {
        super.init(nibName: nil, bundle: nil)
        title = TitleInfo.tab
        preferredContentSize = CGSize(width: Self.width, height: Self.tallest)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        scroll.panGestureRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        scroll.translatesAutoresizingMaskIntoConstraints = false
        page.translatesAutoresizingMaskIntoConstraints = false
        let plate = Glass.effectView(fallback: .dark)
        plate.translatesAutoresizingMaskIntoConstraints = false
        plate.layer.cornerRadius = Self.corner
        plate.layer.cornerCurve = .continuous
        plate.clipsToBounds = true
        scroll.layer.cornerRadius = Self.corner
        scroll.addSubview(page)
        view.addSubview(plate)
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            plate.topAnchor.constraint(equalTo: view.topAnchor),
            plate.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            plate.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            plate.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            page.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: Self.margin),
            page.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: Self.margin),
            page.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -Self.margin),
            page.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -Self.margin),
            page.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -2 * Self.margin),
        ])
        view.accessibilityIdentifier = "player.titleInfo"
        draw()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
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

    func show(_ details: TVPlayerDetails) {
        self.details = details
        draw()
    }

    private func draw() {
        badges.show(details.badges)
        badges.isHidden = details.badges.isEmpty
        synopsis.text = details.summary
        synopsis.isHidden = (details.summary ?? "").isEmpty
        about.show(details.about)
        stream.show(details.stream)
        tick()
        fitHeight()
    }

    private func tick() {
        live.show(liveLines())
        end.text = endsAt()
    }

    /// As tall as what it says needs, up to the height that leaves the picture in view; the rest scrolls.
    private func fitHeight() {
        let target = CGSize(width: Self.width - 2 * Self.margin, height: UIView.layoutFittingCompressedSize.height)
        let height = page.systemLayoutSizeFitting(target, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        preferredContentSize = CGSize(width: Self.width, height: min(ceil(height) + 2 * Self.margin, Self.tallest))
    }

    private func makePage() -> UIView {
        synopsis.font = TVFont.cardSubtitle
        synopsis.textColor = Theme.Color.label
        synopsis.numberOfLines = 0
        end.font = TVFont.artCaption
        end.textColor = Theme.Color.accent
        end.accessibilityIdentifier = "player.endsAt"
        let lead = UIStackView(arrangedSubviews: [badges, synopsis, end])
        lead.axis = .vertical
        lead.spacing = Theme.Space.s
        let page = UIStackView(arrangedSubviews: [lead, about, stream, live])
        page.spacing = Theme.Space.l
        page.alignment = .top
        NSLayoutConstraint.activate([
            about.widthAnchor.constraint(equalTo: lead.widthAnchor, multiplier: 0.82),
            stream.widthAnchor.constraint(equalTo: lead.widthAnchor),
            live.widthAnchor.constraint(equalTo: lead.widthAnchor, multiplier: 0.86),
        ])
        return page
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

    func show(_ line: StreamInfoLine) {
        label.text = line.label
        value.text = line.value
        accessibilityLabel = "\(line.label), \(line.value)"
    }
}

/// Takes the focus while there is more than fits, so a swipe on the remote moves the text.
private final class TVPanelScrollView: UIScrollView {
    override var canBecomeFocused: Bool { contentSize.height > bounds.height + 1 }
}
