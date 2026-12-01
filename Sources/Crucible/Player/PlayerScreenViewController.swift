import AVKit
import CrucibleDesign
import UIKit

/// The player's screen. Held flat the system player owns the window and the deck floats over its
/// foot; held like a laptop the window is two regions, and the picture takes the one above the crease
/// while the deck takes the one below, so nothing letterboxes across the fold and the base is not a
/// strip of black under a centred picture.
@MainActor
final class PlayerScreenViewController: UIViewController {
    private let player: AVPlayerViewController
    private let deck: UIView

    init(player: AVPlayerViewController, deck: UIView) {
        self.player = player
        self.deck = deck
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        view.backgroundColor = .black
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(player)
        view.addSubview(player.view)
        player.didMove(toParent: self)
        view.addSubview(deck)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let bounds = view.bounds
        guard let top = topRegion(in: bounds) else {
            player.view.frame = bounds
            deck.frame = bounds
            return
        }
        player.view.frame = CGRect(x: 0, y: 0, width: bounds.width, height: top)
        deck.frame = bounds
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
}
