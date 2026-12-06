import CrucibleCore
import CrucibleDesign
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// The sidebar of a phone: a panel of glass a swipe to the right pulls over Home, from the screen's left edge or from
/// anywhere on Home that has nothing of its own to scroll that way, and that Home's sidebar button opens too.
///
/// The panel follows the finger point for point, gives way with growing resistance past open, and leaves the finger at
/// the finger's own speed on a spring, so a flick throws it and a slow drag sets it down; a touch catches it in flight.
/// It lands with a thud as hard as it was thrown. A swipe back, a tap beside it, a row or VoiceOver's escape shuts it.
/// Only a window too narrow for the system's sidebar has it.
@MainActor
final class HomeSidebar: NSObject {
    private unowned let host: TabBarController
    private let home: UINavigationController
    private let libraries: [LibrarySection]
    private let edgePan = UIScreenEdgePanGestureRecognizer()
    private let pan = UIPanGestureRecognizer()
    private var overlay: SidebarOverlayView?
    private var animator: UIViewPropertyAnimator?
    private var landing: Task<Void, Never>?
    private var place: CGFloat = 0
    private var takenAt: CGFloat = 0
    private var isDragging = false
    /// Whether the panel is anywhere but shut and at rest. The overlay itself is never hidden: shut, it sits past the
    /// screen's edge already drawn, so a swipe has nothing to draw before its first frame.
    private var isShown = false
    private weak var touched: UIView?
    /// Whether the panel is open or on its way there.
    private(set) var headsOpen = false

    init(host: TabBarController, home: UINavigationController, libraries: [LibrarySection]) {
        self.host = host
        self.home = home
        self.libraries = libraries
        super.init()
    }

    /// Starts listening for the swipe that opens the sidebar.
    func install() {
        edgePan.edges = .left
        for recognizer in [edgePan, pan] {
            recognizer.addTarget(self, action: #selector(dragged(_:)))
            recognizer.delegate = self
            recognizer.maximumNumberOfTouches = 1
            host.view.addGestureRecognizer(recognizer)
        }
    }

    /// Whether this window has the sidebar at all: one wide enough has the system's instead.
    var isAvailable: Bool {
        host.traitCollection.horizontalSizeClass == .compact
    }

    /// Builds the panel ahead of the first swipe, so that swipe has nothing to wait for.
    func warm() {
        guard isAvailable, overlay == nil else { return }
        _ = makeOverlay()
    }

    func toggle() {
        headsOpen ? close() : open()
    }

    func open() {
        guard isShown || canOpen else { return }
        _ = bringUp()
        Haptics.readyThud()
        settle(open: true, velocity: 0)
    }

    func close(animated: Bool = true) {
        guard isShown else { return }
        if animated {
            settle(open: false, velocity: 0)
        } else {
            shutNow()
        }
    }

    /// The window is going somewhere the sidebar did not send it, so an open panel is gone at once.
    func leave() {
        guard isShown, headsOpen else { return }
        shutNow()
    }

    /// The window changed width: one that now has the system's sidebar loses this one.
    func widthChanged() {
        guard !isAvailable, isShown else { return }
        shutNow()
    }

    // MARK: - Where it can open

    /// Home itself is in front, at the root of its tab, with nothing over it.
    private var canOpen: Bool {
        isAvailable && host.presentedViewController == nil && host.selectedViewController === home
            && home.viewControllers.count == 1 && home.topViewController is HomeViewController && home.transitionCoordinator == nil
    }

    /// Whether something under the finger scrolls back toward the left, or follows a finger sideways itself, and so
    /// keeps the swipe.
    private func keepsTheSwipe(_ view: UIView?) -> Bool {
        var current = view
        while let candidate = current, candidate !== home.view {
            if let scroller = candidate as? UIScrollView, scroller.scrollsSideways, !scroller.isAtLeftEnd { return true }
            if candidate is UISlider || candidate is UISwitch { return true }
            current = candidate.superview
        }
        return false
    }

    // MARK: - Following the finger

    private var motion: DrawerMotion {
        DrawerMotion(travel: Double(overlay?.travel ?? 1))
    }

    @objc private func dragged(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            recognizer.setTranslation(.zero, in: host.view)
            take()
        case .changed:
            move(by: recognizer.translation(in: host.view).x)
        case .ended:
            release(velocity: recognizer.velocity(in: host.view).x)
        case .cancelled, .failed:
            guard isDragging else { return }
            isDragging = false
            settle(open: headsOpen, velocity: 0)
        default:
            break
        }
    }

