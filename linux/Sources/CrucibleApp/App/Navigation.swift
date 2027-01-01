import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// A screen in a navigation stack: a full-size view that knows when it shows and hides, and whether the tab bar floats
/// over it.
@MainActor
class ScreenView: View {
    weak var navigation: NavigationView?

    /// Whether the tab bar stays over this screen (root screens) or slides away (pushed ones keep it reachable by
    /// moving up).
    var showsTabBar: Bool { true }

    func screenDidAppear() {}
    func screenWillDisappear() {}

    /// Escape on this screen: return true to keep it (a search field clearing its text first).
    func handleBack() -> Bool { false }
}

/// A stack of screens with the tvOS push: the new screen fades in as it settles from a little to the right, the old one
/// fades out; popping runs it backwards. Focus moves to the new screen's preferred view, and returns to where it was on
/// the screen below when popped. Screens Back popped wait for Forward (Alt+Right, the mouse's forward button) until a new
/// screen is pushed.
@MainActor
final class NavigationView: View {
    private(set) var screens: [ScreenView] = []
    private var transition = Animated(1)
    private var outgoing: ScreenView?
    private var direction: Float = 1
    private var focusMemory: [ObjectIdentifier: View] = [:]
    private var forwardScreens: [ScreenView] = []

    var top: ScreenView? { screens.last }
    /// Whether Forward has a screen Back popped to bring back.
    var canGoForward: Bool { !forwardScreens.isEmpty }
    var onChange: (() -> Void)?

    init(root: ScreenView) {
        super.init()
        push(root, animated: false)
    }

    /// Pushes `screen`, unless a menu or an alert is up over the window: what opened it waits for that to close
    /// (`TVNavigation`'s guard), so a slow load finishing under a menu does not change the screen behind it.
    func push(_ screen: ScreenView, animated: Bool = true) {
        guard window?.isUnderModal != true || isInModal else {
            MidgarLog.notice("Push of \(type(of: screen)) refused under a menu or alert", category: .lifecycle)
            return
        }
        forwardScreens.removeAll()
        show(screen, animated: animated)
    }

    /// Whether these screens are themselves what stands over the window (signing in to a server to move house to).
    private var isInModal: Bool { sequence(first: self as View, next: \.superview).contains(where: \.isFocusScope) }

    /// The screen leaving during a transition takes no pointer input, so a second click on what is fading out cannot open
    /// something again.
    override func hitTest(_ point: Point) -> View? {
        guard let outgoing, !isHidden, alpha > 0.01 else { return super.hitTest(point) }
        for subview in subviews.reversed() where subview !== outgoing {
            if let hit = subview.hitTest(subview.transformToSuperview.inverted.apply(point)) { return hit }
        }
        return nil
    }

    /// Puts `screen` in place of the top one, so Back from it skips the one it replaced.
    func replaceTop(with screen: ScreenView, animated: Bool = true) {
        forwardScreens.removeAll()
        guard screens.count > 1, let leaving = screens.popLast() else {
            show(screen, animated: animated)
            return
        }
        leaving.screenWillDisappear()
        screen.navigation = self
        screens.append(screen)
        addSubview(screen)
        screen.frame = bounds
        begin(from: leaving, forward: true, animated: animated)
        window?.focus.focus(screen, animated: false)
        screen.screenDidAppear()
        settleFocus(on: screen, coming: leaving)
        onChange?()
    }

    /// Re-pushes the screen Back last popped, as it was.
    @discardableResult
    func goForward() -> Bool {
        guard let screen = forwardScreens.popLast() else { return false }
        show(screen, animated: true)
        return true
    }

    private func show(_ screen: ScreenView, animated: Bool) {
        if let current = screens.last {
            if let focused = window?.focusedView, focused.isDescendant(of: current) { focusMemory[ObjectIdentifier(current)] = focused }
            current.screenWillDisappear()
        }
        screen.navigation = self
        screens.append(screen)
        addSubview(screen)
        screen.frame = bounds
        let previous = screens.count > 1 ? screens[screens.count - 2] : nil
        begin(from: previous, forward: true, animated: animated)
        window?.focus.focus(screen, animated: false)
        screen.screenDidAppear()
        settleFocus(on: screen, coming: previous)
        onChange?()
    }

