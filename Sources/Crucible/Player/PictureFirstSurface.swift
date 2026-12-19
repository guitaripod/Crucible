import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
@preconcurrency import UIKit

/// Picture First on iPhone, iPad and Mac: a clear sheet over the whole player that takes the hand and draws nothing until it
/// moves. A slide across the picture scrubs (`ScrubGlide`, catching on `ScrubDetents`), and the picture itself becomes the
/// preview, a still of the moment over it or the picture following by keyframes, while a hairline and the time sit in the
/// black around it (`QuietTimeline`). A tap in the middle plays and pauses, a double tap on a side skips and each tap after
/// it skips again, a pinch fills the screen or fits it, and a touch and hold (a right click, a Pencil squeeze plays and
/// pauses) opens the player's menu at the finger.
///
/// Each pose does what it can do best. Held upright, the black under the picture is a thumb's own scrub pad and the readout
/// lives there without crossing the picture. Held flat, the bars beside a film take the times. Folded like a laptop, the base
/// under the crease is the whole title laid out under the thumb: a touch there goes straight to that place and the line stays,
/// faint, since it covers nothing. With a trackpad or a mouse, two fingers or the wheel scrub, the pointer resting at the
/// picture's foot reads the time under it and a click there goes to it, and the keys work the way an editor's do.
@MainActor
final class PictureFirstSurface: UIView, UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate, UIPointerInteractionDelegate {
    var onTogglePlayback: (() -> Void)?
    var onSkip: ((SkipRule.Direction) -> Void)?
    /// Moves the playhead by some seconds from where it is.
    var onMove: ((Double) -> Void)?
    /// A scrub began (true, nil) or ended (false, where it landed on the title's timeline, nil when it was called off).
    var onScrubbing: ((Bool, Double?) -> Void)?
    /// A scrub or a click on the line lands at a place on the title's timeline.
    var onSeek: ((Double) -> Void)?
    /// Moves the picture itself towards a place while a scrub is under way, calling back once it is there; nil where the
    /// picture cannot follow quickly (a stream the server converts).
    var chase: ((Double, @escaping @MainActor () -> Void) -> Void)?
    var detents: ((Double) -> ScrubDetents)?
    var menu: (() -> UIMenu)?
    var onFill: ((Bool) -> Void)?
    var onClose: (() -> Void)?
    var onLeave: (() -> Void)?
    /// The player's own overlay (Skip Intro, Up Next, Undo), whose controls keep their touches.
    weak var passThrough: UIView?
    var stills: ScrubStillSource? {
        didSet {
            oldValue?.onChange = nil
            stills?.onChange = { [weak self] in self?.stillArrived() }
        }
    }

    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var isPlaying = false
    private(set) var fills = false
    var video: CGRect = .zero
    var base: CGRect?

    let timeline = QuietTimeline(style: .touch)
    private let veil = UIImageView()
    private let flash = UILabel()
    let menuAnchor = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    private let pan = UIPanGestureRecognizer()
    private let tap = UITapGestureRecognizer()
    private let pinch = UIPinchGestureRecognizer()
    private let hover = UIHoverGestureRecognizer()
    var pointer: UIPointerInteraction?
    private var pencil: AnyObject?

    var glide: ScrubGlide?
    private var catches: ScrubDetents?
    private var shown: Double?
    private var lastTranslation: CGPoint = .zero
    private var lastMove: CFTimeInterval = 0
    private var panIsScroll = false
    private var panInBase = false
    var taps = PictureTaps()
    private var tapTask: Task<Void, Never>?
    var lingerTask: Task<Void, Never>?
    private var flashTask: Task<Void, Never>?
    private var veilTarget: Double?
    private var veilSince: CFTimeInterval = 0
    private var isChasing = false
    private var chaseNext: Double?
    private var lastTouchType: UITouch.TouchType = .direct
    var peek: Double?
    var pointerShown = true
    var pointerTask: Task<Void, Never>?
    var heldKey: (forward: Bool, began: CFTimeInterval)?
    var keyLink: CADisplayLink?
    private var didHint = false
    private var hasPosition = false

    /// How far a hand travels before a detent lets go of a scrub.
    private static let detentPoints: Double = 14
    /// How long a still may cover the picture after a scrub lands, if the picture never catches up.
    private static let veilPatience: CFTimeInterval = 2.5
    /// How far over the hairline a pointer reads the time under it.
    static let peekReach: CGFloat = 56

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        accessibilityIdentifier = "player.pictureFirst"
        isAccessibilityElement = true
        accessibilityTraits = [.adjustable, .startsMediaSession]