    /// A finger takes the panel where it is, at rest or in flight.
    private func take() {
        _ = bringUp()
        halt()
        takenAt = place
        isDragging = true
        Haptics.readyThud()
    }

    private func move(by translation: CGFloat) {
        guard isDragging else { return }
        put(CGFloat(motion.place(from: Double(takenAt), translation: Double(translation))))
    }

    private func release(velocity: CGFloat) {
        guard isDragging else { return }
        isDragging = false
        settle(open: motion.opens(place: Double(place), velocity: Double(velocity)), velocity: velocity)
    }

    private func put(_ newPlace: CGFloat) {
        place = newPlace
        overlay?.place = newPlace
    }

    /// Stops a spring where the panel is, so whatever comes next starts from there.
    private func halt() {
        landing?.cancel()
        landing = nil
        guard let animator, let overlay else { return }
        self.animator = nil
        guard animator.state == .active else { return }
        animator.stopAnimation(true)
        put(CGFloat(motion.place(offset: Double(overlay.panel.transform.tx))))
    }

    /// Sends the panel to open or shut on a spring that starts at `velocity`, the finger's, in points a second.
    private func settle(open: Bool, velocity: CGFloat) {
        guard let overlay else { return }
        halt()
        let motion = motion
        let target: CGFloat = open ? 1 : 0
        let start = motion.springStart(from: Double(place), to: Double(target), velocity: Double(velocity))
        let bounce: CGFloat = open && !UIAccessibility.isReduceMotionEnabled ? 0.2 : 0
        let duration: TimeInterval = open ? 0.46 : 0.36
        let spring = UISpringTimingParameters(duration: duration, bounce: bounce, initialVelocity: CGVector(dx: start, dy: 0))
        let animator = UIViewPropertyAnimator(duration: duration, timingParameters: spring)
        animator.addAnimations { overlay.place = target }
        animator.addCompletion { [weak self] position in
            guard position == .end else { return }
            self?.landed(open: open)
        }
        if open {
            feelTheLanding(after: motion.arrival(from: Double(place), to: 1, velocity: Double(velocity)), velocity: velocity)
        }
        setHeading(open)
        place = target
        self.animator = animator
        animator.startAnimation()
    }

    /// The thud of the panel reaching open, when it gets there, harder the faster it was thrown.
    private func feelTheLanding(after delay: TimeInterval, velocity: CGFloat) {
        let strength = 0.55 + min(abs(velocity) / 2400, 0.45)
        landing = Task {
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            Haptics.thud(strength: strength)
        }
    }

    /// A panel on its way out lets touches through to Home at once and gives VoiceOver the screen back.
    private func setHeading(_ open: Bool) {
        guard let overlay else { return }
        let changed = headsOpen != open
        headsOpen = open
        overlay.isUserInteractionEnabled = open
        overlay.accessibilityViewIsModal = open
        overlay.accessibilityElementsHidden = !open
        guard changed, !open else { return }
        UIAccessibility.post(notification: .screenChanged, argument: home.navigationBar)
    }

    private func landed(open: Bool) {
        animator = nil
        guard let overlay else { return }
        if open {
            UIAccessibility.post(notification: .screenChanged, argument: overlay.panel.firstElement)
        } else {
            isShown = false
        }
        refresh(overlay.panel)
    }

    private func shutNow() {
        halt()
        isDragging = false
        put(0)
        setHeading(false)
        isShown = false
        overlay.map { refresh($0.panel) }
    }

    // MARK: - The panel

