import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The switch between the episode playing and its show, on top of everything it decides.
struct AfterwordScopeConfiguration: UIContentConfiguration {
    var scopes: [Afterword.Scope]
    var selected: Afterword.Scope
    var onSelect: ((Afterword.Scope) -> Void)?

    func makeContentView() -> UIView & UIContentView { AfterwordScopeContentView(configuration: self) }
    func updated(for state: UIConfigurationState) -> AfterwordScopeConfiguration { self }
}

final class AfterwordScopeContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let control = UISegmentedControl()
    private var shown: [Afterword.Scope] = []

    init(configuration: AfterwordScopeConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        control.selectedSegmentTintColor = Theme.Color.accent
        control.setTitleTextAttributes([.foregroundColor: Theme.Color.onAccent, .font: Theme.Font.footnoteSemibold], for: .selected)
        control.setTitleTextAttributes([.foregroundColor: Theme.Color.label, .font: Theme.Font.footnoteSemibold], for: .normal)
        control.apportionsSegmentWidthsByContent = false
        control.accessibilityIdentifier = "afterword.scope"
        control.translatesAutoresizingMaskIntoConstraints = false
        control.addAction(UIAction { [weak self] _ in self?.changed() }, for: .valueChanged)
        addSubview(control)
        NSLayoutConstraint.activate([
            control.topAnchor.constraint(equalTo: topAnchor),
            control.bottomAnchor.constraint(equalTo: bottomAnchor),
            control.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            control.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m),
            control.heightAnchor.constraint(greaterThanOrEqualToConstant: 38),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func changed() {
        guard let config = configuration as? AfterwordScopeConfiguration, shown.indices.contains(control.selectedSegmentIndex) else { return }
        Haptics.selection()
        config.onSelect?(shown[control.selectedSegmentIndex])
    }

    private func apply() {
        guard let config = configuration as? AfterwordScopeConfiguration else { return }
        if config.scopes != shown {
            shown = config.scopes
            control.removeAllSegments()
            for (index, scope) in shown.enumerated() {
                control.insertSegment(withTitle: AfterwordCopy.name(of: scope), at: index, animated: false)
            }
        }
        control.selectedSegmentIndex = shown.firstIndex(of: config.selected) ?? UISegmentedControl.noSegment
    }
}

/// The viewer's own rating: the question, five stars to slide or tap, and how they compare with everyone else's. Where the numbers
/// have no card of their own, Trakt's score and the spread of its votes stand under the stars, the viewer's own marked on it.
struct AfterwordRatingConfiguration: UIContentConfiguration {
    var question: String
    var rating: UserRating?
    var standing: String?
    /// What Trakt has on the title, out of focus where the viewer has it blurred, or nil where another card shows it.
    var numbers: CoveredCommunity?
    var animatesBars = false
    /// Shows the blurred score and votes.
    var onReveal: (() -> Void)?
    var onRate: ((UserRating?) -> Void)?

    func makeContentView() -> UIView & UIContentView { AfterwordRatingContentView(configuration: self) }
    func updated(for state: UIConfigurationState) -> AfterwordRatingConfiguration { self }
}

final class AfterwordRatingContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply(animated: true) }
    }

    private let card = TraktCardBackground()
    private let question = UILabel()
    private let stars = StarRatingControl(starSize: 40, starSpacing: 10)
    private let verdict = UILabel()
    private let clear = UIButton(configuration: .plain())
    private let numbers = AfterwordNumbersView()
    private let divider = UIView()

    init(configuration: AfterwordRatingConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        question.font = Theme.Font.headline
        question.textColor = Theme.Color.label
        question.accessibilityTraits = .header
        for label in [question, verdict] {
            label.numberOfLines = 0
            label.textAlignment = .center
            label.adjustsFontForContentSizeCategory = true
        }
        stars.accessibilityIdentifier = "afterword.stars"
        stars.addAction(UIAction { [weak self] _ in self?.preview() }, for: .valueChanged)
        stars.addAction(UIAction { [weak self] _ in self?.commit() }, for: .primaryActionTriggered)
        configureClear()
        divider.backgroundColor = Theme.Color.separator
        divider.heightAnchor.constraint(equalToConstant: 1).isActive = true

        let stack = UIStackView(arrangedSubviews: [question, stars, verdict, divider, numbers])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = Theme.Space.s
        stack.setCustomSpacing(Theme.Space.xs, after: question)
        stack.setCustomSpacing(Theme.Space.xs, after: stars)
        stack.translatesAutoresizingMaskIntoConstraints = false
        clear.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        card.addSubview(clear)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor),
            card.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            card.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: Theme.Space.m),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Theme.Space.s),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Theme.Space.m),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Theme.Space.m),
            question.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor, constant: -64),
            divider.widthAnchor.constraint(equalTo: stack.widthAnchor),
            numbers.widthAnchor.constraint(equalTo: stack.widthAnchor),
            clear.topAnchor.constraint(equalTo: card.topAnchor, constant: 4),
            clear.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -4),
            clear.widthAnchor.constraint(equalToConstant: 44),
            clear.heightAnchor.constraint(equalToConstant: 44),
        ])
        apply(animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// A small cross in the card's corner, there once there is a rating to take back.
    private func configureClear() {
        clear.configuration?.image = UIImage(systemName: "xmark.circle.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .medium))
        clear.configuration?.baseForegroundColor = Theme.Color.labelTertiary
        clear.accessibilityLabel = UserRatingCopy.clear
        clear.accessibilityIdentifier = "afterword.clear"
        clear.isPointerInteractionEnabled = true
        clear.addAction(UIAction { [weak self] _ in
            Haptics.light()
            (self?.configuration as? AfterwordRatingConfiguration)?.onRate?(nil)
        }, for: .primaryActionTriggered)
    }

    private func apply(animated: Bool) {
        guard let config = configuration as? AfterwordRatingConfiguration, !stars.isTracking else { return }
        question.text = config.question
        stars.setRating(config.rating, animated: animated && window != nil)
        show(config.rating, standing: config.standing)
        clear.isHidden = config.rating == nil
        showNumbers(AfterwordNumbersView.hasSomething(in: config.numbers?.snapshot))
        numbers.onReveal = config.onReveal
        numbers.show(config.numbers, mine: config.rating, animated: config.animatesBars)
    }

    /// Makes room for the numbers, or takes it back, at once: a page turns inside an animation, where a stack view hides and shows
    /// what it arranges over time and the card would be measured before it has.
    private func showNumbers(_ shows: Bool) {
        guard numbers.isHidden == shows else { return }
        UIView.performWithoutAnimation {
            numbers.isHidden = !shows
            divider.isHidden = !shows
        }
        invalidateIntrinsicContentSize()
    }

    /// One line under the stars, which stays as tall without a rating so the card keeps its height.
    private func show(_ rating: UserRating?, standing: String?) {
        let line = NSMutableAttributedString(string: rating.map(UserRatingCopy.detail) ?? AfterwordCopy.slideHint, attributes: [
            .font: rating == nil ? Theme.Font.footnote : Theme.Font.footnoteSemibold,
            .foregroundColor: rating == nil ? Theme.Color.labelTertiary : Theme.Color.accentText,
        ])
        if rating != nil, let standing {
            line.append(NSAttributedString(string: "  \u{00B7}  " + standing, attributes: [.font: Theme.Font.footnote, .foregroundColor: Theme.Color.labelSecondary]))
        }
        verdict.attributedText = line
    }

    /// Under the finger: the stars' own value, before anything is saved.
    private func preview() {
        show(stars.rating, standing: nil)
        numbers.mark(stars.rating)
    }

    private func commit() {
        guard let rating = stars.rating else { return }
        Haptics.success()
        celebrate()
        (configuration as? AfterwordRatingConfiguration)?.onRate?(rating)
    }

    private func celebrate() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        UIView.animate(withDuration: 0.14, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.stars.transform = CGAffineTransform(scaleX: 1.08, y: 1.08)
        } completion: { _ in
            UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.45, initialSpringVelocity: 0, options: [.allowUserInteraction]) {
                self.stars.transform = .identity
            }
        }
    }
}