        veil.contentMode = .scaleAspectFit
        veil.isHidden = true
        veil.isUserInteractionEnabled = false
        veil.backgroundColor = .black
        veil.alpha = 0
        addSubview(veil)
        addSubview(timeline)

        flash.font = UIFontMetrics(forTextStyle: .title2).scaledFont(for: .monospacedDigitSystemFont(ofSize: 22, weight: .semibold))
        flash.adjustsFontForContentSizeCategory = true
        flash.textColor = .white
        flash.textAlignment = .center
        flash.alpha = 0
        flash.layer.shadowColor = UIColor.black.cgColor
        flash.layer.shadowOpacity = 0.55
        flash.layer.shadowRadius = 6
        flash.layer.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(flash)

        menuAnchor.backgroundColor = .clear
        menuAnchor.isUserInteractionEnabled = false
        addSubview(menuAnchor)

        pan.addTarget(self, action: #selector(panned(_:)))
        pan.allowedScrollTypesMask = .all
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        addGestureRecognizer(pan)

        tap.addTarget(self, action: #selector(tapped(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)

        pinch.addTarget(self, action: #selector(pinched(_:)))
        addGestureRecognizer(pinch)

        hover.addTarget(self, action: #selector(hovered(_:)))
        addGestureRecognizer(hover)

        addInteraction(UIContextMenuInteraction(delegate: self))
        let pointer = UIPointerInteraction(delegate: self)
        addInteraction(pointer)
        self.pointer = pointer
        if #available(iOS 17.5, *) {
            let pencil = PencilPlayPause { [weak self] in self?.togglePlayback() }
            addInteraction(pencil.interaction)
            self.pencil = pencil
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: - What plays

    /// Where the title is and where its picture sits in this view, once a frame.
    func update(position: Double, duration: Double, playing: Bool, video: CGRect) {
        let moved = abs(position - self.position) > 0.2 || duration != self.duration || playing != isPlaying
        self.position = position
        self.duration = duration
        hasPosition = true
        if playing != isPlaying {
            isPlaying = playing
            playbackChanged()
        }
        if video != self.video {
            self.video = video
            setNeedsLayout()
        }
        settleVeil()
        guard glide == nil, peek == nil, moved else { return }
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
    func showResting() {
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

    /// Fills the screen with the picture or fits it again.
    func setFills(_ fills: Bool) {
        guard fills != self.fills else { return }
        self.fills = fills
        Haptics.light()
        onFill?(fills)
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        timeline.frame = bounds
        if let crease = FoldRegion.division(in: self), FoldRegion.isHorizontal(crease), crease.maxY < bounds.maxY - 80 {
            base = CGRect(x: 0, y: crease.maxY, width: bounds.width, height: bounds.maxY - crease.maxY - safeAreaInsets.bottom)
        } else {
            base = nil
        }
        let picture = video.isEmpty ? bounds : video
        let spot = QuietReadout.spot(
            room: Self.box(bounds),
            picture: Self.box(picture),
            bottomInset: Double(safeAreaInsets.bottom)
        )
        timeline.place(spot: spot, picture: picture, base: base)
        veil.frame = picture
        if base != nil, glide == nil, isPlaying { showResting() }
        if !didHint, window != nil, !picture.isEmpty {
            didHint = true
            if PictureFirst.takeHint() { timeline.showHint(PictureFirst.Hint.touch.text) }
        }
    }

    static func box(_ rect: CGRect) -> QuietReadout.Box {
        QuietReadout.Box(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }

    /// The width a scrub measures travel in: the picture's, so a slide across the picture is a slide across the title.
    private var scrubWidth: Double {
        Double(max(video.isEmpty ? bounds.width : video.width, 200))
    }

    // MARK: - Touches that belong to the player's own controls

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let overlay = passThrough, overlay.window != nil,
           let hit = overlay.hitTest(convert(point, to: overlay), with: event), Self.isControl(hit, under: overlay) {
            return hit
        }
        return super.hitTest(point, with: event)
    }

    /// Whether a touch on `view` belongs to a control the player put over the picture: a button, or a card that takes taps.
    /// The system player keeps views of its own in the overlay too, which must not swallow the slides meant for the picture.
    private static func isControl(_ view: UIView, under overlay: UIView) -> Bool {
        var current: UIView? = view
        while let candidate = current, candidate !== overlay {
            if candidate is UIControl || !(candidate.gestureRecognizers ?? []).isEmpty { return true }
            current = candidate.superview
        }
        return false
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        becomeFirstResponder()
    }

    override var canBecomeFirstResponder: Bool { true }

    // MARK: - Slides

    nonisolated func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        MainActor.assumeIsolated { lastTouchType = touch.type }
        return true
    }

    /// A slide scrubs when it starts sideways, or anywhere on a base; a downward one is left to the screen, which shrinks the
    /// player with it. Two fingers on a trackpad or the wheel always scrub.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pan else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        guard duration > 0 else { return false }
        if pan.numberOfTouches == 0 { return true }
        if let base, base.contains(pan.location(in: self)) { return true }
        return Self.isAcross(moved: pan.translation(in: self), velocity: pan.velocity(in: self))
    }

    /// Whether a slide on the picture goes across rather than up or down, judged by how far the finger has moved since it
    /// came down: a slow, careful slide has almost no speed yet when the slide is recognized.
    private static func isAcross(moved: CGPoint, velocity: CGPoint) -> Bool {
        if abs(moved.x) + abs(moved.y) >= 4 { return abs(moved.x) > abs(moved.y) }
        return abs(velocity.x) > abs(velocity.y)
    }

    @objc private func panned(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            panIsScroll = gesture.numberOfTouches == 0
            panInBase = !panIsScroll && base?.contains(gesture.location(in: self)) == true
            lastTranslation = .zero
            lastMove = CACurrentMediaTime()
            beginScrub()
            if panInBase { placeFromBase(gesture.location(in: self)) }
        case .changed:
            if panInBase {
                placeFromBase(gesture.location(in: self))
                return
            }
            let translation = gesture.translation(in: self)
            let delta = CGPoint(x: translation.x - lastTranslation.x, y: translation.y - lastTranslation.y)
            lastTranslation = translation
            let now = CACurrentMediaTime()
            let points = panIsScroll ? Double(delta.x - delta.y) : Double(delta.x)
            moveScrub(by: points, over: now - lastMove)
            lastMove = now
        case .ended:
            endScrub(landing: true)
        case .cancelled, .failed:
            endScrub(landing: false)
        default:
            break
        }
    }

    /// The base under a crease is the title laid out end to end: where the finger is, the scrub is.
    private func placeFromBase(_ location: CGPoint) {
        guard let base, var glide else { return }
        let inset = base.width * 0.06
        let along = Double((location.x - base.minX - inset) / max(base.width - inset * 2, 1))
        glide.place(at: min(max(along, 0), 1) * duration)
        self.glide = glide
        catches?.release()
        render()
    }

    func beginScrub() {
        guard glide == nil, duration > 0 else { return }
        lingerTask?.cancel()
        lingerTask = nil
        tapTask?.cancel()
        let origin = hasPosition ? position : 0
        glide = ScrubGlide(from: origin, duration: duration, width: scrubWidth)
        catches = detents?(origin)
        onScrubbing?(true, nil)
        timeline.setShown(true)
        render()
    }

    func moveScrub(by points: Double, over seconds: Double) {
        guard var glide else { return }
        glide.move(by: points, over: seconds)
        self.glide = glide
        render()
    }

    /// Ends a scrub: it lands where it shows, or with `landing` false (a call to cancel) goes back to where it began.
    func endScrub(landing: Bool) {
        guard let glide else { return }
        let target = shown ?? glide.target
        self.glide = nil
        catches = nil
        shown = nil
        chaseNext = nil
        MidgarLog.info("Picture First scrub from \(Formatters.timestamp(glide.origin)) to \(Formatters.timestamp(target)) landing=\(landing) stills=\(stills?.offersStills == true) chases=\(chase != nil)", category: .playback)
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
    func render() {
        guard let glide, duration > 0 else { return }
        var target = glide.target
        let before = catches?.held
        if var catches {
            target = catches.resolve(glide.target, reach: glide.reach(points: Self.detentPoints))
            self.catches = catches
            if let held = catches.held, held != before { Haptics.selection() }
        }
        shown = target
        let detail = catches?.held?.kind.label ?? PictureFirst.shift(target - glide.origin)
        timeline.show(place: target / duration, time: Formatters.timestamp(target), detail: detail, origin: glide.origin / duration)
        accessibilityValue = Formatters.timestamp(target)
        if stills?.offersStills == true {
            showStill(at: target)
        } else if chase != nil {
            chasePicture(to: target)
        }
    }

    // MARK: - The picture as the preview

    private func showStill(at seconds: Double) {
        guard let still = stills?.still(at: seconds) else { return }
        veil.image = still.image
        guard veil.isHidden else { return }
        veil.isHidden = false
        UIView.animate(withDuration: 0.08) { self.veil.alpha = 1 }
    }

    private func stillArrived() {
        if let shown { showStill(at: shown) }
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
    func lingerReadout() {
        lingerTask?.cancel()
        guard isPlaying else { return }
        lingerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(PictureFirst.readoutLinger))
            guard !Task.isCancelled, let self, glide == nil, peek == nil, isPlaying else { return }
            lingerTask = nil
            if base != nil {
                showResting()
                timeline.setShown(true, dimmed: true)
            } else {
                timeline.setShown(false)
            }
        }
    }

    // MARK: - Taps

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let location = gesture.location(in: self)
        if lastTouchType == .indirectPointer, let place = peekPlace(at: location) {
            land(at: place * duration)
            return
        }
        let area = base.flatMap { $0.contains(location) ? $0 : nil } ?? (video.isEmpty ? bounds : video)
        let zone = PictureTaps.zone(x: Double(location.x - area.minX), width: Double(area.width))
        act(on: taps.tap(zone, at: CACurrentMediaTime()), zone: zone)
    }

    func act(on outcome: PictureTaps.Outcome, zone: PictureTaps.Zone) {
        switch outcome {
        case .togglePlayback:
            tapTask?.cancel()
            togglePlayback()
        case .skip(let direction, let run):
            tapTask?.cancel()
            Haptics.light()
            onSkip?(direction)
            let seconds = direction == .back ? -Preferences.skipBackSeconds : Preferences.skipForwardSeconds
            showFlash(PictureFirst.skipped(seconds * run), in: zone)
        case .waiting:
            guard let decidesAt = taps.decidesAt else { return }
            tapTask?.cancel()
            tapTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(max(decidesAt - CACurrentMediaTime(), 0)))
                guard !Task.isCancelled, let self, let outcome = taps.settle(at: CACurrentMediaTime()) else { return }
                act(on: outcome, zone: zone)
            }
        }
    }