    /// The overlay, in front of everything in the window. What it lists was read when it last came to rest, so nothing
    /// is read or laid out as a swipe begins; it is read again once the panel lands.
    private func bringUp() -> SidebarOverlayView {
        let overlay = overlay ?? makeOverlay()
        if !isShown {
            isShown = true
            host.view.window?.endEditing(true)
        }
        overlay.isUserInteractionEnabled = true
        host.view.bringSubviewToFront(overlay)
        return overlay
    }

    private func makeOverlay() -> SidebarOverlayView {
        let overlay = SidebarOverlayView(frame: host.view.bounds)
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.isUserInteractionEnabled = false
        overlay.accessibilityElementsHidden = true
        overlay.onDismiss = { [weak self] in self?.close() }
        overlay.touchWatch.onDown = { [weak self] in self?.caught() }
        overlay.touchWatch.onUp = { [weak self] in self?.letGo() }
        overlay.panel.onSelect = { [weak self] destination in self?.host.follow(destination) }
        overlay.panel.onProfile = { [weak self] in self?.host.followToYou() }
        overlay.panel.onAbout = { [weak self] in self?.host.followToAbout() }
        host.view.addSubview(overlay)
        self.overlay = overlay
        refresh(overlay.panel)
        overlay.layoutIfNeeded()
        return overlay
    }

    private func refresh(_ panel: HomeSidebarPanel) {
        let state = SidebarOutline.State(
            libraries: libraries,
            showsLiveTV: LiveTVPreferences.showsDestination,
            serverName: CompanionStore.current()?.name,
            activeDownloads: DownloadManager.shared.items.filter { $0.state != .completed && $0.state != .failed }.count,
            newOnWatchlist: WatchlistReleases.shared.releases().count
        )
        let connection = ServerBootstrap.connection()
        let server = [connection?.serverName ?? String(localized: "Plex Server"), connection.map { HomeServerRoute.classify($0.serverURI).title }]
            .compactMap { $0 }.joined(separator: " · ")
        panel.show(SidebarOutline(state), name: PlexAccountName.stored, server: server)
    }

    /// A touch on a panel in flight holds it there.
    private func caught() {
        guard animator?.state == .active else { return }
        halt()
    }

    /// A touch that held the panel and then lifted without dragging it sends it on to where it was going.
    private func letGo() {
        guard !isDragging, animator == nil, isShown, place != (headsOpen ? 1 : 0) else { return }
        settle(open: headsOpen, velocity: 0)
    }
}

extension HomeSidebar: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if isShown { return true }
        guard canOpen, let view = touch.view, view.isDescendant(of: home.view) else { return false }
        touched = view
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let recognizer = gestureRecognizer as? UIPanGestureRecognizer else { return false }
        if recognizer === edgePan { return !isShown && canOpen }
        let velocity = recognizer.velocity(in: host.view)
        guard abs(velocity.x) > abs(velocity.y) else { return false }
        if isShown { return headsOpen || velocity.x > 0 }
        return canOpen && velocity.x > 0 && !keepsTheSwipe(touched)
    }

    /// A rail already at its left end has nowhere to go under a swipe to the right, so it waits to see whether the swipe
    /// is the sidebar's; a swipe the other way fails here at once and the rail scrolls as it always has.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pan, !isShown, canOpen, let rail = otherGestureRecognizer.view as? UIScrollView,
              otherGestureRecognizer === rail.panGestureRecognizer, rail.isDescendant(of: home.view) else { return false }
        return rail.scrollsSideways && rail.isAtLeftEnd
    }
}

#if DEBUG
extension HomeSidebar {
    /// Pulls the panel open or pushes it shut the way a finger would, over `seconds`, and lets go at a flick's speed, so
    /// a debug walk can time the frames of a drag and of the spring after it with no hand on the device.
    func debugDrag(open: Bool, over seconds: TimeInterval) -> Bool {
        guard open ? (canOpen && !headsOpen) : headsOpen else { return false }
        take()
        let reach = (open ? 0.62 : -0.5) * (overlay?.travel ?? 0)
        let began = CACurrentMediaTime()
        let link = DebugLink { [weak self] link in
            guard let self else { return link.invalidate() }
            let share = min((CACurrentMediaTime() - began) / seconds, 1)
            move(by: reach * CGFloat(share * share * (3 - 2 * share)))
            guard share >= 1 else { return }
            link.invalidate()
            release(velocity: open ? 900 : -900)
        }
        link.start()
        return true
    }

