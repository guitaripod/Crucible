import AVFoundation
import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// The player while the viewer rates and reads on Apple TV: the picture shrinks out of the way and plays on, and the rating, the
/// comments and the next episode take the rest of the screen. A comment's thread opens under a smaller picture, which never
/// stops. It draws the same player the full screen does.
@MainActor
final class TVAfterwordViewController: UIViewController, UINavigationControllerDelegate {
    private static let openDuration: TimeInterval = 0.55
    private static let closeDuration: TimeInterval = 0.36

    var onTogglePlayback: (() -> Void)?
    /// The viewer did something here, so the episodes that follow are not a run nobody watches.
    var onViewerActed: (() -> Void)?
    var onClose: (() -> Void)?
    var onPlayNext: ((UpNextOffer) -> Void)?

    private let afterword: Afterword
    private let duration: Double
    private let picture: TVAfterwordPictureView
    private let panel: TVAfterwordPanelViewController
    private let navigation: UINavigationController
    private var hasOpened = false
    private var hasPressBegun = false
    private var isClosing = false

    init(afterword: Afterword, player: AVPlayer, duration: Double) {
        self.afterword = afterword
        self.duration = duration
        picture = TVAfterwordPictureView(player: player)
        panel = TVAfterwordPanelViewController(afterword: afterword)
        navigation = TVNavigation.makeNavigationController(root: panel)
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
        overrideUserInterfaceStyle = .dark
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Whether the rating and the comments are in front, rather than a thread or the composer opened from them.
    private var isAtRoot: Bool { navigation.viewControllers.count == 1 }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.accessibilityIdentifier = "afterword"
        view.accessibilityViewIsModal = true
        addChild(navigation)
        navigation.delegate = self
        navigation.view.frame = view.bounds
        navigation.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(navigation.view)
        navigation.didMove(toParent: self)
        view.addSubview(picture)
        placePicture()
        picture.onExpand = { [weak self] in self?.askToClose() }
        picture.onAspectChange = { [weak self] in self?.reshape() }
        panel.onViewerActed = { [weak self] in self?.onViewerActed?() }
        panel.onPlayNext = { [weak self] offer in
            guard let self, !isClosing else { return }
            onPlayNext?(offer)
        }
        afterword.onChange = { [weak self] change in self?.panel.afterwordChanged(change) }
        afterword.load()
        navigation.view.alpha = 0
        picture.setFramed(false)
        picture.transform = transform(to: fullFrame)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasOpened else { return }
        hasOpened = true
        open()
        MidgarSignals.noteScreen("player_afterword", feature: true)
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [navigation] }

    // MARK: - The remote

