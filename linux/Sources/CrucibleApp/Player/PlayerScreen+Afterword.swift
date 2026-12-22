import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// What the player keeps for rating and reading beside the picture.
@MainActor
final class AfterwordSide {
    /// The model, made once per title so its comments are there when the dock opens again.
    var model: Afterword?
    var dock: AfterwordDock?
    /// How far the dock has come in, from 0 to 1.
    var slide = Animated(0)
    var credits = CreditsWatch()
    /// The next episode, due while the viewer reads; its card comes once the dock has closed.
    var heldOffer: UpNextOffer?
    /// The title ended with nothing after it while the viewer read.
    var holdsEnd = false
    let button = ButtonView(style: .glass, title: AfterwordCopy.open, symbol: Symbol(AfterwordCopy.symbol))

    /// The dock is on screen and staying.
    var isOpen: Bool { dock != nil && slide.target > 0.5 }
}

/// Rating and reading what people say while the picture plays on: a button over the credits, or R any time, slides a dock in and
/// the picture stands beside it, or above it in a tall window. The next episode never starts under someone reading: it is
/// offered in the dock, and its card, or what's next at the end, comes once the dock has closed.
extension PlayerScreen {
    private var afterwordRequest: (api: APIClient, request: PlaybackRequest)? {
        guard case .plex(let api, let item, _) = source else { return nil }
        let request = PlaybackRequest(item: item, queue: run.queue)
        return request.isExtra ? nil : (api, request)
    }

    var canOpenAfterword: Bool { !closed && !isMini && preroll == nil && afterwordRequest != nil }

    /// The model behind the dock, made when the credits start or the dock first opens.
    private func readyAfterword() -> Afterword? {
        if let model = afterword.model { return model }
        guard let (api, request) = afterwordRequest else { return nil }
        let model = Afterword(request: request, api: api)
        model?.isPastCredits = hasReachedCredits
        afterword.model = model
        return model
    }

    private var hasReachedCredits: Bool {
        CreditsWatch.hasReached(absolute: position, duration: duration, creditsStart: upNext?.creditsStartSecs)
    }

    // MARK: At the credits

    /// Follows the playhead into the credits and back out of them.
    func afterwordFollows() {
        guard canOpenAfterword else { return }
        if let step = afterword.credits.moved(inCredits: hasReachedCredits) {
            afterword.model?.isPastCredits = afterword.credits.isInCredits
            if step == .entered, Preferences.creditsAfterword != .off {
                readyAfterword()?.load()
                if Preferences.creditsAfterword == .opens { openAfterword(takingFocus: Theme.current.density == .couch) }
            }
        }
        refreshAfterwordButton()
    }

    /// Rate & Comments over the credits, unless something else is there or the viewer turned it off.
    func refreshAfterwordButton() {
        let shows = Preferences.creditsAfterword != .off && canOpenAfterword && afterword.credits.isInCredits && afterword.dock == nil
            && card == nil && postPlay == nil
        guard afterword.button.isHidden == shows else { return }
        afterword.button.isHidden = !shows
        setNeedsLayout()
    }

    // MARK: The dock

    /// Slides the dock in. One that opens by itself on a desk leaves the keyboard on the picture; R moves it over.
    func openAfterword(takingFocus: Bool = true) {
        guard canOpenAfterword, !afterword.isOpen, let model = readyAfterword() else { return }
        viewerActed()
        holdCard()
        let dock = afterword.dock ?? makeDock(model)
        dock.show(next: afterword.heldOffer)
        afterword.slide.set(1, animation: .spring(response: 0.42, dampingFraction: 0.95))
        refreshAfterwordButton()
        startAnimating()
        setNeedsLayout()
        if takingFocus { window?.focus.focus(dock, animated: false) }
        MidgarLog.notice("Afterword opened scope=\(model.page.scope.rawValue) credits=\(hasReachedCredits)", category: .playback)
    }

    private func makeDock(_ model: Afterword) -> AfterwordDock {
        let dock = AfterwordDock(afterword: model)
        dock.onClose = { [weak self] in self?.closeAfterword() }
        dock.onTogglePause = { [weak self] in self?.togglePause() }
        dock.onViewerActed = { [weak self] in self?.viewerActed() }
        dock.onRatingRefused = { [weak self] in self?.say(AfterwordCopy.couldNotSave, symbol: "exclamationmark.triangle") }
        dock.onPlayNext = { [weak self] in
            guard let self, let offer = afterword.heldOffer else { return }
            viewerActed()
            playNext(offer, byViewer: true)
        }
        afterword.dock = dock
        addSubview(dock)
        return dock
    }

    /// The Up Next card gives way to the dock, which offers the same episode without a countdown.
    private func holdCard() {
        guard let card else { return }
        afterword.heldOffer = card.offer
        card.stopCounting()
        card.removeFromSuperview()
        self.card = nil
    }

