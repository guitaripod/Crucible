import CrucibleCore
import CrucibleDesign
import CrucibleMedia
@preconcurrency import UIKit

/// The scene as a strip of frames with the clip marked on it. Its two handles move the ends, the grip above it moves the whole
/// clip, and a drag anywhere else moves through the scene. Resting on a handle or the strip spreads the seconds around the finger
/// out, for a cut on the frame.
@MainActor
final class ClipTimelineView: UIControl {
    enum Grab: Equatable {
        case start
        case end
        case whole
        case playhead
    }

    /// A finger is on `grab` and points at `seconds`. Answers what the move ran into.
    var onMove: ((Grab, _ seconds: Double) -> ClipTrim.Stop?)?
    var onGrab: ((Grab) -> Void)?
    var onRelease: ((Grab) -> Void)?
    /// The frame to show for a moment the scene has none for yet.
    var standIn: ((Double) -> UIImage?)?

    static let height: CGFloat = 88

    private static let gripHeight: CGFloat = 26
    private static let handleWidth: CGFloat = 16
    private static let reach: CGFloat = 30
    private static let edge: CGFloat = 3
    private static let spread = 10.0
    private static let rest: Duration = .milliseconds(420)
    private static let still: CGFloat = 5

    private let strip = UIView()
    private var tiles: [CALayer] = []
    private let shadeBefore = CALayer()
    private let shadeAfter = CALayer()
    private let frameTop = CALayer()
    private let frameBottom = CALayer()
    private let startHandle = ClipHandleView(isStart: true)
    private let endHandle = ClipHandleView(isStart: false)
    private let grip = ClipGripView()
    private let playhead = UIView()

    private var scene: ClosedRange<Double> = 0...60
    private var visible: ClosedRange<Double> = 0...60
    private var trim = ClipTrim(pausedAt: 0, in: 0...60)
    private var position = 0.0
    private var thumbs: [ClipThumb] = []

    private(set) var grab: Grab?
    private var grabOffset: CGFloat = 0
    private var restTask: Task<Void, Never>?
    private var restX: CGFloat = 0
    private var lastStop: ClipTrim.Stop?
    private let tick = UIImpactFeedbackGenerator(style: .rigid)

    private var isSpread: Bool { visible != scene }

