import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// Picture First with a pointer, a keyboard, a Pencil and VoiceOver: the parts of `PictureFirstSurface` that a desk or an
/// iPad on a stand brings, beside the touches the surface itself takes.
extension PictureFirstSurface {
    // MARK: - A pointer

    /// Where along the title a pointer at `location` reads, when it rests at the hairline.
    func peekPlace(at location: CGPoint) -> Double? {
        guard duration > 0, glide == nil else { return nil }
        let picture = video.isEmpty ? bounds : video
        let line = timelineLine
        guard location.y >= line - Self.peekReach, location.y <= max(line + Self.peekReach, picture.maxY),
              location.x >= picture.minX, location.x <= picture.maxX else { return nil }
        return Double((location.x - picture.minX) / max(picture.width, 1))
    }

    private var timelineLine: CGFloat {
        if let base { return base.minY + base.height * 0.42 }
        let spot = QuietReadout.spot(room: Self.box(bounds), picture: Self.box(video.isEmpty ? bounds : video), bottomInset: Double(safeAreaInsets.bottom))
        return CGFloat(spot.line)
    }

    @objc func hovered(_ gesture: UIHoverGestureRecognizer) {
        showPointer()
        let location = gesture.location(in: self)
        guard gesture.state == .began || gesture.state == .changed, let place = peekPlace(at: location) else {
            guard peek != nil else { return }
            peek = nil
            if isPlaying { lingerReadout() } else { showResting() }
            return
        }
        peek = place
        lingerTask?.cancel()
        let seconds = place * duration
        timeline.show(place: place, time: Formatters.timestamp(seconds), detail: PictureFirst.shift(seconds - position), origin: position / duration)
        timeline.setShown(true)
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        pointerShown ? nil : UIPointerStyle.hidden()
    }

