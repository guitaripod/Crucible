import AVFoundation
import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// The player while the viewer rates and reads: the picture shrinks out of the way and plays on, the title's rating and what
/// people say about it take the rest of the window, and the next episode waits at the bottom until it is asked for. It draws the
/// same player the full screen does, so opening and closing it never stops the picture or the sound.
@MainActor
final class AfterwordViewController: UIViewController {
    private static let openDuration: TimeInterval = 0.5
    private static let closeDuration: TimeInterval = 0.34

    var onTogglePlayback: (() -> Void)?
    /// The viewer did something here, so the episodes that follow are not a run nobody watches.
    var onViewerActed: (() -> Void)?
    var onClose: (() -> Void)?
    var onPlayNext: ((UpNextOffer) -> Void)?

    private let afterword: Afterword
    private let duration: Double
    private let picture: AfterwordPictureView
    private let panel: AfterwordPanelViewController
    private let overview: AfterwordPanelViewController
    private let navigation: UINavigationController
    private let upNext = AfterwordUpNextBar()
    private var offer: UpNextOffer?
    private var hasOpened = false
    private var isClosing = false
    private var layout: AfterwordLayout?

    init(afterword: Afterword, api: APIClient, player: AVPlayer, duration: Double) {
        self.afterword = afterword
        self.duration = duration
        picture = AfterwordPictureView(player: player)
        panel = AfterwordPanelViewController(afterword: afterword, api: api, role: .panel)
        overview = AfterwordPanelViewController(afterword: afterword, api: api, role: .overview)
        navigation = UINavigationController(rootViewController: panel)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
        modalPresentationCapturesStatusBarAppearance = true
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { layout?.isWide == true && traitCollection.verticalSizeClass == .compact }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        presentingViewController?.supportedInterfaceOrientations ?? .all
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.accessibilityIdentifier = "afterword"
        view.accessibilityViewIsModal = true
        for child in [overview, navigation] {
            addChild(child)
            view.addSubview(child.view)
            child.didMove(toParent: self)
        }
        overview.actionHost = panel
        view.addSubview(upNext)
        view.addSubview(picture)
        upNext.isHidden = offer == nil
        upNext.onPlay = { [weak self] in
            guard let self, let offer, !isClosing else { return }
            onPlayNext?(offer)
        }
        picture.onTogglePlayback = { [weak self] in self?.onTogglePlayback?() }
        picture.onExpand = { [weak self] in self?.askToClose() }
        picture.onAspectChange = { [weak self] in self?.reshape() }
        panel.onClose = { [weak self] in self?.askToClose() }
        for part in [panel, overview] { part.onViewerActed = { [weak self] in self?.onViewerActed?() } }
        afterword.onChange = { [weak self] change in
            self?.panel.afterwordChanged(change)
            self?.overview.afterwordChanged(change)
        }
        afterword.load()
        let swipe = UISwipeGestureRecognizer(target: self, action: #selector(pictureSwiped))
        swipe.direction = .down
        picture.addGestureRecognizer(swipe)
        setPartsVisible(false)
    }

    /// A gesture recognizer has no closure of its own to call.
    @objc private func pictureSwiped() { askToClose() }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        place()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasOpened else { return }
        hasOpened = true
        open()
        MidgarSignals.noteScreen("player_afterword", feature: true)
    }

    override func accessibilityPerformEscape() -> Bool {
        askToClose()
        return true
    }

    private func askToClose() {
        guard !isClosing else { return }
        Haptics.light()
        onClose?()
    }

    // MARK: - Layout

    /// Puts every part in its place. The picture keeps a transform of its own while it travels, so its frame is set through
    /// its bounds and centre.
    private func place() {
        let next = AfterwordLayout(bounds: view.bounds, safe: view.safeAreaInsets, aspect: picture.aspect, crease: FoldRegion.division(in: view))
        guard next != layout || navigation.view.frame != next.panel else { return }
        let wasWide = layout?.isWide
        layout = next
        picture.bounds = CGRect(origin: .zero, size: next.picture.size)
        picture.center = CGPoint(x: next.picture.midX, y: next.picture.midY)
        picture.layer.cornerRadius = next.isWide ? Theme.Radius.m : 0
        navigation.view.frame = next.panel
        overview.view.isHidden = next.overview == nil
        if let frame = next.overview { overview.view.frame = frame }
        panel.setShowsOverview(next.overview == nil)
        placeUpNext()
        if wasWide != next.isWide { setNeedsStatusBarAppearanceUpdate() }
    }

