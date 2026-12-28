import CrucibleUI
import Foundation
import Kiln

/// How much of the player, measured up from its foot, brings the controls up when the pointer is there.
enum ControlsReach: Int, CaseIterable {
    case lower15 = 15
    case lower25 = 25
    case lower33 = 33
    case lower50 = 50
    case anywhere = 100

    static let standard = ControlsReach.lower25

    /// Whether a pointer `y` points down a player `height` tall is in reach. The controls themselves, from `controlsTop`
    /// down, always are, however little of a small window the reach comes to.
    func contains(y: Float, height: Float, controlsTop: Float) -> Bool {
        guard self != .anywhere else { return true }
        return y >= min(height * (1 - Float(rawValue) / 100), controlsTop)
    }
}

/// Settings › Controls › Show Controls in the Desktop layout: over the rest of the picture the pointer shows only itself for
/// a moment, a click works without bringing the controls, and the controls leave as the pointer moves up out of reach, paused
/// or not. Keys, the wheel and the gamepad bring them wherever the pointer is.
extension PlayerScreen {
    /// Whether the pointer, where it is now, may bring the controls and keep them. A web video's watch bar stands at the top
    /// and comes and goes with the controls, so its strip counts too, as does everything while the pre-roll or the post-play
    /// suggestions cover the picture.
    var pointerIsInReach: Bool {
        guard Theme.current.density == .desk, preroll == nil, postPlay == nil, let location = window?.pointerLocation else { return true }
        let point = convert(location, from: nil)
        if let watchRoom, showsWatchBar, point.y <= watchRoom.toolbar.frame.maxY + Theme.current.metrics.tv(40) { return true }
        return PlayerMouse.reach.contains(y: point.y, height: bounds.height, controlsTop: transport.frame.minY)
    }

    /// The pointer moved over the picture out of reach: shown controls go if it just came from them, and otherwise keep
    /// the rest they have.
    func pointerMovedOutOfReach() {
        let left = pointerWasInReach
        pointerWasInReach = false
        if left, chromeShown, nothingHoldsChrome {
            clearPicture()
        }
        if !chromeShown { glimpsePointer() }
    }

    /// Takes the controls away and keeps them away while the title is paused, until something asks for them.
    private func clearPicture() {
        holdChrome()
        hideChrome()
        pictureIsCleared = true
    }

    /// What a click on the picture shows for itself: the controls in reach, only the pointer out of it.
    func showChromeAfterClick() {
        guard !keepsPictureClear, !pointerIsInReach else { return showChrome(autoHide: true) }
        guard !chromeShown else { return showChrome(autoHide: true) }
        pictureIsCleared = true
        glimpsePointer()
    }

    /// Shows the pointer without the controls until it has rested for as long as they would.
    func glimpsePointer() {
        pointerAwake = true
        window?.setCursor(.default)
        pointerRest?.cancel()
        pointerRest = Task { [weak self] in
            try? await Task.sleep(for: Self.chromeRest)
            guard !Task.isCancelled, let self, self.pointerAwake, !self.chromeShown, !self.isMini, self.preroll == nil, self.postPlay == nil,
                  self.pictureFirst?.press == nil
            else { return }
            self.pointerAwake = false
            self.restingPointer = self.window?.pointerLocation
            if !self.pointerIsOverAfterword { self.window?.setCursor(.hidden) }
        }
    }
}