    override init(frame: CGRect) {
        super.init(frame: frame)
        accessibilityIdentifier = "clip.timeline"
        strip.isUserInteractionEnabled = false
        strip.clipsToBounds = true
        strip.layer.cornerRadius = 8
        strip.layer.cornerCurve = .continuous
        strip.backgroundColor = UIColor(white: 0.13, alpha: 1)
        addSubview(strip)
        for shade in [shadeBefore, shadeAfter] {
            shade.backgroundColor = UIColor.black.withAlphaComponent(0.58).cgColor
            shade.zPosition = 1
            strip.layer.addSublayer(shade)
        }
        for bar in [frameTop, frameBottom] {
            bar.backgroundColor = UIColor(hex: 0xFF9F0A).cgColor
            layer.addSublayer(bar)
        }
        playhead.backgroundColor = .white
        playhead.layer.cornerRadius = 1.5
        playhead.layer.shadowColor = UIColor.black.cgColor
        playhead.layer.shadowOpacity = 0.5
        playhead.layer.shadowRadius = 2
        playhead.layer.shadowOffset = .zero
        for view in [startHandle, endHandle, playhead, grip] as [UIView] {
            view.isUserInteractionEnabled = false
            addSubview(view)
        }
        buildAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: Self.height) }

    // MARK: - What it shows

    func show(scene: ClosedRange<Double>) {
        self.scene = scene
        visible = scene
        dress()
        arrange()
    }

    func show(trim: ClipTrim) {
        self.trim = trim
        arrange()
    }

    func show(position: Double) {
        self.position = position
        placePlayhead()
    }

    func show(thumbs: [ClipThumb]) {
        self.thumbs = thumbs
        dress()
    }

    /// Looks again for frames that were not there before.
    func refreshStandIns() { dress() }

    // MARK: - Layout

    private var stripFrame: CGRect {
        CGRect(x: Self.handleWidth, y: Self.gripHeight + 4, width: max(bounds.width - Self.handleWidth * 2, 1), height: max(bounds.height - Self.gripHeight - 4, 1))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        strip.frame = stripFrame
        layTiles()
        CATransaction.commit()
        arrange()
    }

    private func layTiles() {
        let size = strip.bounds.size
        let wanted = max(Int((size.width / (size.height * 0.85)).rounded()), 1)
        if tiles.count != wanted {
            tiles.forEach { $0.removeFromSuperlayer() }
            tiles = (0..<wanted).map { _ in
                let tile = CALayer()
                tile.contentsGravity = .resizeAspectFill
                tile.masksToBounds = true
                strip.layer.addSublayer(tile)
                return tile
            }
        }
        let width = size.width / CGFloat(wanted)
        for (index, tile) in tiles.enumerated() {
            tile.frame = CGRect(x: CGFloat(index) * width, y: 0, width: width + 0.5, height: size.height)
        }
        dress()
    }

    /// Gives every tile the frame nearest to the middle of the time it stands for.
    private func dress() {
        guard !tiles.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let length = (visible.upperBound - visible.lowerBound) / Double(tiles.count)
        for (index, tile) in tiles.enumerated() {
            let moment = visible.lowerBound + (Double(index) + 0.5) * length
            if let thumb = nearest(to: moment), abs(thumb.seconds - moment) < max(length, 1) {
                tile.contents = thumb.image
            } else if let image = standIn?(moment)?.cgImage {
                tile.contents = image
            } else if thumbs.isEmpty {
                continue
            } else {
                tile.contents = nil
            }
        }
        CATransaction.commit()
    }

    /// The thumb nearest to `moment`, found by halving, since this is asked for every tile while the strip spreads out.
    private func nearest(to moment: Double) -> ClipThumb? {
        guard !thumbs.isEmpty else { return nil }
        var (low, high) = (0, thumbs.count)
        while low < high {
            let middle = (low + high) / 2
            if thumbs[middle].seconds < moment { low = middle + 1 } else { high = middle }
        }
        let after = low < thumbs.count ? thumbs[low] : nil
        let before = low > 0 ? thumbs[low - 1] : nil
        guard let after, let before else { return after ?? before }
        return after.seconds - moment < moment - before.seconds ? after : before
    }

    private func x(at seconds: Double) -> CGFloat {
        let span = max(visible.upperBound - visible.lowerBound, 0.001)
        return stripFrame.minX + CGFloat((seconds - visible.lowerBound) / span) * stripFrame.width
    }

    private func seconds(at x: CGFloat) -> Double {
        visible.lowerBound + Double((x - stripFrame.minX) / stripFrame.width) * (visible.upperBound - visible.lowerBound)
    }

    private func arrange() {
        guard bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let strip = stripFrame
        let limits = (strip.minX - Self.handleWidth)...(strip.maxX + Self.handleWidth)
        let start = min(max(x(at: trim.start), limits.lowerBound - 40), limits.upperBound + 40)
        let end = min(max(x(at: trim.end), limits.lowerBound - 40), limits.upperBound + 40)
        startHandle.frame = CGRect(x: start - Self.handleWidth, y: strip.minY, width: Self.handleWidth, height: strip.height)
        endHandle.frame = CGRect(x: end, y: strip.minY, width: Self.handleWidth, height: strip.height)
        startHandle.alpha = limits.contains(start) ? 1 : 0
        endHandle.alpha = limits.contains(end) ? 1 : 0
        let (left, right) = (max(start, strip.minX), min(end, strip.maxX))
        frameTop.frame = CGRect(x: left, y: strip.minY, width: max(right - left, 0), height: Self.edge)
        frameBottom.frame = CGRect(x: left, y: strip.maxY - Self.edge, width: max(right - left, 0), height: Self.edge)
        shadeBefore.frame = CGRect(x: 0, y: 0, width: max(left - strip.minX, 0), height: strip.height)
        shadeAfter.frame = CGRect(x: right - strip.minX, y: 0, width: max(strip.maxX - right, 0), height: strip.height)
        grip.show(length: trim.length)
        let size = CGSize(width: max(grip.intrinsicContentSize.width, 44), height: Self.gripHeight)
        let middle = min(max((start + end) / 2, size.width / 2), max(bounds.width - size.width / 2, size.width / 2))
        grip.frame = CGRect(x: middle - size.width / 2, y: 0, width: size.width, height: size.height)
        CATransaction.commit()
        placePlayhead()
    }

    private func placePlayhead() {
        let strip = stripFrame
        let place = x(at: position)
        playhead.alpha = place >= strip.minX - 1 && place <= strip.maxX + 1 && grab != .start && grab != .end ? 1 : 0
        playhead.frame = CGRect(x: min(max(place, strip.minX), strip.maxX) - 1.5, y: strip.minY - 3, width: 3, height: strip.height + 6)
    }

    // MARK: - Touch

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { bounds.insetBy(dx: -12, dy: -8).contains(point) }

    /// What a finger at `point` takes hold of. A handle reaches further outside the clip than into it, so a short clip can still be
    /// moved through.
    private func target(at point: CGPoint) -> Grab {
        if point.y < Self.gripHeight + 2, abs(point.x - grip.frame.midX) < max(grip.frame.width / 2 + 14, 40) { return .whole }
        let inner = min(Self.reach * 0.6, max((endHandle.frame.minX - startHandle.frame.maxX) / 3, 4))
        let nearStart = point.x > startHandle.frame.minX - Self.reach && point.x < startHandle.frame.maxX + inner
        let nearEnd = point.x > endHandle.frame.minX - inner && point.x < endHandle.frame.maxX + Self.reach
        switch (nearStart && startHandle.alpha > 0, nearEnd && endHandle.alpha > 0) {
        case (true, true): return abs(point.x - startHandle.frame.midX) < abs(point.x - endHandle.frame.midX) ? .start : .end
        case (true, false): return .start
        case (false, true): return .end
        case (false, false): return .playhead
        }
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        let point = touch.location(in: self)
        let target = target(at: point)
        grab = target
        lastStop = nil
        grabOffset = switch target {
        case .start, .whole: point.x - x(at: trim.start)
        case .end: point.x - x(at: trim.end)
        case .playhead: 0
        }
        tick.prepare()
        Haptics.selection()
        onGrab?(target)
        mark(target, held: true)
        if target == .playhead { move(to: point.x) } else { placePlayhead() }
        waitForRest(at: point.x)
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        let x = touch.preciseLocation(in: self).x
        move(to: x)
        if abs(x - restX) > Self.still { waitForRest(at: x) }
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) { release() }

    override func cancelTracking(with event: UIEvent?) { release() }

    /// The strip lies in a scroll view on a short window; a drag along it is never that view's.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool { false }

    private func move(to x: CGFloat) {
        guard let grab else { return }
        let stop = onMove?(grab, seconds(at: x - grabOffset))
        if let stop, stop != lastStop { tick.impactOccurred() }
        lastStop = stop
    }

    private func release() {
        restTask?.cancel()
        guard let released = grab else { return }
        grab = nil
        mark(released, held: false)
        if isSpread { setVisible(scene) }
        onRelease?(released)
        placePlayhead()
    }

    private func mark(_ grab: Grab, held: Bool) {
        let view: UIView? = switch grab {
        case .start: startHandle
        case .end: endHandle
        case .whole: grip
        case .playhead: nil
        }
        guard let view, !UIAccessibility.isReduceMotionEnabled else { return }
        UIView.animate(withDuration: 0.25, delay: 0, usingSpringWithDamping: 0.7, initialSpringVelocity: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            view.transform = held ? CGAffineTransform(scaleX: 1.12, y: 1.06) : .identity
        }
    }

    // MARK: - Spreading out

    private func waitForRest(at x: CGFloat) {
        restX = x
        restTask?.cancel()
        guard !isSpread, grab != .whole, scene.upperBound - scene.lowerBound > Self.spread * 1.5 else { return }
        restTask = Task { [weak self] in
            try? await Task.sleep(for: Self.rest)
            guard !Task.isCancelled else { return }
            self?.spreadOut()
        }
    }

    /// Shows ten seconds on the whole strip, with the moment under the finger staying under it.
    private func spreadOut() {
        guard let grab, !isSpread else { return }
        let held = switch grab {
        case .start: trim.start
        case .end: trim.end
        case .whole, .playhead: position
        }
        let along = Double(min(max((x(at: held) - stripFrame.minX) / stripFrame.width, 0), 1))
        let lower = held - along * Self.spread
        Haptics.medium()
        setVisible(lower...(lower + Self.spread))
    }

    private func setVisible(_ range: ClosedRange<Double>) {
        let isAnimated = !UIAccessibility.isReduceMotionEnabled
        if isAnimated, let old = strip.snapshotView(afterScreenUpdates: false) {
            old.frame = strip.bounds
            strip.addSubview(old)
            UIView.animate(withDuration: 0.22) { old.alpha = 0 } completion: { _ in old.removeFromSuperview() }
        }
        visible = range
        dress()
        arrange()
    }

    // MARK: - VoiceOver

    private func buildAccessibility() {
        let step = 0.5
        let parts: [(String, String, Grab, @MainActor (ClipTrim) -> Double, UIView)] = [
            (ClipStudioCopy.start, "clip.start", .start, { $0.start }, startHandle),
            (ClipStudioCopy.end, "clip.end", .end, { $0.end }, endHandle),
            (ClipStudioCopy.whole, "clip.whole", .whole, { $0.start }, grip),
        ]
        accessibilityElements = parts.map { label, identifier, grab, place, view in
            let element = ClipAdjustable(accessibilityContainer: self)
            element.accessibilityLabel = label
            element.accessibilityIdentifier = identifier
            element.accessibilityTraits = .adjustable
            element.frame = { [weak view] in view.map { UIAccessibility.convertToScreenCoordinates($0.bounds.insetBy(dx: -10, dy: 0), in: $0) } ?? .zero }
            element.value = { [weak self] in
                guard let self else { return "" }
                return grab == .whole ? ClipStudioCopy.length(trim.length) : ClipStudioCopy.length(place(trim))
            }
            element.adjust = { [weak self] direction in
                guard let self else { return }
                onGrab?(grab)
                _ = onMove?(grab, place(trim) + direction * step)
                onRelease?(grab)
            }
            return element
        }
    }
}

