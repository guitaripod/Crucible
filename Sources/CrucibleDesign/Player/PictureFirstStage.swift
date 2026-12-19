import CrucibleCore
import MidgarCore
import UIKit

/// What Picture First draws over the picture on every Apple screen, and the scrub behind it. A scrub glides
/// (`ScrubGlide`) and catches (`ScrubDetents`); while it moves, the picture itself is the preview, a still of the moment laid
/// over it or the picture following by keyframes, and the hairline and the time sit in the black around it (`QuietTimeline`).
/// It never takes a touch or a press: the screen that holds it reads the hand (a finger, a pointer, keys or a remote) and
/// tells it where the scrub goes.
@MainActor
package final class PictureFirstStage: UIView {
    /// What a scrub can show over the picture: whether the title has stills at all, and the still for a moment, nil while
    /// none is held yet.
    package struct Stills {
        package let offered: @MainActor () -> Bool
        package let image: @MainActor (Double) -> UIImage?

        package init(offered: @escaping @MainActor () -> Bool, image: @escaping @MainActor (Double) -> UIImage?) {
            self.offered = offered
            self.image = image
        }
    }

    /// A scrub began (true, nil) or ended (false, where it landed on the title's timeline, nil when it was called off).
    package var onScrubbing: ((Bool, Double?) -> Void)?
    /// A scrub, or a jump straight to a place, lands at a place on the title's timeline.
    package var onSeek: ((Double) -> Void)?
    /// Moves the picture itself towards a place while a scrub is under way, calling back once it is there; nil where the
    /// picture cannot follow quickly (a stream the server converts).
    package var chase: ((Double, @escaping @MainActor () -> Void) -> Void)?
    package var detents: ((Double) -> ScrubDetents)?
    package var stills: Stills?
    /// Something besides a scrub holds the readout up (a pointer resting on the hairline), so it does not fade.
    package var holdsReadout = false
    /// A card holds the foot of the screen (Up Next), so the readout fades out from under it until the card goes.
    package var stepsAside = false {
        didSet {
            guard stepsAside != oldValue else { return }
            UIView.animate(withDuration: 0.25) { self.alpha = self.stepsAside ? 0 : 1 }
        }
    }
    /// The region under a crease that takes the readout, where it covers nothing and stays.
    package var base: CGRect? {
        didSet { if base != oldValue { setNeedsLayout() } }
    }
    /// The black the system keeps clear at the bottom (a home indicator), which the readout stays above.
    package var bottomInset: CGFloat = 0 {
        didSet { if bottomInset != oldValue { setNeedsLayout() } }
    }

    package let timeline: QuietTimeline
    package private(set) var position: Double = 0
    package private(set) var duration: Double = 0
    package private(set) var isPlaying = false
    package private(set) var video: CGRect = .zero
    package private(set) var glide: ScrubGlide?

    private let veil = UIImageView()
    private let flash = UILabel()
    private let travel: Double
    private var catches: ScrubDetents?
    private var shown: Double?
    private var lingerTask: Task<Void, Never>?
    private var flashTask: Task<Void, Never>?
    private var veilTarget: Double?
    private var veilSince: CFTimeInterval = 0
    private var isChasing = false
    private var chaseNext: Double?
    private var hasPosition = false
    private var hint: String?

    /// How long a still may cover the picture after a scrub lands, if the picture never catches up.
    private static let veilPatience: CFTimeInterval = 2.5

    /// `travel` is how far the hand moves, in this view's points, before a detent lets go of a scrub.
    package init(style: QuietTimeline.Style, flashSize: CGFloat, travel: Double) {
        timeline = QuietTimeline(style: style)
        self.travel = travel
        super.init(frame: .zero)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true

        veil.contentMode = .scaleAspectFit
        veil.isHidden = true
        veil.backgroundColor = .black
        veil.alpha = 0
        addSubview(veil)
        addSubview(timeline)

        flash.font = UIFontMetrics(forTextStyle: .title2).scaledFont(for: .monospacedDigitSystemFont(ofSize: flashSize, weight: .semibold))
        flash.adjustsFontForContentSizeCategory = true
        flash.textColor = .white
        flash.textAlignment = .center
        flash.alpha = 0
        flash.layer.shadowColor = UIColor.black.cgColor
        flash.layer.shadowOpacity = 0.55
        flash.layer.shadowRadius = flashSize / 3.5
        flash.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(flash)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (stage: PictureFirstStage, _: UITraitCollection) in
            stage.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: - What plays

    /// Where the title is and where its picture sits in this view, a few times a second or more.
    package func update(position: Double, duration: Double, playing: Bool, video: CGRect) {
        let moved = abs(position - self.position) > 0.2 || duration != self.duration || playing != isPlaying
        let relength = duration != self.duration
        self.position = position
        self.duration = duration
        hasPosition = true
        if playing != isPlaying {
            isPlaying = playing
            playbackChanged()
        }
        if video != self.video || relength {
            self.video = video
            setNeedsLayout()
        }
        settleVeil()
        guard glide == nil, !holdsReadout, moved else { return }
        showResting()
    }

    private func playbackChanged() {
        guard glide == nil else { return }
        if isPlaying {
            lingerReadout()
        } else {
            lingerTask?.cancel()
            showResting()
        }
    }

    /// The readout between scrubs: kept while paused and on a base, where it covers nothing, else gone after a moment.
    package func showResting() {
        guard duration > 0 else { return }
        timeline.show(
            place: position / duration,
            time: Formatters.timestamp(position),
            detail: "−" + Formatters.timestamp(max(duration - position, 0)),
            origin: nil
        )
        if !isPlaying {
            timeline.setShown(true)
        } else if base != nil, lingerTask == nil {
            timeline.setShown(true, dimmed: true)
        }
    }

    /// Brings the readout up for a moment, as after a skip.
    package func showBriefly() {
        timeline.setShown(true)
        showResting()
        lingerReadout()
    }

    /// The picture's frame here, or the whole view while the player has not said where the picture is.
    package var picture: CGRect {
        video.isEmpty ? bounds : video
    }

    /// The width a scrub measures travel in: the picture's, so a slide across the picture is a slide across the title.
    package var scrubWidth: Double {
        Double(max(picture.width, 200))
    }

    /// Where the hairline runs across this view, for a pointer that reads the time at it.
    package var lineY: CGFloat {
        if let base { return base.minY + base.height * 0.42 }
        return CGFloat(spot.line)
    }

    private var spot: QuietReadout.Spot {
        QuietReadout.spot(room: Self.box(bounds), picture: Self.box(picture), bottomInset: Double(bottomInset),
                          reach: timeline.reach(longest: Formatters.timestamp(max(duration, 0))))
    }

    private static func box(_ rect: CGRect) -> QuietReadout.Box {
        QuietReadout.Box(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }

    /// The line that says how the hand moves here, shown under the picture the first time it is laid out on screen.
    package func showHintOnce(_ text: String) {
        hint = text
        setNeedsLayout()
    }

    package override func layoutSubviews() {
        super.layoutSubviews()
        timeline.frame = bounds
        timeline.place(spot: spot, picture: picture, base: base)
        veil.frame = picture
        if base != nil, glide == nil, isPlaying { showResting() }
        if let hint, window != nil, !video.isEmpty {
            self.hint = nil
            timeline.showHint(hint)
        }
    }

    // MARK: - A scrub

    package func beginScrub() {
        guard glide == nil, duration > 0 else { return }
        lingerTask?.cancel()
        lingerTask = nil
        let origin = hasPosition ? position : 0
        glide = ScrubGlide(from: origin, duration: duration, width: scrubWidth)
        catches = detents?(origin)
        onScrubbing?(true, nil)
        timeline.setShown(true)
        render()
    }

    /// The hand moved `points` across the picture over `seconds`.
    package func moveScrub(by points: Double, over seconds: Double) {
        guard var glide else { return }
        glide.move(by: points, over: seconds)
        self.glide = glide
        render()
    }

    /// The scrub goes straight to `seconds`, as a base under the finger, a ring turning or a held key put it.
    package func placeScrub(at seconds: Double) {
        guard var glide else { return }
        glide.place(at: seconds)
        self.glide = glide
        catches?.release()
        render()
    }

    /// Ends a scrub: it lands where it shows, or with `landing` false (a call to cancel) goes back to where it began.
    package func endScrub(landing: Bool) {
        guard let glide else { return }
        let target = shown ?? glide.target
        self.glide = nil
        catches = nil
        shown = nil
        chaseNext = nil
        MidgarLog.info("Picture First scrub from \(Formatters.timestamp(glide.origin)) to \(Formatters.timestamp(target)) landing=\(landing) stills=\(stills?.offered() == true) chases=\(chase != nil)", category: .playback)
        if landing, abs(target - glide.origin) >= 0.25 {
            veilTarget = target
            veilSince = CACurrentMediaTime()
            position = target
            onScrubbing?(false, target)
            onSeek?(target)
        } else {
            hideVeil()
            onScrubbing?(false, landing ? target : nil)
        }
        showResting()
        lingerReadout()
    }

    /// Shows where the scrub points: the picture (a still over it, or the picture itself by keyframes) and the readout.
    private func render() {
        guard let glide, duration > 0 else { return }
        var target = glide.target
        let before = catches?.held
        if var catches {
            target = catches.resolve(glide.target, reach: glide.reach(points: travel))
            self.catches = catches
            if let held = catches.held, held != before { Haptics.selection() }
        }
        shown = target
        let detail = catches?.held?.kind.label ?? PictureFirst.shift(target - glide.origin)
        timeline.show(place: target / duration, time: Formatters.timestamp(target), detail: detail, origin: glide.origin / duration)
        if stills?.offered() == true {
            showStill(at: target)
        } else if chase != nil {
            chasePicture(to: target)
        }
    }

    /// Where a scrub under way points now, nil when none is.
    package var scrubTarget: Double? {
        glide == nil ? nil : (shown ?? glide?.target)
    }

    /// Goes straight to `seconds` (a click on the line, a digit key), the picture covered by its still until it is there.
    package func land(at seconds: Double) {
        guard duration > 0 else { return }
        let target = min(max(seconds, 0), ScrubGlide.upperBound(duration))
        Haptics.selection()
        if stills?.offered() == true {
            showStill(at: target)
            veilTarget = target
            veilSince = CACurrentMediaTime()
        }
        position = target
        onSeek?(target)
        showBriefly()
    }

    // MARK: - The picture as the preview

    /// A still the stills were waiting for arrived, so the one on show may be bettered.
    package func stillsChanged() {
        if let shown { showStill(at: shown) }
    }

    private func showStill(at seconds: Double) {
        guard let image = stills?.image(seconds) else { return }
        veil.image = image
        guard veil.isHidden else { return }
        veil.isHidden = false
        UIView.animate(withDuration: 0.08) { self.veil.alpha = 1 }
    }

    /// Asks the picture to go to `seconds`, one seek at a time, the latest wish waiting for the one under way.
    private func chasePicture(to seconds: Double) {
        guard let chase else { return }
        guard !isChasing else {
            chaseNext = seconds
            return
        }
        isChasing = true
        chase(seconds) { [weak self] in
            guard let self else { return }
            isChasing = false
            if let next = chaseNext, glide != nil {
                chaseNext = nil
                chasePicture(to: next)
            }
        }
    }

    /// Lifts the still once the picture has reached the place a scrub landed on, or has had long enough to.
    private func settleVeil() {
        guard let target = veilTarget else { return }
        let arrived = abs(position - target) < 1.5 && CACurrentMediaTime() - veilSince > 0.2
        guard arrived || CACurrentMediaTime() - veilSince > Self.veilPatience else { return }
        hideVeil()
    }

    private func hideVeil() {
        veilTarget = nil
        guard !veil.isHidden else { return }
        UIView.animate(withDuration: 0.18, animations: { self.veil.alpha = 0 }, completion: { [weak self] _ in
            guard let self, veilTarget == nil, glide == nil else { return }
            veil.isHidden = true
        })
    }

    /// Leaves the readout up a moment after the hand lets go, then gives the picture back.
    package func lingerReadout() {
        lingerTask?.cancel()
        guard isPlaying else { return }
        lingerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(PictureFirst.readoutLinger))
            guard !Task.isCancelled, let self, glide == nil, !holdsReadout, isPlaying else { return }
            lingerTask = nil
            if base != nil {
                showResting()
                timeline.setShown(true, dimmed: true)
            } else {
                timeline.setShown(false)
            }
        }
    }

    // MARK: - Words over the picture

    /// "+30 s" at `along` the picture's width (0 to 1), at its middle height, gone a moment later; a run counts up in place.
    package func showFlash(_ text: String, along: CGFloat) {
        flash.text = text
        let area = picture
        let size = flash.intrinsicContentSize
        let x = area.minX + area.width * along
        flash.frame = CGRect(x: x - size.width / 2 - 8, y: area.midY - size.height / 2, width: size.width + 16, height: size.height)
        flash.alpha = 1
        flashTask?.cancel()
        flashTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(PictureTaps.runGap))
            guard !Task.isCancelled, let self else { return }
            UIView.animate(withDuration: 0.25) { self.flash.alpha = 0 }
        }
    }

    /// Lets go of everything that runs on its own, for a player going away.
    package func tearDown() {
        lingerTask?.cancel()
        flashTask?.cancel()
        stills = nil
        chase = nil
        removeFromSuperview()
    }
}
