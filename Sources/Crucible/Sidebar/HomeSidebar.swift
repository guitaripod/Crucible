import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// The sidebar of a phone: a panel of glass a swipe to the right pulls over the first screen of any tab, from the
/// screen's left edge or from anywhere there that has nothing of its own to scroll that way, and that Home's sidebar
/// button opens too. A screen further into a tab keeps the swipe for going back.
///
/// The panel follows the finger point for point, gives way with growing resistance past open, and leaves the finger at
/// the finger's own speed on a spring, so a flick throws it and a slow drag sets it down; a touch catches it in flight.
/// It lands with a thud as hard as it was thrown. A swipe back, a tap beside it, a row or VoiceOver's escape shuts it.
/// A window the system gives a sidebar of its own, on an iPad or a wide iPhone from iOS 27, has that one instead.
///
/// The first time Home rests in front of a viewer who has never opened it, the panel comes a little way out and goes
/// back by itself, once, so the swipe is found without being taught.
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
    private var peekWait: Task<Void, Never>?
    private var peekReturn: Task<Void, Never>?
    private var serverCard: ServerCard?
    private var serverAsked = Date.distantPast
    private var asking: Task<Void, Never>?
    private var proObserver: ProObservation?
    nonisolated(unsafe) private var companionObserver: (any NSObjectProtocol)?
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

    deinit {
        if let companionObserver { NotificationCenter.default.removeObserver(companionObserver) }
    }

    /// Starts listening for the swipe that opens the sidebar, and for what changes its rows while it is shut: Pro
    /// coming or going, and Crucible Server being paired or unpaired.
    func install() {
        edgePan.edges = .left
        for recognizer in [edgePan, pan] {
            recognizer.addTarget(self, action: #selector(dragged(_:)))
            recognizer.delegate = self
            recognizer.maximumNumberOfTouches = 1
            host.view.addGestureRecognizer(recognizer)
        }
        proObserver = ProObservation { [weak self] in self?.homeChanged() }
        companionObserver = NotificationCenter.default.addObserver(forName: .companionChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.serverCard = nil
                self?.serverAsked = .distantPast
                self?.homeChanged()
            }
        }
    }

    /// Whether this window has the sidebar at all: one the system gives a sidebar of its own has that instead.
    var isAvailable: Bool {
        !host.hasSystemSidebar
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
        SidebarPeek.found()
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

    /// Home leads with something else, or with the same title further in: a panel at rest shows it now, and one in a
    /// hand or in flight shows it when it lands.
    func homeChanged() {
        guard let overlay, !isDragging, animator == nil else { return }
        refresh(overlay.panel)
    }

    // MARK: - Where it can open

    /// The tab in front, when it is at its first screen and at rest: the only place the swipe is the sidebar's, since
    /// any screen after it gives the same swipe to going back.
    private var front: UINavigationController? {
        guard let navigation = host.currentNavigation, navigation.viewControllers.count == 1, navigation.transitionCoordinator == nil else { return nil }
        return navigation
    }

    /// A tab's first screen is in front with nothing over it.
    private var canOpen: Bool {
        isAvailable && host.presentedViewController == nil && front != nil
    }

    /// Home itself is in front, which is where the first look happens.
    private var homeIsInFront: Bool {
        front === home && home.topViewController is HomeViewController
    }

    /// Whether something under the finger scrolls back toward the left, or follows a finger sideways itself, and so
    /// keeps the swipe.
    private func keepsTheSwipe(_ view: UIView?) -> Bool {
        var current = view
        let root = front?.view
        while let candidate = current, candidate !== root {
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
        SidebarPeek.found()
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
        peekReturn?.cancel()
        peekReturn = nil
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
        overlay.takesTapsBeside = open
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
            DemoTour.shared.record(.sidebar)
            askTheServer()
        } else {
            isShown = false
            overlay.isUserInteractionEnabled = false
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
        overlay.panel.stand(on: host.placeInFront)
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
        overlay.panel.onLocked = { [weak self] destination in self?.host.followOnceUnlocked(destination) }
        overlay.panel.onProfile = { [weak self] in self?.host.followToYou() }
        overlay.panel.onAbout = { [weak self] in self?.host.followToAbout() }
        host.view.addSubview(overlay)
        self.overlay = overlay
        refresh(overlay.panel)
        overlay.layoutIfNeeded()
        askTheServer()
        return overlay
    }

    private func refresh(_ panel: HomeSidebarPanel) {
        let state = SidebarOutline.State(
            lead: host.homeScreen?.sidebarLead,
            libraries: libraries,
            showsLiveTV: LiveTVPreferences.showsDestination,
            server: server,
            activeDownloads: DownloadManager.shared.items.filter { $0.state != .completed && $0.state != .failed }.count,
            newOnWatchlist: WatchlistReleases.shared.releases().count,
            hasShortcuts: !ProAccess.shared.showsLocks,
            offersResearch: !DemoCrucibleServer.isShown
        )
        let connection = ServerBootstrap.connection()
        let server = [connection?.serverName ?? String(localized: "Plex Server"), connection.map { HomeServerRoute.classify($0.serverURI).title }]
            .compactMap { $0 }.joined(separator: " · ")
        panel.show(SidebarOutline(state), standingOn: host.placeInFront, name: PlexAccountName.stored, server: server)
    }

    /// What Crucible Server's card shows: the paired server as it last answered, an invitation to set one up for the
    /// person who owns the Plex server and so has the computer to put it on, the demo's stand-in in the demo, and
    /// nothing for a guest.
    private var server: SidebarOutline.Server? {
        #if DEBUG
        if let staged = Self.stagedServer { return staged }
        #endif
        guard !DemoCrucibleServer.isShown else { return .paired(ServerCard(DemoCrucibleServer.shownOverview)) }
        guard let paired = CompanionStore.current() else { return ServerOwnership.isOwner() ? .invitation : nil }
        return .paired(serverCard ?? ServerCard(server: paired))
    }

    #if DEBUG
    /// Crucible Server's card as `CRUCIBLE_SIDEBAR_SERVER` stages it for a screenshot or a UI test, whatever is paired:
    /// `invite` for the invitation, `ready` for a server that answers with its model and `trouble` for one that does not.
    private static var stagedServer: SidebarOutline.Server? {
        switch ProcessInfo.processInfo.environment["CRUCIBLE_SIDEBAR_SERVER"] {
        case "invite": .invitation
        case "ready": .paired(ServerCard(name: "arch", health: .ready, status: CompanionCopy.ready(model: "Pennyroyal"), tallies: ["1,284 episodes matched", "37 recaps written"]))
        case "trouble": .paired(ServerCard(name: "arch", health: .trouble, status: ServerCardCopy.notAnswering))
        default: nil
        }
    }
    #endif

    /// Asks the paired server how it is, at most once a minute, and shows the answer on its card.
    private func askTheServer() {
        guard asking == nil, Date().timeIntervalSince(serverAsked) > 60, !DemoMode.shared.isActive, let client = PreviouslyOnRequest.client() else { return }
        serverAsked = Date()
        asking = Task { [weak self] in
            let overview = await CrucibleServerOverview.load(client)
            guard let self else { return }
            asking = nil
            guard CompanionStore.current()?.fingerprint == overview.server.fingerprint else { return }
            serverCard = ServerCard(overview)
            homeChanged()
        }
    }

    // MARK: - The first look

    /// Shows a viewer who has never opened the sidebar that Home has one: once Home has rested in front for a moment,
    /// the panel comes a little way out, waits and goes back. It waits its turn behind anything over Home, a finger on
    /// it or a Home still loading, and gives up for this visit after half a minute.
    func peekWhenDue() {
        guard SidebarPeek.isOwed, peekWait == nil, isAvailable else { return }
        peekWait = Task { [weak self] in
            for _ in 0..<SidebarPeek.tries {
                try? await Task.sleep(for: .seconds(SidebarPeek.pause))
                guard !Task.isCancelled, let self, SidebarPeek.isOwed else { break }
                guard canPeek else { continue }
                peek(remembering: true)
                break
            }
            self?.peekWait = nil
        }
    }

    /// Home is at rest in front, loaded, with no finger on it, and the viewer sees motion and the screen.
    private var canPeek: Bool {
        guard canOpen, homeIsInFront, !isShown, !UIAccessibility.isReduceMotionEnabled, !UIAccessibility.isVoiceOverRunning,
              host.view.window?.windowScene?.activationState == .foregroundActive,
              let home = host.homeScreen, !home.isShowingSkeleton, let list = home.collectionView else { return false }
        return !list.isTracking && !list.isDragging && !list.isDecelerating
    }

    /// Brings the panel out as far as shows it is there and sends it back after a moment. Touches beside it still reach
    /// Home, and a finger on it takes it like any other time; while it is out, what shows of it can be reached by
    /// Switch Control and Voice Control too, without Home being closed off to them.
    private func peek(remembering: Bool) {
        let overlay = bringUp()
        halt()
        overlay.accessibilityElementsHidden = false
        if remembering { SidebarPeek.found() }
        MidgarLog.notice("Sidebar: the first look, a peek of the panel over Home", category: .lifecycle)
        let target = overlay.place(showing: SidebarPeek.share)
        let spring = UISpringTimingParameters(duration: SidebarPeek.out, bounce: 0.28)
        let animator = UIViewPropertyAnimator(duration: SidebarPeek.out, timingParameters: spring)
        animator.addAnimations { overlay.place = target }
        animator.addCompletion { [weak self, weak animator] position in
            guard position == .end, let self, self.animator === animator else { return }
            self.animator = nil
        }
        place = target
        self.animator = animator
        animator.startAnimation()
        peekReturn = Task { [weak self] in
            try? await Task.sleep(for: .seconds(SidebarPeek.out + SidebarPeek.stay))
            guard !Task.isCancelled, let self, !isDragging, !headsOpen else { return }
            settle(open: false, velocity: 0)
        }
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
        guard canOpen, let root = front?.view, let view = touch.view, view.isDescendant(of: root) else { return false }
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
              otherGestureRecognizer === rail.panGestureRecognizer, let root = front?.view, rail.isDescendant(of: root) else { return false }
        return rail.scrollsSideways && rail.isAtLeftEnd
    }
}

#if DEBUG
extension HomeSidebar {
    /// Pulls the panel open or pushes it shut the way a finger would, over `seconds` of the app's time (`MidgarFilmPace`),
    /// and lets go at a flick's speed, so a debug walk can time the frames of a drag and of the spring after it with no
    /// hand on the device.
    func debugDrag(open: Bool, over seconds: TimeInterval) -> Bool {
        guard open ? (canOpen && !headsOpen) : headsOpen else { return false }
        take()
        let reach = (open ? 0.62 : -0.5) * (overlay?.travel ?? 0)
        let seconds = MidgarFilmPace.stretched(seconds)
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

    /// Follows the row a destination's identifier names, as a tap on it does: a locked one offers Pro.
    func debugFollow(_ identifier: String) -> Bool {
        guard headsOpen, let panel = overlay?.panel, let row = panel.outline.row(identifier) else { return false }
        row.isLocked ? host.followOnceUnlocked(row.destination) : host.follow(row.destination)
        return true
    }

    /// Scrolls the open panel's list to its end, where Crucible Server's card is, as a debug walk asks.
    func debugScrollToEnd() -> Bool {
        guard headsOpen, let panel = overlay?.panel else { return false }
        panel.debugScrollToEnd()
        return true
    }

    /// Shows the first look now, whether or not it is still owed, and leaves what is owed as it was.
    func debugPeek() -> Bool {
        guard canOpen, !isShown else { return false }
        peek(remembering: false)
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

    /// Whether a tap beside the panel shuts it. While the panel only peeks, or is on its way out, a touch beside it goes
    /// to what is under it instead.
    var takesTapsBeside = false {
        didSet { shade.isUserInteractionEnabled = takesTapsBeside }
    }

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
        shade.isUserInteractionEnabled = false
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

    /// The place at which `share` of the panel's width shows.
    func place(showing share: CGFloat) -> CGFloat {
        (panel.bounds.width * share + Self.hidingRoom) / max(travel, 1)
    }

    /// Only the panel and, while it takes taps, the shade take a touch: anywhere else it falls through to the window.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    /// The panel is as wide as it is on an upright phone plus whatever the screen's own edge takes from it on its side,
    /// so its rows have the same room beside a camera housing.
    override func layoutSubviews() {
        super.layoutSubviews()
        shade.frame = bounds
        let width = min(Self.widest + safeAreaInsets.left, bounds.width - Self.beside)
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

/// Whether the sidebar still owes a viewer its first look, and how that look moves. It is owed once per install, until
/// the panel has peeked or the viewer has opened the sidebar themselves.
enum SidebarPeek {
    private static let key = "phone.sidebarFound"
    /// How long Home rests before the panel peeks, and between tries while something is in the way.
    static let pause: TimeInterval = 1.4
    static let tries = 20
    /// How much of the panel's width comes into view.
    static let share: CGFloat = 0.36
    static let out: TimeInterval = 0.55

    /// How long the panel stays out. A UI test that watches the first look asks for longer with
    /// `CRUCIBLE_SIDEBAR_PEEK=<seconds>`, since it cannot look as fast as a person.
    static var stay: TimeInterval {
        #if DEBUG
        if let asked = ProcessInfo.processInfo.environment["CRUCIBLE_SIDEBAR_PEEK"].flatMap(TimeInterval.init), asked > 1 { return asked }
        #endif
        return 0.7
    }

    static var isOwed: Bool {
        !UserDefaults.standard.bool(forKey: key) && !isStaged
    }

    /// The viewer has seen or opened the sidebar. A staged launch remembers nothing, so a device used for a debug walk
    /// keeps its own first look.
    static func found() {
        guard !isStaged, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
    }

    static func forget() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    /// A debug walk drives the sidebar itself, and a UI test sees the first look only when it asks for it with
    /// `CRUCIBLE_SIDEBAR_PEEK`, so no other test has a panel moving over Home.
    private static var isStaged: Bool {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["CRUCIBLE_WALK"] != nil { return true }
        return environment["CRUCIBLE_UITEST"] == "1" && environment["CRUCIBLE_SIDEBAR_PEEK"] == nil
        #else
        false
        #endif
    }
}