    /// Slides the dock out and gives the picture its room back, then what waited comes: the next episode's card with its countdown
    /// from the top, or what's next at the end.
    func closeAfterword(animated: Bool = true) {
        guard afterword.isOpen else { return }
        viewerActed()
        afterword.slide.set(0, animation: animated ? .timed(duration: 0.26, curve: .easeInOut) : nil)
        if afterword.dock?.containsFocus == true || window?.focusedView == nil { window?.focus.focus(postPlay ?? self, animated: false) }
        startAnimating()
        if !afterword.slide.isAnimating { afterwordHasLeft() }
        setNeedsLayout()
    }

    /// The dock is off the screen: it goes, and what the viewer's reading held back happens.
    private func afterwordHasLeft() {
        guard let dock = afterword.dock else { return }
        dock.removeFromSuperview()
        afterword.dock = nil
        let offer = afterword.heldOffer
        let ended = afterword.holdsEnd
        afterword.heldOffer = nil
        afterword.holdsEnd = false
        MidgarLog.notice("Afterword closed nextWaited=\(offer != nil) endWaited=\(ended)", category: .playback)
        if let offer {
            show(offer)
        } else if ended {
            endOfPlayback()
        }
        refreshAfterwordButton()
    }

    /// R: opens the dock, moves the keyboard into one that opened by itself, or closes it.
    func toggleAfterword() {
        guard afterword.isOpen, let dock = afterword.dock else { return openAfterword() }
        if window?.isFocusVisible == true, !dock.containsFocus {
            window?.focus.focus(dock, animated: false)
        } else {
            closeAfterword()
        }
    }

    /// Keeps the next episode for when the viewer has closed the dock, offering it in there meanwhile. False when the card should
    /// come.
    func holdsForAfterword(_ offer: UpNextOffer) -> Bool {
        guard afterword.isOpen else { return false }
        afterword.heldOffer = offer
        afterword.dock?.show(next: offer)
        return true
    }

    /// Keeps the last frame of a title with nothing after it while the viewer reads. False when the player should go on.
    func holdsEndForAfterword() -> Bool {
        guard afterword.isOpen, postPlay == nil else { return false }
        afterword.holdsEnd = true
        return true
    }

    // MARK: Layout

    /// Moves the dock along; true while it is on its way.
    func advanceAfterword(_ dt: Float) -> Bool {
        guard afterword.dock != nil else { return false }
        let moving = afterword.slide.advance(dt)
        setNeedsLayout()
        if !moving, afterword.slide.target < 0.5 { afterwordHasLeft() }
        return moving
    }

    /// What the dock leaves of `stage` to the picture and its controls: the part beside it in a wide window, the part above it in
    /// a tall one, eased as it slides.
    func afterwordStage(in stage: Rect) -> Rect {
        guard let dock = afterword.dock else { return stage }
        let metrics = Theme.current.metrics
        let slide = afterword.slide.value
        if stage.width > stage.height * 1.1 {
            let width = min(max(stage.width * 0.36, metrics.tv(720)), metrics.tv(1120), stage.width * 0.62).rounded()
            dock.frame = Rect(x: (stage.maxX - width * slide).rounded(), y: stage.minY, width: width, height: stage.height)
            return Rect(x: stage.minX, y: stage.minY, width: dock.frame.minX - stage.minX, height: stage.height)
        }
        let picture = min(stage.width * 9 / 16, stage.height * 0.45).rounded()
        let height = stage.height - picture
        dock.frame = Rect(x: stage.minX, y: (stage.maxY - height * slide).rounded(), width: stage.width, height: height)
        return Rect(x: stage.minX, y: stage.minY, width: stage.width, height: dock.frame.minY - stage.minY)
    }

    /// The button beside the skip button, or in its place while there is nothing to skip.
    func layoutAfterwordButton() {
        let button = afterword.button
        let size = button.sizeThatFits(Size(width: 600, height: 200))
        let right = skip.isHidden ? skip.frame.maxX : skip.frame.minX - Theme.current.metrics.tv(20)
        button.frame = Rect(x: right - size.width, y: skip.frame.y, width: size.width, height: size.height)
    }

    /// Whether the pointer is over the dock, where it never hides.
    var pointerIsOverAfterword: Bool {
        guard let dock = afterword.dock, let pointer = window?.pointerLocation else { return false }
        return dock.frameInWindow.contains(pointer)
    }

    /// The player menu's way in, there from the first minute for a viewer who does not wait for the credits.
    func afterwordMenuEntry() -> ContextMenuView.Entry? {
        guard canOpenAfterword else { return nil }
        return .action(ContextMenuView.Action(AfterwordCopy.open, symbol: Symbol(AfterwordCopy.symbol), shortcut: "R", isChecked: afterword.isOpen) { [weak self] in
            self?.toggleAfterword()
        })
    }
}
