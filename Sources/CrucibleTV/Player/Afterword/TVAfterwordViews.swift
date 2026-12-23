import CrucibleCore
import CrucibleDesign
import UIKit

/// The next episode, waiting under the rating until the viewer is done: its frame, its name, and Select plays it.
@MainActor
final class TVAfterwordUpNextView: TVFocusableSurface {
    static let height: CGFloat = 108

    private let thumb = UIImageView()
    private let title = UILabel()

    init() {
        super.init(cornerRadius: Theme.Radius.m)
        accessibilityIdentifier = "afterword.playNext"
        thumb.contentMode = .scaleAspectFill
        thumb.clipsToBounds = true
        thumb.backgroundColor = Theme.Color.surfaceHigh
        thumb.layer.cornerRadius = Theme.Radius.s
        thumb.layer.cornerCurve = .continuous
        let eyebrow = UILabel()
        eyebrow.text = UpNextText.eyebrow(asksStillWatching: false)
        eyebrow.font = TVFont.eyebrow
        eyebrow.textColor = Theme.Color.accentText
        title.font = TVFont.cardTitle
        title.textColor = Theme.Color.label
        let texts = UIStackView(arrangedSubviews: [eyebrow, title])
        texts.axis = .vertical
        texts.spacing = 2
        texts.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let play = UIImageView(image: UIImage(systemName: "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: TVMetrics.Symbol.row, weight: .semibold)))
        play.tintColor = Theme.Color.accent
        play.setContentHuggingPriority(.required, for: .horizontal)
        play.setContentCompressionResistancePriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [thumb, texts, play])
        row.spacing = Theme.Space.m
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            thumb.widthAnchor.constraint(equalToConstant: 149),
            thumb.heightAnchor.constraint(equalToConstant: 84),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -32),
            row.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func show(_ offer: UpNextOffer, preview: UIImage?) {
        let name = [Formatters.episodeCode(offer.episode.parentIndex, offer.episode.index), offer.episode.visibleTitle].compactMap { $0 }.joined(separator: " · ")
        title.text = name
        if let preview { thumb.image = preview }
        accessibilityLabel = String(localized: "Up next: \(name)")
    }
}

/// Trakt's score with how its members spread, the viewer's own rating standing on its bar, beside the stars. What the viewer has
/// blurred of them is out of focus.
@MainActor
final class TVAfterwordScoreView: UIView {
    private let score = CoverableLabel()
    private let votes = CoverableLabel()
    private let watching = UILabel()
    private let histogram = TraktHistogramView(maxHeight: 96, showsAxis: false)
    private lazy var spread = CoverableView(histogram, sigma: 12)
    private var shown: TraktRatingDistribution?