    /// The next episode floats over the end of the comments, which scroll clear of it.
    private func placeUpNext() {
        guard let layout else { return }
        let inset = Theme.Space.s
        let bottom = max(view.safeAreaInsets.bottom, inset)
        let width = min(layout.panel.width - inset * 2 - (layout.isWide ? view.safeAreaInsets.right : 0), 520)
        let room = layout.panel.width - (layout.isWide ? view.safeAreaInsets.right : 0)
        upNext.bounds = CGRect(x: 0, y: 0, width: width, height: AfterwordUpNextBar.height)
        upNext.center = CGPoint(x: layout.panel.minX + room / 2, y: view.bounds.height - bottom - AfterwordUpNextBar.height / 2)
        navigation.additionalSafeAreaInsets.bottom = offer == nil ? 0 : AfterwordUpNextBar.height + inset + max(inset - view.safeAreaInsets.bottom, 0)
    }

    private func reshape() {
        guard isViewLoaded, hasOpened, !isClosing else { return view.setNeedsLayout() }
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.3) { self.place() }
    }

    // MARK: - Opening and closing

    /// The transform that puts the picture where the whole window shows it.
    private var fullScreenTransform: CGAffineTransform {
        let full = AfterwordLayout.fit(picture.aspect, in: view.bounds)
        guard picture.bounds.width > 0 else { return .identity }
        let scale = full.width / picture.bounds.width
        return CGAffineTransform(translationX: full.midX - picture.center.x, y: full.midY - picture.center.y).scaledBy(x: scale, y: scale)
    }

    private func setPartsVisible(_ visible: Bool) {
        let alpha: CGFloat = visible ? 1 : 0
        navigation.view.alpha = alpha
        overview.view.alpha = alpha
        upNext.alpha = alpha
        picture.setControlsVisible(visible)
    }

    /// Where the parts beside the picture wait to slide in from: under a tall window's picture, or past a wide one's edge.
    private var restingTransform: CGAffineTransform {
        layout?.isWide == true ? CGAffineTransform(translationX: 64, y: 0) : CGAffineTransform(translationX: 0, y: 72)
    }

    /// The picture travels from the whole window to its place while the rest slides in beside it.
    private func open() {
        view.layoutIfNeeded()
        UIAccessibility.post(notification: .screenChanged, argument: panel.view)
        guard !UIAccessibility.isReduceMotionEnabled else {
            UIView.animate(withDuration: 0.2) { self.setPartsVisible(true) }
            return
        }
        picture.transform = fullScreenTransform
        [navigation.view, upNext].forEach { $0?.transform = restingTransform }
        UIView.animate(withDuration: Self.openDuration, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0, options: [.allowUserInteraction]) {
            self.picture.transform = .identity
            [self.navigation.view, self.upNext].forEach { $0?.transform = .identity }
            self.setPartsVisible(true)
        }
    }

    /// The picture grows back to the whole window, then this screen goes without a trace: the player under it shows the same frame.
    func close(then done: @escaping () -> Void) {
        guard !isClosing else { return }
        isClosing = true
        view.isUserInteractionEnabled = false
        afterword.onChange = nil
        let leave = { [weak self] in
            guard let self, let presentingViewController else { return done() }
            presentingViewController.dismiss(animated: false, completion: done)
        }
        guard hasOpened, !UIAccessibility.isReduceMotionEnabled else { return leave() }
        UIView.animate(withDuration: Self.closeDuration, delay: 0, options: [.curveEaseInOut]) {
            self.picture.transform = self.fullScreenTransform
            self.picture.layer.cornerRadius = 0
            [self.navigation.view, self.upNext].forEach { $0?.transform = self.restingTransform }
            self.setPartsVisible(false)
        } completion: { _ in leave() }
    }

    // MARK: - What the player says

    func showPosition(_ absolute: Double) {
        guard duration > 0 else { return }
        picture.show(fraction: absolute / duration)
    }

    /// Offers the next episode under the comments. It waits: the viewer is reading.
    func show(upNext offer: UpNextOffer) {
        let isNew = self.offer == nil
        self.offer = offer
        upNext.show(offer)
        guard isViewLoaded, isNew else { return }
        upNext.isHidden = false
        guard hasOpened, !UIAccessibility.isReduceMotionEnabled else { return placeUpNext() }
        placeUpNext()
        upNext.transform = CGAffineTransform(translationX: 0, y: AfterwordUpNextBar.height + 40)
        UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0, options: [.allowUserInteraction]) {
            self.upNext.transform = .identity
        }
    }
}
