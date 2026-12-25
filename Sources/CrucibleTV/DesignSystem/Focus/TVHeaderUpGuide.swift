import CrucibleDesign
import UIKit

/// Sends Up from a grid to the buttons of the header above it. A row of buttons narrower than the screen leaves most columns
/// empty, so Up from the poster under an empty one would skip the buttons and land on the tab bar; a strip along the
/// foot of the header, clear of a focused poster that has grown, sends it to one of them instead. It is off while the focus is inside the header, where it would catch Down.
@MainActor
final class TVHeaderUpGuide {
    private let guide = UIFocusGuide()
    private unowned let header: UIView

    init(header: UIView) {
        self.header = header
        header.addLayoutGuide(guide)
        NSLayoutConstraint.activate([
            guide.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            guide.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            guide.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            guide.heightAnchor.constraint(equalToConstant: Theme.Space.m),
        ])
    }

    /// The button Up lands on; nil switches the strip off.
    var target: UIView? {
        didSet { guide.preferredFocusEnvironments = target.map { [$0] } ?? [] }
    }

    /// Call from the header's `didUpdateFocus(in:with:)`.
    func focusMoved(_ context: UIFocusUpdateContext) {
        guide.isEnabled = !(context.nextFocusedView?.isDescendant(of: header) ?? false)
    }
}
