import AVKit
import CrucibleDesign
import MidgarCore
import UIKit

/// The player's screen, made for a phone held like a laptop: the window is two regions there, and the picture takes the one above
/// the crease while the deck takes the one below, so nothing letterboxes across the fold and the base is not a strip of black under a
/// centred picture. A window without a crease is carried by the system player on its own, which is why this screen has to keep the
/// controls and the swipe that UIKit would otherwise provide.
///
/// A screen of the app's own is not one UIKit can dismiss by a drag the way it dismisses the system player, so the picture is the
/// screen's own handle: dragging it down hands the player to the bar.
@MainActor
final class PlayerScreenViewController: UIViewController, UIGestureRecognizerDelegate {
    let playerController: AVPlayerViewController
    /// Whether the window has a bar that would take the player now, so a drag that could shrink nothing never starts.
    var canMinimize: () -> Bool = { false }
    /// Hands the player to the bar and takes this screen away. False when the bar would not take it, and the picture
    /// springs back rather than leaving a player with nowhere to be.
    var onMinimize: () -> Bool = { false }
    /// The screen left the window without the app asking, which the system player's own close can do: playback is then ended rather
    /// than left playing over nothing.
    var onGone: () -> Void = {}

    private let deck: UIView
    /// Picture First: the controls are a clear surface over the whole picture, so the status bar and the home indicator keep
    /// out of the way and a downward drag may start anywhere on the picture.
    private let isQuiet: Bool
    private let drag = UIPanGestureRecognizer()
    /// How far the picture travels before letting go shrinks the player, and the flick that does it sooner.
    private static let minimizeDistance: CGFloat = 120
    private static let minimizeVelocity: CGFloat = 800

    init(player: AVPlayerViewController, deck: UIView, quiet: Bool = false) {
        self.playerController = player
        self.deck = deck
        isQuiet = quiet
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        view.backgroundColor = .black
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { isQuiet }

    override var prefersHomeIndicatorAutoHidden: Bool { isQuiet }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        view.transform = .identity
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(playerController)
        view.addSubview(playerController.view)
        playerController.didMove(toParent: self)
        view.addSubview(deck)
        drag.addTarget(self, action: #selector(pictureDragged(_:)))
        drag.delegate = self
        view.addGestureRecognizer(drag)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.bounds
        guard let top = topRegion(in: bounds) else {
            playerController.view.frame = bounds
            deck.frame = bounds
            return
        }
        playerController.view.frame = CGRect(x: 0, y: 0, width: bounds.width, height: top)
        deck.frame = bounds
    }

    /// The screen is gone for good when nothing presents it any more: the app's own dismissals have already said what they want, and
    /// anything else is the viewer closing the system player, which has to end playback instead of leaving it playing over nothing.
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard presentingViewController == nil else { return }
        onGone()
    }

    /// The height of the region above a horizontal crease, or nil when the window has none, which is
    /// every pose but a laptop.
    private func topRegion(in bounds: CGRect) -> CGFloat? {
        guard let crease = FoldRegion.division(in: view), FoldRegion.isHorizontal(crease) else {
            return nil
        }
        let top = crease.minY
        guard top > bounds.height * 0.25, top < bounds.height * 0.75 else { return nil }
        return top
    }

    // MARK: - The picture that shrinks the player

    /// Only a downward drag that starts on the picture shrinks the player: the deck's own buttons, its scrubber and the volume
    /// slider keep their touches, and a sideways drag over the picture is never taken for a dismissal.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === drag else { return false }
        let location = drag.location(in: view)
        let velocity = drag.velocity(in: view)
        let accepted = canMinimize()
            && velocity.y > abs(velocity.x)
            && startsOnPicture(at: location)
        #if DEBUG
        if ProcessInfo.processInfo.environment["CRUCIBLE_DECK_LOG"] == "1" {
            MidgarLog.notice("DRAG begin=\(accepted) at=\(location) velocity=\(velocity) picture=\(pictureRegion(in: view.bounds))", category: .playback)
        }
        #endif
        return accepted
    }

    /// Whether `location` is on the picture rather than on a control: the deck's buttons, scrubber and volume slider are drawn
    /// over it and a touch that begins on one of them is theirs.
    private func startsOnPicture(at location: CGPoint) -> Bool {
        guard pictureRegion(in: view.bounds).contains(location) else { return false }
        guard let hit = view.hitTest(location, with: nil) else { return true }
        return !(hit is UIControl)
    }

    /// The region the picture letterboxes in, which is the only place a drag can start.
    private func pictureRegion(in bounds: CGRect) -> CGRect {
        CGRect(x: 0, y: 0, width: bounds.width, height: topRegion(in: bounds) ?? bounds.height * (isQuiet ? 1 : 0.45))
    }

    @objc private func pictureDragged(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .changed:
            view.transform = CGAffineTransform(translationX: 0, y: max(0, gesture.translation(in: view).y))
        case .ended:
            let moved = gesture.translation(in: view).y
            let flicked = gesture.velocity(in: view).y
            #if DEBUG
            if ProcessInfo.processInfo.environment["CRUCIBLE_DECK_LOG"] == "1" {
                MidgarLog.notice("DRAG ended moved=\(moved) velocity=\(flicked)", category: .playback)
            }
            #endif
            guard moved > Self.minimizeDistance || flicked > Self.minimizeVelocity else { return springBack() }
            settle()
        case .cancelled, .failed:
            springBack()
        default:
            break
        }
    }

    /// The picture finishes the journey its finger started, and the bar takes the player as it leaves, so what is on screen is a
    /// bar that is already playing rather than a gap. The handover dismisses the screen itself.
    private func settle() {
        let slide = UIAccessibility.isReduceMotionEnabled ? 0.0 : 0.18
        UIView.animate(withDuration: slide, delay: 0, options: [.curveEaseIn]) {
            self.view.transform = CGAffineTransform(translationX: 0, y: self.view.bounds.height * 0.25)
        } completion: { _ in
            guard self.onMinimize() else { return self.springBack() }
            self.view.transform = .identity
        }
    }

    private func springBack() {
        guard view.transform != .identity else { return }
        let damping: CGFloat = UIAccessibility.isReduceMotionEnabled ? 1 : 0.82
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0.2 : 0.35, delay: 0,
                       usingSpringWithDamping: damping, initialSpringVelocity: 0) {
            self.view.transform = .identity
        }
    }
}