    /// A screen that fills itself in `screenDidAppear` had nothing to focus a moment before; focus still on the screen it
    /// covers (or nowhere) moves in now, while focus the screen placed itself, or an alert it raised, stays.
    private func settleFocus(on screen: ScreenView, coming previous: ScreenView?) {
        guard let window else { return }
        if let focused = window.focusedView {
            guard let previous, focused.isDescendant(of: previous) else { return }
        }
        window.focus.focus(screen, animated: false)
    }

    @discardableResult
    func pop(animated: Bool = true) -> Bool {
        guard screens.count > 1, let leaving = screens.popLast() else { return false }
        leaving.screenWillDisappear()
        forwardScreens.append(leaving)
        let revealed = screens[screens.count - 1]
        revealed.isHidden = false
        begin(from: leaving, forward: false, animated: animated)
        if let remembered = focusMemory.removeValue(forKey: ObjectIdentifier(revealed)), remembered.isDescendant(of: revealed) {
            window?.focus.focus(remembered, animated: false)
        } else {
            window?.focus.focus(revealed, animated: false)
        }
        revealed.screenDidAppear()
        onChange?()
        return true
    }

    func popToRoot() {
        while screens.count > 1 { pop(animated: screens.count == 2) }
        forwardScreens.removeAll()
    }

    private func begin(from previous: ScreenView?, forward: Bool, animated: Bool) {
        settleOutgoing(before: previous)
        outgoing = previous
        direction = forward ? 1 : -1
        if animated && previous != nil {
            transition.reset(0)
            transition.set(1, animation: .timed(duration: 0.32, curve: .easeOut))
            startAnimating()
        } else {
            transition.reset(1)
            finish()
        }
        apply()
    }

    /// A transition starting while another runs: the screen the running one was leaving is hidden (or dropped once it is no
    /// longer in the stack), so two pushes in quick succession (Ctrl+comma, then Return) leave nothing of the first screen
    /// on show for the focus to wander into. A screen coming back to the top keeps showing.
    private func settleOutgoing(before next: ScreenView?) {
        guard let outgoing, outgoing !== next else { return }
        if outgoing !== screens.last {
            if screens.contains(where: { $0 === outgoing }) {
                outgoing.isHidden = true
            } else {
                outgoing.removeFromSuperview()
            }
        }
        outgoing.alpha = 1
        outgoing.translation = .zero
    }

    private func finish() {
        guard let outgoing else { return }
        handFocus(from: outgoing)
        if screens.contains(where: { $0 === outgoing }) {
            outgoing.isHidden = true
        } else {
            outgoing.removeFromSuperview()
        }
        outgoing.alpha = 1
        outgoing.translation = .zero
        self.outgoing = nil
    }

    /// Focus still on the screen a transition leaves (the new one had nothing to focus when it came, as a page opened from a
    /// link while it loads) goes to what the top screen prefers now, before the old one hides, instead of to whatever of
    /// the new screen happens to sit nearest the view it held.
    private func handFocus(from outgoing: ScreenView) {
        guard let window, let focused = window.focusedView, focused.isDescendant(of: outgoing),
              let top = screens.last, top !== outgoing else { return }
        window.focus.focus(top, animated: false)
    }

    private func apply() {
        let shift = Theme.current.metrics.tv(80)
        let t = transition.value
        if let top = screens.last {
            top.alpha = direction > 0 ? t : 1
            top.translation = direction > 0 ? Point(x: (1 - t) * shift, y: 0) : .zero
        }
        if let outgoing {
            outgoing.alpha = direction > 0 ? 1 - t : 1 - t
            outgoing.translation = direction > 0 ? Point(x: -t * shift * 0.3, y: 0) : Point(x: t * shift, y: 0)
            if direction < 0, let top = screens.last {
                top.alpha = t
                top.translation = Point(x: -(1 - t) * shift * 0.3, y: 0)
            }
        }
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = transition.advance(dt)
        apply()
        if !moving { finish() }
        setNeedsDisplay()
        return moving
    }

    override var preferredFocusView: View? { screens.last }

    override func layoutSubviews() {
        for screen in screens { screen.frame = bounds }
        outgoing?.frame = bounds
    }
}