    /// Follows the row a destination's identifier names, as a tap on it does.
    func debugFollow(_ identifier: String) -> Bool {
        guard headsOpen, let panel = overlay?.panel, let row = panel.outline.row(identifier) else { return false }
        host.follow(row.destination)
        return true
    }

    @MainActor
    private final class DebugLink: NSObject {
        private let tick: @MainActor (CADisplayLink) -> Void
        private var link: CADisplayLink?

        init(_ tick: @escaping @MainActor (CADisplayLink) -> Void) {
            self.tick = tick
        }

        func start() {
            let link = CADisplayLink(target: self, selector: #selector(fire(_:)))
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        @objc private func fire(_ link: CADisplayLink) {
            tick(link)
        }
    }
}
#endif

/// What the sidebar puts over the window: a shade over everything else, which a tap shuts the sidebar from, and the panel.
/// `place` runs from 0, the panel out of sight past the left edge, to 1, the panel at rest inside it.
final class SidebarOverlayView: UIView {
    let panel = HomeSidebarPanel()
    let touchWatch = SidebarTouchWatch()
    var onDismiss: (() -> Void)?

    private let shade = UIControl()

    /// The gap between the panel and the edges of the screen it floats inside.
    private static let gap: CGFloat = 8
    private static let widest: CGFloat = 340
    /// How much of the screen stays beside the panel, to see where one is and to tap to go back there.
    private static let beside: CGFloat = 56
    /// How far past the edge the panel rests when shut, so its shadow is out of sight too.
    private static let hidingRoom: CGFloat = 32
    private static let deepestShade: CGFloat = 0.42

    var place: CGFloat = 0 {
        didSet { arrange() }
    }

    /// How far the panel moves between shut and open.
    var travel: CGFloat {
        panel.bounds.width + Self.gap + Self.hidingRoom
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        shade.backgroundColor = .black
        shade.addAction(UIAction { [weak self] _ in self?.onDismiss?() }, for: .touchUpInside)
        shade.isAccessibilityElement = true
        shade.accessibilityTraits = .button
        shade.accessibilityLabel = String(localized: "Close")
        shade.accessibilityIdentifier = "sidebar.close"
        addSubview(shade)
        panel.accessibilityContainerType = .semanticGroup
        panel.accessibilityLabel = HomeSidebarCopy.title
        addSubview(panel)
        touchWatch.cancelsTouchesInView = false
        touchWatch.delaysTouchesEnded = false
        addGestureRecognizer(touchWatch)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        shade.frame = bounds
        let width = min(Self.widest, bounds.width - Self.beside)
        let height = bounds.height - Self.gap * 2
        panel.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        panel.center = CGPoint(x: Self.gap + width / 2, y: bounds.midY)
        arrange()
    }

    private func arrange() {
        panel.transform = CGAffineTransform(translationX: (place - 1) * travel, y: 0)
        shade.alpha = min(max(place, 0), 1) * Self.deepestShade
    }

    override func accessibilityPerformEscape() -> Bool {
        onDismiss?()
        return true
    }
}

/// Tells when a finger comes down and when it lifts, without ever taking the touch from what is under it.
final class SidebarTouchWatch: UIGestureRecognizer {
    var onDown: (() -> Void)?
    var onUp: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onDown?()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        finish()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        finish()
    }

    private func finish() {
        state = .failed
        onUp?()
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
}

private extension UIScrollView {
    /// Whether there is more across than fits, so a sideways swipe scrolls it.
    var scrollsSideways: Bool {
        isScrollEnabled && contentSize.width + adjustedContentInset.left + adjustedContentInset.right > bounds.width + 0.5
    }

    var isAtLeftEnd: Bool {
        contentOffset.x <= -adjustedContentInset.left + 1
    }
}