    /// Play/Pause plays and pauses from anywhere in here, and Menu on the comments gives the picture its screen back; on a
    /// thread it goes back a screen, as everywhere else. A press counts where it began: the Menu that takes down a screen in
    /// front of this one is let go here.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        hasPressBegun = isHandled(presses)
        if hasPressBegun { return }
        super.pressesBegan(presses, with: event)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard isHandled(presses) else { return super.pressesEnded(presses, with: event) }
        guard hasPressBegun else { return }
        hasPressBegun = false
        if presses.contains(where: { $0.type == .playPause }) { onTogglePlayback?() } else { askToClose() }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        hasPressBegun = false
        super.pressesCancelled(presses, with: event)
    }

    /// A screen in front of this one passes on what it does not take, and going back is then about that screen.
    private func isHandled(_ presses: Set<UIPress>) -> Bool {
        presses.contains { $0.type == .playPause || (Self.goesBack($0) && isAtRoot && presentedViewController == nil) }
    }

    /// Menu on the remote, or Escape on a keyboard, which the system would otherwise answer by taking this screen down itself.
    private static func goesBack(_ press: UIPress) -> Bool {
        press.type == .menu || press.key?.keyCode == .keyboardEscape
    }

    /// Taken down by the system instead of by the viewer's Menu: the player still has to hear of it, or it would go on holding
    /// the next episode back.
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if presentingViewController == nil { askToClose() }
    }

    private func askToClose() {
        guard !isClosing else { return }
        onClose?()
    }

    // MARK: - The picture

    /// The picture's place beside the comments, or over a thread's first column.
    private func pictureFrame(docked: Bool) -> CGRect {
        let slot = docked ? TVPictureSlot.docked : TVAfterwordPanelViewController.Metrics.picture
        return Self.fit(picture.aspect, in: slot)
    }

    private var fullFrame: CGRect { Self.fit(picture.aspect, in: view.bounds) }

    private static func fit(_ aspect: CGFloat, in slot: CGRect) -> CGRect {
        AVMakeRect(aspectRatio: CGSize(width: aspect, height: 1), insideRect: slot)
    }

    /// It keeps the size it has beside the comments and travels by transform, so nothing inside it is laid out on the way.
    private func placePicture() {
        let home = pictureFrame(docked: false)
        picture.bounds = CGRect(origin: .zero, size: home.size)
        picture.center = CGPoint(x: home.midX, y: home.midY)
    }

    private func transform(to frame: CGRect) -> CGAffineTransform {
        guard picture.bounds.width > 0 else { return .identity }
        let scale = frame.width / picture.bounds.width
        return CGAffineTransform(translationX: frame.midX - picture.center.x, y: frame.midY - picture.center.y).scaledBy(x: scale, y: scale)
    }

    private func reshape() {
        guard isViewLoaded, !isClosing else { return }
        guard hasOpened else {
            picture.transform = .identity
            placePicture()
            picture.transform = transform(to: fullFrame)
            return
        }
        TVMotion.animate {
            self.picture.transform = .identity
            self.placePicture()
            if let screen = self.navigation.topViewController { self.movePicture(for: screen) }
        }
    }

    /// Beside the comments, over the first column of a screen that has one, and out of the way of any other, where it is only heard.
    private func movePicture(for screen: UIViewController) {
        picture.transform = screen === panel ? .identity : transform(to: pictureFrame(docked: true))
        picture.alpha = screen === panel || screen is TVSettingsScaffold ? 1 : 0
    }

    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        guard hasOpened, !isClosing else { return }
        let move = { self.movePicture(for: viewController) }
        guard animated, let coordinator = navigationController.transitionCoordinator else { return TVMotion.animate(animations: move) }
        coordinator.animate(alongsideTransition: { _ in move() }, completion: { [weak self] context in
            guard context.isCancelled, let self, let screen = navigation.topViewController else { return }
            movePicture(for: screen)
        })
    }

    // MARK: - Opening and closing

    /// The picture travels from the whole screen to its place while the rest comes in around it.
    private func open() {
        UIAccessibility.post(notification: .screenChanged, argument: panel.view)
        let arrive = {
            self.picture.transform = .identity
            self.picture.setFramed(true)
            self.navigation.view.alpha = 1
            self.navigation.view.transform = .identity
        }
        guard TVMotion.animationsEnabled else { return arrive() }
        navigation.view.transform = CGAffineTransform(translationX: 90, y: 0)
        UIView.animate(withDuration: Self.openDuration, delay: 0, usingSpringWithDamping: 0.92, initialSpringVelocity: 0, options: [.allowUserInteraction], animations: arrive)
    }

    /// The picture grows back to the whole screen, then this screen goes without a trace: the player under it shows the same frame.
    func close(then done: @escaping () -> Void) {
        guard !isClosing else { return }
        isClosing = true
        afterword.onChange = nil
        guard hasOpened, viewIfLoaded?.window != nil, TVMotion.animationsEnabled else { return leave(then: done) }
        UIView.animate(withDuration: Self.closeDuration, delay: 0, options: [.curveEaseInOut]) {
            self.picture.transform = self.transform(to: self.fullFrame)
            self.picture.setFramed(false)
            self.navigation.view.alpha = 0
        } completion: { _ in self.leave(then: done) }
    }

    /// Goes at once, for a player that is about to show something else.
    func leave(then done: @escaping () -> Void) {
        isClosing = true
        afterword.onChange = nil
        guard let presentingViewController else { return done() }
        presentingViewController.dismiss(animated: false, completion: done)
    }

    // MARK: - What the player says

    func showPosition(_ absolute: Double) {
        guard duration > 0 else { return }
        picture.show(fraction: absolute / duration)
    }

    func show(upNext offer: UpNextOffer, preview: UIImage?) {
        panel.show(upNext: offer, preview: preview)
    }
}

/// Where a picture that goes on playing stands over a screen's first column, which starts under it.
@MainActor
enum TVPictureSlot {
    static let docked = CGRect(x: 80, y: 60, width: TVSettingsScaffold.Layout.contextWidth, height: TVSettingsScaffold.Layout.contextWidth * 9 / 16)

    /// Where the first column of `screen` starts: under the picture where one plays on over it, else nil.
    static func columnTop(for screen: UIViewController) -> CGFloat? {
        screen.navigationController?.parent is TVAfterwordViewController ? docked.maxY + 48 : nil
    }
}