/// Trakt's score, its votes and who is watching on one line, with the spread of the votes at the end of it, narrower where the
/// words need the room. Numbers the viewer has blurred are out of focus until they choose them.
private final class AfterwordNumbersView: UIView {
    var onReveal: (() -> Void)?

    private let score = CoverableLabel()
    private let votes = CoverableLabel()
    private let live = UILabel()
    private let histogram = TraktHistogramView(maxHeight: 34, showsAxis: false)
    private lazy var coverableVotes = CoverableView(histogram)
    private let reveal = UIControl()
    private var coversVotes = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        let mark = UIImageView(image: BrandMark.trakt.image)
        mark.contentMode = .scaleAspectFit
        score.font = Theme.Font.scaled(.title2, UIFont.systemFont(ofSize: 24, weight: .heavy).withSystemDesign(.rounded), maximum: 40)
        score.textColor = Theme.Color.label
        for label in [votes, live] {
            label.font = Theme.Font.caption1Regular
            label.textColor = Theme.Color.labelSecondary
            label.numberOfLines = 0
        }
        [score, votes, live].forEach { $0.adjustsFontForContentSizeCategory = true }
        score.setContentCompressionResistancePriority(.required, for: .horizontal)
        score.setContentHuggingPriority(.required, for: .horizontal)
        [score, votes].forEach { $0.showsOneThing = true }
        let detail = UIStackView(arrangedSubviews: [votes, live])
        detail.axis = .vertical
        let row = UIStackView(arrangedSubviews: [mark, score, detail, coverableVotes])
        row.spacing = Theme.Space.xs
        row.alignment = .center
        row.setCustomSpacing(Theme.Space.s, after: score)
        for label in [votes, live] {
            label.setContentCompressionResistancePriority(.defaultHigh + 1, for: .horizontal)
            label.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        }
        let wantedBars = coverableVotes.widthAnchor.constraint(equalToConstant: 104)
        wantedBars.priority = .defaultHigh
        row.translatesAutoresizingMaskIntoConstraints = false
        reveal.translatesAutoresizingMaskIntoConstraints = false
        reveal.addAction(UIAction { [weak self] _ in
            Haptics.light()
            self?.onReveal?()
        }, for: .touchUpInside)
        addSubview(row)
        addSubview(reveal)
        NSLayoutConstraint.activate([
            mark.widthAnchor.constraint(equalToConstant: 20),
            mark.heightAnchor.constraint(equalToConstant: 20),
            coverableVotes.widthAnchor.constraint(greaterThanOrEqualToConstant: 60),
            wantedBars,
            row.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            reveal.topAnchor.constraint(equalTo: topAnchor),
            reveal.bottomAnchor.constraint(equalTo: bottomAnchor),
            reveal.leadingAnchor.constraint(equalTo: leadingAnchor),
            reveal.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityIdentifier = "afterword.numbers"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func hasSomething(in snapshot: TraktCommunity.Snapshot?) -> Bool {
        snapshot?.score != nil || snapshot?.distribution != nil
    }

    func show(_ covered: CoveredCommunity?, mine: UserRating?, animated: Bool) {
        guard let covered else { return }
        let snapshot = covered.snapshot
        coversVotes = covered.coversVotes
        score.show(snapshot.score.map { CoverableText(standIn: TraktCopy.value($0), isCovered: covered.coversScore) })
        votes.show(snapshot.score.map { CoverableText(standIn: TraktCopy.detail($0), isCovered: covered.coversScore) })
        votes.isHidden = snapshot.score == nil
        let watching = snapshot.watching.isEmpty ? nil : TraktCommunityCopy.watchingNow(snapshot.watching.count)
        live.text = watching
        live.isHidden = watching == nil
        coverableVotes.isHidden = snapshot.distribution == nil
        if let distribution = snapshot.distribution { histogram.show(distribution, animated: animated && !coversVotes) }
        mark(mine)
        coverableVotes.cover(coversVotes ? CoverCopy.cover(.votes) : nil)
        reveal.isHidden = covered.pulseCover == nil
        accessibilityLabel = [covered.coversScore ? nil : snapshot.score.map(TraktCopy.accessibilityLabel), covered.pulseCover, watching].compactMap { $0 }.joined(separator: ", ")
        accessibilityTraits = covered.pulseCover == nil ? .staticText : .button
        accessibilityHint = covered.pulseCover == nil ? nil : CoverCopy.openHint
    }

    /// Stands the viewer's star on the votes, unless they have those blurred.
    func mark(_ rating: UserRating?) { histogram.mark(coversVotes ? nil : rating?.halfStars) }

    override func accessibilityActivate() -> Bool {
        guard !reveal.isHidden else { return false }
        onReveal?()
        return true
    }
}

/// A few comments' worth of loading blocks, as tall as they need to be inside a list.
struct AfterwordSkeletonConfiguration: UIContentConfiguration {
    func makeContentView() -> UIView & UIContentView { AfterwordSkeletonContentView(configuration: self) }
    func updated(for state: UIConfigurationState) -> AfterwordSkeletonConfiguration { self }
}

private final class AfterwordSkeletonContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration

    init(configuration: AfterwordSkeletonConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        let skeleton = CommentListSkeletonConfiguration().makeContentView()
        skeleton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(skeleton)
        clipsToBounds = true
        NSLayoutConstraint.activate([
            skeleton.topAnchor.constraint(equalTo: topAnchor),
            skeleton.bottomAnchor.constraint(equalTo: bottomAnchor),
            skeleton.leadingAnchor.constraint(equalTo: leadingAnchor),
            skeleton.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: 420),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// The heading over the comments, which stays in reach while they scroll: how many there are, and the order they are in.
final class AfterwordCommentsHeader: UICollectionReusableView {
    private let title = UILabel()
    private let count = UILabel()
    private let sort = UIButton(configuration: .plain())
    private var rowEnd: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.Color.canvas
        title.text = TraktCommunityCopy.comments
        title.font = Theme.Font.title3
        title.textColor = Theme.Color.label
        title.accessibilityTraits = .header
        count.font = Theme.Font.subheadline
        count.textColor = Theme.Color.labelSecondary
        [title, count].forEach { $0.adjustsFontForContentSizeCategory = true }
        title.setContentCompressionResistancePriority(.required, for: .horizontal)
        count.setContentHuggingPriority(.defaultLow, for: .horizontal)
        sort.showsMenuAsPrimaryAction = true
        sort.isPointerInteractionEnabled = true
        sort.accessibilityIdentifier = "afterword.sort"
        sort.setContentHuggingPriority(.required, for: .horizontal)
        let row = UIStackView(arrangedSubviews: [title, count, sort])
        row.alignment = .center
        row.spacing = Theme.Space.xs
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let rowEnd = row.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -Theme.Space.xxs)
        self.rowEnd = rowEnd
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
            row.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: Theme.Space.m),
            rowEnd,
            sort.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// `sort` is nil while there is nothing to order, and the count then ends at the margin the button's own padding would reach.
    /// The largest text sizes leave no room for the count beside it.
    func show(count total: Int, sort order: TraktCommentSort?, menu: UIMenu?) {
        count.text = total > 0 ? Formatters.compactCount(total) : nil
        count.accessibilityLabel = total > 0 ? TraktCommunityCopy.commentCount(total) : nil
        count.isHidden = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        sort.isHidden = order == nil
        rowEnd?.constant = order == nil ? -Theme.Space.m : -Theme.Space.xxs
        guard let order else { return }
        var config = UIButton.Configuration.plain()
        config.title = order.title
        config.image = UIImage(systemName: "chevron.up.chevron.down", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption1, scale: .small))
        config.imagePlacement = .trailing
        config.imagePadding = 5
        config.baseForegroundColor = Theme.Color.accentText
        config.titleLineBreakMode = .byTruncatingTail
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 12)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.subheadlineSemibold
            return outgoing
        }
        sort.configuration = config
        sort.menu = menu
        sort.accessibilityLabel = TraktCommunityCopy.sort
        sort.accessibilityValue = order.title
    }
}