    /// The pointer shows while it moves and hides over the picture once it rests.
    private func showPointer() {
        if !pointerShown {
            pointerShown = true
            pointer?.invalidate()
        }
        pointerTask?.cancel()
        pointerTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled, let self, peek == nil else { return }
            pointerShown = false
            pointer?.invalidate()
        }
    }

    // MARK: - The menu

    nonisolated func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        MainActor.assumeIsolated {
            guard glide == nil, let menu else { return nil }
            menuAnchor.center = location
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu() }
        }
    }

    nonisolated func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configuration: UIContextMenuConfiguration,
        highlightPreviewForItemWithIdentifier identifier: any NSCopying
    ) -> UITargetedPreview? {
        MainActor.assumeIsolated { anchorPreview() }
    }

    nonisolated func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configuration: UIContextMenuConfiguration,
        dismissalPreviewForItemWithIdentifier identifier: any NSCopying
    ) -> UITargetedPreview? {
        MainActor.assumeIsolated { anchorPreview() }
    }

    /// The menu grows from a point under the finger rather than lifting the whole picture.
    private func anchorPreview() -> UITargetedPreview {
        let parameters = UIPreviewParameters()
        parameters.backgroundColor = .clear
        return UITargetedPreview(view: menuAnchor, parameters: parameters)
    }

    // MARK: - Keys

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses {
            guard let key = press.key, handle(key) else {
                unhandled.insert(press)
                continue
            }
        }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.key?.keyCode == .keyboardJ || $0.key?.keyCode == .keyboardL }), heldKey != nil {
            stopKeyScan()
        }
        super.pressesEnded(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if heldKey != nil { stopKeyScan() }
        super.pressesCancelled(presses, with: event)
    }

    /// Space and K play and pause, the arrows skip (with Shift a second), J and L scan back and ahead while held, the digits
    /// go to a tenth of the title, comma and period step a frame's worth while paused, and F fills the screen.
    private func handle(_ key: UIKey) -> Bool {
        let modifiers = key.modifierFlags.intersection([.command, .control, .alternate])
        guard modifiers.isEmpty else { return false }
        let shifted = key.modifierFlags.contains(.shift)
        switch key.keyCode {
        case .keyboardSpacebar, .keyboardK:
            togglePlayback()
        case .keyboardLeftArrow:
            shifted ? onMove?(-1) : skipFromKey(.back)
        case .keyboardRightArrow:
            shifted ? onMove?(1) : skipFromKey(.forward)
        case .keyboardJ:
            startKeyScan(forward: false)
        case .keyboardL:
            startKeyScan(forward: true)
        case .keyboardComma:
            guard !isPlaying else { return false }
            onMove?(-1.0 / 24)
        case .keyboardPeriod:
            guard !isPlaying else { return false }
            onMove?(1.0 / 24)
        case .keyboardF:
            setFills(!fills)
        default:
            guard let tenth = Self.tenth(key.keyCode) else { return false }
            land(at: Double(tenth) / 10 * duration)
        }
        return true
    }

    private static func tenth(_ code: UIKeyboardHIDUsage) -> Int? {
        let digits: [UIKeyboardHIDUsage] = [.keyboard0, .keyboard1, .keyboard2, .keyboard3, .keyboard4,
                                            .keyboard5, .keyboard6, .keyboard7, .keyboard8, .keyboard9]
        return digits.firstIndex(of: code)
    }

    private func skipFromKey(_ direction: SkipRule.Direction) {
        onSkip?(direction)
        let seconds = direction == .back ? -Preferences.skipBackSeconds : Preferences.skipForwardSeconds
        showFlash(PictureFirst.skipped(seconds), in: direction == .back ? .back : .ahead)
        timeline.setShown(true)
        showResting()
        lingerReadout()
    }

    /// J or L held: the scrub runs on its own, slowly at first and then faster, until the key comes up and it lands.
    private func startKeyScan(forward: Bool) {
        guard heldKey == nil, duration > 0 else { return }
        heldKey = (forward, CACurrentMediaTime())
        beginScrub()
        let link = CADisplayLink(target: self, selector: #selector(keyScanTicked(_:)))
        link.add(to: .main, forMode: .common)
        keyLink = link
    }

    @objc private func keyScanTicked(_ link: CADisplayLink) {
        guard let heldKey, var glide else { return stopKeyScan() }
        let held = CACurrentMediaTime() - heldKey.began
        let speed = ScrubGlide.holdSpeed(held: held, duration: duration)
        glide.place(at: glide.target + (heldKey.forward ? speed : -speed) * (link.targetTimestamp - link.timestamp))
        self.glide = glide
        render()
    }

    private func stopKeyScan() {
        keyLink?.invalidate()
        keyLink = nil
        heldKey = nil
        endScrub(landing: true)
    }

    // MARK: - VoiceOver

    override var accessibilityLabel: String? {
        get { PictureFirst.title }
        set {}
    }

    override var accessibilityHint: String? {
        get { String(localized: "Swipe up or down to skip. Double-tap to play or pause.", comment: "VoiceOver hint of the Picture First player") }
        set {}
    }

    override func accessibilityIncrement() {
        onSkip?(.forward)
    }

    override func accessibilityDecrement() {
        onSkip?(.back)
    }

    override func accessibilityActivate() -> Bool {
        togglePlayback()
        return true
    }

    override var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get {
            [
                UIAccessibilityCustomAction(name: PictureFirst.leave) { [weak self] _ in
                    self?.onLeave?()
                    return true
                },
                UIAccessibilityCustomAction(name: String(localized: "Close Player")) { [weak self] _ in
                    self?.onClose?()
                    return true
                },
            ]
        }
        set {}
    }
}

#if DEBUG
extension PictureFirstSurface {
    /// A slide with no finger, for a debug walk: `points` across the picture over `seconds`, in sixtieths, then let go.
    func debugSlide(points: Double, over seconds: Double) async {
        beginScrub()
        let steps = max(Int(seconds * 60), 1)
        for _ in 0..<steps {
            moveScrub(by: points / Double(steps), over: seconds / Double(steps))
            try? await Task.sleep(for: .milliseconds(16))
        }
        endScrub(landing: true)
    }

    /// A tap at `along` the picture's width (0 to 1), for a debug walk.
    func debugTap(along: Double) {
        let area = video.isEmpty ? bounds : video
        let zone = PictureTaps.zone(x: along * Double(area.width), width: Double(area.width))
        act(on: taps.tap(zone, at: CACurrentMediaTime()), zone: zone)
    }

    var debugIsScrubbing: Bool { glide != nil }
}
#endif

/// A Pencil's squeeze, or its double tap, plays and pauses: the hand that holds the Pencil does not have to put it down.
@available(iOS 17.5, *)
@MainActor
final class PencilPlayPause: NSObject, UIPencilInteractionDelegate {
    let interaction: UIPencilInteraction
    private let toggle: () -> Void

    init(toggle: @escaping () -> Void) {
        self.toggle = toggle
        interaction = UIPencilInteraction()
        super.init()
        interaction.delegate = self
    }

    nonisolated func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        MainActor.assumeIsolated {
            guard squeeze.phase == .ended else { return }
            toggle()
        }
    }

    nonisolated func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        MainActor.assumeIsolated { toggle() }
    }
}