    override init(frame: CGRect) {
        super.init(frame: frame)
        let mark = UIImageView(image: BrandMark.trakt.image)
        mark.contentMode = .scaleAspectFit
        score.font = UIFont.systemFont(ofSize: 60, weight: .heavy).withSystemDesign(.rounded)
        score.textColor = Theme.Color.label
        votes.font = TVFont.cardSubtitle
        votes.textColor = Theme.Color.labelSecondary
        watching.font = TVFont.cardSubtitle
        watching.textColor = Theme.Color.labelSecondary
        for label in [score, votes, watching] { label.setContentCompressionResistancePriority(.required, for: .horizontal) }
        let scoreRow = UIStackView(arrangedSubviews: [mark, score])
        scoreRow.spacing = 12
        scoreRow.alignment = .center
        let numbers = UIStackView(arrangedSubviews: [scoreRow, votes, watching])
        numbers.axis = .vertical
        numbers.alignment = .leading
        numbers.spacing = 2
        let row = UIStackView(arrangedSubviews: [numbers, spread])
        row.spacing = 28
        row.alignment = .bottom
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            mark.widthAnchor.constraint(equalToConstant: 40),
            mark.heightAnchor.constraint(equalToConstant: 40),
            spread.widthAnchor.constraint(equalToConstant: 220),
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityIdentifier = "afterword.score"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Shows what Trakt has on the title, and nothing at all where it has no votes. The bars rise the first time.
    func show(_ community: CoveredCommunity?, mine: UserRating?) {
        let snapshot = community?.snapshot
        let coversScore = community?.coversScore == true, coversVotes = community?.coversVotes == true
        isHidden = snapshot?.score == nil && snapshot?.distribution == nil
        score.show(snapshot?.score.map { CoverableText(standIn: TraktCopy.value($0), isCovered: coversScore) })
        votes.show(snapshot?.score.map { CoverableText(standIn: TraktCopy.detail($0), isCovered: coversScore) })
        let count = snapshot?.watching.count ?? 0
        watching.isHidden = count == 0
        watching.attributedText = Self.live(TraktCommunityCopy.watchingNow(count))
        spread.isHidden = snapshot?.distribution == nil
        histogram.mark(coversVotes ? nil : mine?.halfStars)
        if let distribution = snapshot?.distribution, distribution != shown {
            histogram.show(distribution, animated: shown == nil && !coversVotes && TVMotion.animationsEnabled)
            shown = distribution
        }
        spread.cover(coversVotes ? CoverCopy.cover(.votes) : nil, showsBadge: false)
        accessibilityLabel = [
            community?.pulseCover, coversScore ? nil : snapshot?.score.map(TraktCopy.accessibilityLabel), count == 0 ? nil : TraktCommunityCopy.watchingNow(count),
        ].compactMap { $0 }.joined(separator: ", ")
    }

    /// The words after a red dot, the way a live thing is marked everywhere else.
    private static func live(_ text: String) -> NSAttributedString {
        let result = NSMutableAttributedString(string: "●  ", attributes: [.foregroundColor: UIColor.systemRed, .font: TVFont.eyebrow])
        result.append(NSAttributedString(string: text, attributes: [.foregroundColor: Theme.Color.labelSecondary, .font: TVFont.cardSubtitle]))
        return result
    }
}

/// What stands where the comments would be: Trakt not connected, a title it does not know, nothing written yet or nothing
/// loaded, with a button when there is something to do about it.
@MainActor
final class TVAfterwordNoticeView: UIView {
    struct Content: Equatable {
        var symbol: String?
        var title: String
        var message: String
        var button: String?
        /// Names the button to tests.
        var id: String
    }

    private let content: Content
    private let button: UIButton?

    init(_ content: Content, action: @escaping @MainActor () -> Void) {
        self.content = content
        button = content.button.map { TVButton.make(.primary, title: $0, action: action) }
        super.init(frame: .zero)
        let mark = UIImageView()
        if let symbol = content.symbol {
            mark.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 60, weight: .regular))
            mark.tintColor = Theme.Color.labelTertiary
        } else {
            mark.image = BrandMark.trakt.image
        }
        mark.contentMode = .scaleAspectFit
        mark.heightAnchor.constraint(equalToConstant: 80).isActive = true
        let title = UILabel()
        title.text = content.title
        title.font = Theme.Font.title3
        title.textColor = Theme.Color.label
        let message = UILabel()
        message.text = content.message
        message.font = Theme.Font.callout
        message.textColor = Theme.Color.labelSecondary
        for label in [title, message] {
            label.numberOfLines = 0
            label.textAlignment = .center
        }
        let stack = UIStackView(arrangedSubviews: [mark, title, message, button].compactMap { $0 })
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = Theme.Space.s
        stack.setCustomSpacing(Theme.Space.l, after: mark)
        stack.setCustomSpacing(Theme.Space.l, after: message)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        button?.accessibilityIdentifier = "afterword.\(content.id)"
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 60),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -40),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.l),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.l),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { button.map { [$0] } ?? [] }

    func shows(_ other: Content) -> Bool { content == other }
}

/// A comment that has not arrived yet, breathing where it will stand.
@MainActor
final class TVAfterwordSkeletonView: TVPulsingView {
    init(height: CGFloat) {
        super.init(frame: .zero)
        backgroundColor = Theme.Color.surface
        layer.cornerRadius = Theme.Radius.l
        layer.cornerCurve = .continuous
        heightAnchor.constraint(equalToConstant: height).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