/// A part of the timeline VoiceOver can move with a swipe.
private final class ClipAdjustable: UIAccessibilityElement {
    var frame: (@MainActor () -> CGRect)?
    var value: (@MainActor () -> String)?
    var adjust: (@MainActor (Double) -> Void)?

    override var accessibilityFrame: CGRect {
        get { MainActor.assumeIsolated { frame?() ?? .zero } }
        set {}
    }

    override var accessibilityValue: String? {
        get { MainActor.assumeIsolated { value?() } }
        set {}
    }

    override func accessibilityIncrement() { MainActor.assumeIsolated { adjust?(1) } }
    override func accessibilityDecrement() { MainActor.assumeIsolated { adjust?(-1) } }
}

/// One end of the clip on the timeline.
@MainActor
private final class ClipHandleView: UIView {
    private let notch = UIView()

    init(isStart: Bool) {
        super.init(frame: .zero)
        backgroundColor = UIColor(hex: 0xFF9F0A)
        layer.cornerRadius = 8
        layer.cornerCurve = .continuous
        layer.maskedCorners = isStart ? [.layerMinXMinYCorner, .layerMinXMaxYCorner] : [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        notch.backgroundColor = UIColor(hex: 0x1B1204)
        notch.layer.cornerRadius = 1.5
        addSubview(notch)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        notch.frame = CGRect(x: bounds.midX - 1.5, y: bounds.midY - 9, width: 3, height: 18)
    }
}

/// How long the clip is, in a grip that moves all of it.
@MainActor
private final class ClipGripView: UIView {
    private let label = UILabel()
    private let arrows = UIImageView(image: UIImage(systemName: "arrow.left.and.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)))
    private let row = UIStackView()

    init() {
        super.init(frame: .zero)
        backgroundColor = UIColor(hex: 0xFF9F0A)
        layer.cornerRadius = 11
        layer.cornerCurve = .continuous
        label.font = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .bold)
        label.textColor = UIColor(hex: 0x1B1204)
        arrows.tintColor = UIColor(hex: 0x1B1204).withAlphaComponent(0.7)
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 5
        row.addArrangedSubview(arrows)
        row.addArrangedSubview(label)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize {
        CGSize(width: label.intrinsicContentSize.width + arrows.intrinsicContentSize.width + 5 + 20, height: 22)
    }

    func show(length: Double) {
        let text = ClipStudioCopy.length(length)
        guard label.text != text else { return }
        label.text = text
    }
}
