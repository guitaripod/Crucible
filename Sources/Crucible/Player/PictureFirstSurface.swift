import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
@preconcurrency import UIKit

/// Picture First on iPhone, iPad and Mac: a clear sheet over the whole player that takes the hand and draws nothing until it
/// moves. A slide across the picture scrubs, the picture itself the preview (`PictureFirstStage`). A tap in the middle plays
/// and pauses, a double tap on a side skips and each tap after it skips again, a pinch fills the screen or fits it, and a
/// touch and hold (a right click) opens the player's menu at the finger; a Pencil squeeze plays and pauses.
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
    var onScrubbing: ((Bool, Double?) -> Void)? {
        get { stage.onScrubbing }
        set { stage.onScrubbing = newValue }
    }
    /// A scrub or a click on the line lands at a place on the title's timeline.
    var onSeek: ((Double) -> Void)? {
        get { stage.onSeek }
        set { stage.onSeek = newValue }
    }
    /// Moves the picture itself towards a place while a scrub is under way; nil where the picture cannot follow quickly.
    var chase: ((Double, @escaping @MainActor () -> Void) -> Void)? {
        get { stage.chase }
        set { stage.chase = newValue }
    }
    var detents: ((Double) -> ScrubDetents)? {
        get { stage.detents }
        set { stage.detents = newValue }
    }
    var menu: (() -> UIMenu)?
    var onFill: ((Bool) -> Void)?
    var onClose: (() -> Void)?
    var onLeave: (() -> Void)?
    /// The player's own overlay (Skip Intro, Up Next, Undo), whose controls keep their touches.
    weak var passThrough: UIView?
    var stills: ScrubStillSource? {
        didSet {
            oldValue?.onChange = nil
            guard let stills else {
                stage.stills = nil
                return
            }
            stills.onChange = { [weak self] in self?.stage.stillsChanged() }
            stage.stills = PictureFirstStage.Stills(
                offered: { [weak stills] in stills?.offersStills == true },
                image: { [weak stills] seconds in stills?.still(at: seconds)?.image }
            )
        }
    }

    let stage = PictureFirstStage(style: .touch, flashSize: 22, travel: 14)
    private(set) var fills = false
    let menuAnchor = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    private let pan = UIPanGestureRecognizer()
    private let tap = UITapGestureRecognizer()
    private let pinch = UIPinchGestureRecognizer()
    private let hover = UIHoverGestureRecognizer()
    var pointer: UIPointerInteraction?
    private var pencil: AnyObject?

    private var lastTranslation: CGPoint = .zero
    private var lastMove: CFTimeInterval = 0
    private var panIsScroll = false
    private var panInBase = false
    var taps = PictureTaps()
    private var tapTask: Task<Void, Never>?
    private var lastTouchType: UITouch.TouchType = .direct
    var peek: Double? {
        didSet { stage.holdsReadout = peek != nil }
    }
    var pointerShown = true
    var pointerTask: Task<Void, Never>?
    var heldKey: (forward: Bool, began: CFTimeInterval)?
    var keyLink: CADisplayLink?

    /// How far over the hairline a pointer reads the time under it.
    static let peekReach: CGFloat = 56

    var position: Double { stage.position }
    var duration: Double { stage.duration }
    var isPlaying: Bool { stage.isPlaying }
    var isScrubbing: Bool { stage.glide != nil }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        accessibilityIdentifier = "player.pictureFirst"
        isAccessibilityElement = true
        accessibilityTraits = [.adjustable, .startsMediaSession]
        addSubview(stage)
        stage.showHintOnce(PictureFirst.Hint.touch.text)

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

    /// Where the title is and where its picture sits in this view, once a frame.
    func update(position: Double, duration: Double, playing: Bool, video: CGRect) {
        stage.update(position: position, duration: duration, playing: playing, video: video)
    }

    /// Fills the screen with the picture or fits it again.
    func setFills(_ fills: Bool) {
        guard fills != self.fills else { return }
        self.fills = fills
        Haptics.light()
        onFill?(fills)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        stage.frame = bounds
        stage.bottomInset = safeAreaInsets.bottom
        if let crease = FoldRegion.division(in: self), FoldRegion.isHorizontal(crease), crease.maxY < bounds.maxY - 80 {
            stage.base = CGRect(x: 0, y: crease.maxY, width: bounds.width, height: bounds.maxY - crease.maxY - safeAreaInsets.bottom)
        } else {
            stage.base = nil
        }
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

    /// Lets go of the keyboard's shortcuts while one of the player's menus is open. A menu can be searched by typing, so over a
    /// first responder it brings the software keyboard up on every device without a real one.
    func menuIs(open: Bool) {
        if open {
            resignFirstResponder()
        } else if window != nil {
            becomeFirstResponder()
        }
    }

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
        if let base = stage.base, base.contains(pan.location(in: self)) { return true }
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
            panInBase = !panIsScroll && stage.base?.contains(gesture.location(in: self)) == true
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
            stage.moveScrub(by: points, over: now - lastMove)
            lastMove = now
        case .ended:
            stage.endScrub(landing: true)
        case .cancelled, .failed:
            stage.endScrub(landing: false)
        default:
            break
        }
    }

    /// The base under a crease is the title laid out end to end: where the finger is, the scrub is.
    private func placeFromBase(_ location: CGPoint) {
        guard let base = stage.base else { return }
        let inset = base.width * 0.06
        let along = Double((location.x - base.minX - inset) / max(base.width - inset * 2, 1))
        stage.placeScrub(at: min(max(along, 0), 1) * duration)
    }

    func beginScrub() {
        tapTask?.cancel()
        stage.beginScrub()
    }

    // MARK: - Taps

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let location = gesture.location(in: self)
        if lastTouchType == .indirectPointer, let place = peekPlace(at: location) {
            stage.land(at: place * duration)
            return
        }
        let area = stage.base.flatMap { $0.contains(location) ? $0 : nil } ?? stage.picture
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

    /// "+30 s" over the side that was tapped, gone a moment later; a run of taps counts up in the same place.
    func showFlash(_ text: String, in zone: PictureTaps.Zone) {
        let along: CGFloat = switch zone {
        case .back: 1.0 / 6
        case .middle: 0.5
        case .ahead: 5.0 / 6
        }
        stage.showFlash(text, along: along)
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
        pointerTask?.cancel()
        keyLink?.invalidate()
        keyLink = nil
        stills = nil
        stage.tearDown()
        removeFromSuperview()
    }
}
