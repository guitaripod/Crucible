import CrucibleCore
import CrucibleDesign
import UIKit

/// Five stars the remote rates with, in ten half steps: focus is the preview, Select picks. Without the focus it shows the
/// rating the viewer gave.
@MainActor
final class TVStarRow: UIStackView {
    var onPick: ((UserRating) -> Void)?
    /// The step under the focus, or nil once the focus has left the row.
    var onPreview: ((UserRating?) -> Void)?

    private let segments: [TVStarSegment]
    private var rating: UserRating?
    private var preview: UserRating?
    /// Whether the focus rests where it came in, with no step chosen by the viewer yet.
    private var isAtStart = false

    /// `starSide` is the width of one star and `gap` the space between two.
    init(starSide: CGFloat = 92, gap: CGFloat = 14) {
        segments = (1...UserRating.maxHalfStars).map { TVStarSegment(halfStars: $0, starSide: starSide) }
        super.init(frame: .zero)
        axis = .horizontal
        spacing = 0
        alignment = .top
        for segment in segments {
            addArrangedSubview(segment)
            segment.addAction(UIAction { [weak self] _ in self?.pick(segment.halfStars) }, for: .primaryActionTriggered)
            if segment.halfStars % 2 == 0, segment.halfStars < UserRating.maxHalfStars { setCustomSpacing(gap, after: segment) }
        }
        fill()
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] { [startingSegment] }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        preview = segment(context.nextFocusedView).flatMap { UserRating(halfStars: $0.halfStars) }
        isAtStart = preview != nil && (segment(context.previouslyFocusedView) == nil || context.nextFocusedView === startingSegment && isAtStart)
        fill()
        onPreview?(preview)
    }

    private func segment(_ view: UIView?) -> TVStarSegment? {
        segments.first { $0 === view }
    }

    /// Shows the rating the viewer gave, under the preview while the focus is on the row. One that arrives after the focus did
    /// takes the focus along, unless the viewer has already moved it.
    func show(_ rating: UserRating?) {
        let isNews = rating != self.rating
        self.rating = rating
        fill()
        guard isNews, isAtStart, preview != rating else { return }
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }

    /// The step the focus starts on: the title's own rating, otherwise four stars, a place to move away from in either direction.
    private var startingSegment: TVStarSegment {
        let wanted = rating?.halfStars ?? 8
        return segments.first { $0.halfStars == wanted } ?? segments[0]
    }

    private func fill() {
        let filled = (preview ?? rating)?.halfStars ?? 0
        segments.forEach { $0.setFilled($0.halfStars <= filled) }
    }

    private func pick(_ halfStars: Int) {
        guard let picked = UserRating(halfStars: halfStars) else { return }
        bounce(upTo: halfStars)
        onPick?(picked)
    }

    /// The stars the viewer gave jump one after another, so a press is seen to have counted.
    private func bounce(upTo halfStars: Int) {
        guard TVMotion.animationsEnabled else { return }
        for segment in segments where segment.halfStars <= halfStars {
            UIView.animateKeyframes(withDuration: 0.34, delay: Double((segment.halfStars - 1) / 2) * 0.035, options: [.allowUserInteraction]) {
                UIView.addKeyframe(withRelativeStartTime: 0, relativeDuration: 0.4) { segment.transform = CGAffineTransform(translationX: 0, y: -10) }
                UIView.addKeyframe(withRelativeStartTime: 0.4, relativeDuration: 0.6) { segment.transform = .identity }
            }
        }
    }
}

/// One half step of the star row.
@MainActor
private final class TVStarSegment: UIControl {
    /// Room under the star for the mark of the focused step.
    private static let markerRoom: CGFloat = 28

    let halfStars: Int
    private let glyph = UIImageView()
    private let marker = UIView()

    init(halfStars: Int, starSide: CGFloat) {
        self.halfStars = halfStars
        super.init(frame: .zero)
        let isLeadingHalf = halfStars % 2 == 1
        let clip = UIView()
        clip.clipsToBounds = true
        clip.isUserInteractionEnabled = false
        clip.translatesAutoresizingMaskIntoConstraints = false
        addSubview(clip)

        glyph.contentMode = .center
        glyph.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: starSide * 0.9, weight: .regular)
        glyph.translatesAutoresizingMaskIntoConstraints = false
        clip.addSubview(glyph)

        marker.backgroundColor = Theme.Color.accent
        marker.layer.cornerRadius = 3
        marker.alpha = 0
        marker.translatesAutoresizingMaskIntoConstraints = false
        addSubview(marker)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: starSide / 2),
            heightAnchor.constraint(equalToConstant: starSide + Self.markerRoom),
            clip.topAnchor.constraint(equalTo: topAnchor),
            clip.leadingAnchor.constraint(equalTo: leadingAnchor),
            clip.trailingAnchor.constraint(equalTo: trailingAnchor),
            clip.heightAnchor.constraint(equalToConstant: starSide),
            glyph.topAnchor.constraint(equalTo: clip.topAnchor),
            glyph.widthAnchor.constraint(equalToConstant: starSide),
            glyph.heightAnchor.constraint(equalToConstant: starSide),
            isLeadingHalf ? glyph.leadingAnchor.constraint(equalTo: clip.leadingAnchor) : glyph.trailingAnchor.constraint(equalTo: clip.trailingAnchor),
            marker.centerXAnchor.constraint(equalTo: centerXAnchor),
            marker.widthAnchor.constraint(equalTo: widthAnchor, constant: -6),
            marker.heightAnchor.constraint(equalToConstant: 6),
            marker.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = UserRating(halfStars: halfStars)?.spokenText
        accessibilityIdentifier = "rating.segment.\(halfStars)"
        setFilled(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFocused: Bool { true }

    func setFilled(_ filled: Bool) {
        glyph.image = UIImage(systemName: filled ? "star.fill" : "star")
        glyph.tintColor = filled ? Theme.Color.accent : Theme.Color.labelTertiary
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        super.pressesEnded(presses, with: event)
        if presses.contains(where: { $0.type == .select }) {
            sendActions(for: .primaryActionTriggered)
        }
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        let focused = context.nextFocusedView === self
        coordinator.addCoordinatedAnimations { self.marker.alpha = focused ? 1 : 0 }
    }
}