    func togglePlayback() {
        onTogglePlayback?()
    }

    /// Goes straight to `seconds` (a click on the line, a digit key), the picture covered by its still until it is there.
    func land(at seconds: Double) {
        guard duration > 0 else { return }
        let target = min(max(seconds, 0), ScrubGlide.upperBound(duration))
        Haptics.selection()
        if stills?.offersStills == true {
            showStill(at: target)
            veilTarget = target
            veilSince = CACurrentMediaTime()
        }
        position = target
        onSeek?(target)
        timeline.setShown(true)
        showResting()
        lingerReadout()
    }

    /// "+30 s" over the side that was tapped, gone a moment later; a run of taps counts up in the same place.
    func showFlash(_ text: String, in zone: PictureTaps.Zone) {
        flash.text = text
        let area = video.isEmpty ? bounds : video
        let x: CGFloat = switch zone {
        case .back: area.minX + area.width / 6
        case .middle: area.midX
        case .ahead: area.maxX - area.width / 6
        }
        let size = flash.intrinsicContentSize
        flash.frame = CGRect(x: x - size.width / 2 - 8, y: area.midY - size.height / 2, width: size.width + 16, height: size.height)
        flash.alpha = 1
        flashTask?.cancel()
        flashTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(PictureTaps.runGap))
            guard !Task.isCancelled, let self else { return }
            UIView.animate(withDuration: 0.25) { self.flash.alpha = 0 }
        }
    }

    // MARK: - Pinch

    @objc private func pinched(_ gesture: UIPinchGestureRecognizer) {
        guard gesture.state == .ended else { return }
        if gesture.scale > 1.12 { setFills(true) }
        if gesture.scale < 0.9 { setFills(false) }
    }

    // MARK: - Leaving

    /// Lets go of everything that runs on its own, for a player going away.
    func tearDown() {
        tapTask?.cancel()
        lingerTask?.cancel()
        flashTask?.cancel()
        pointerTask?.cancel()
        keyLink?.invalidate()
        keyLink = nil
        stills = nil
        removeFromSuperview()
    }
}
