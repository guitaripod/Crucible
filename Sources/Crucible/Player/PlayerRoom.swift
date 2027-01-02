import AVKit
import CrucibleDesign
import UIKit

/// Where the app's own controls stand over the system player's picture: inside the screen's safe area, on the same edge as the system's
/// buttons and clear of them. The system player gives its overlay no safe area at all, so a control pinned to the overlay's own would
/// stand under the Dynamic Island of an iPhone held sideways, and under the home indicator.
@MainActor
final class PlayerRoom: UIView {
    enum Place {
        /// The buttons halfway up the trailing edge: in line with the system's play button, or over the skip row on a screen too low for both.
        case column
        /// The live player's channel column, which has no skip row to keep clear.
        case channels
        /// Skip Intro and its toast, over the system's own row of buttons.
        case skip
        /// What comes up beside Skip Credits: over it, or at the other end of its row on a screen too low for two.
        case credits
    }

    private struct Held {
        weak var view: UIView?
        let place: Place
        var constraints: [NSLayoutConstraint]
    }

    /// How far the system's controls end from the screen's edge.
    private static let margin: CGFloat = 20
    /// What the system's buttons at the top take from the top of the safe area. An iPhone held sideways has no safe area up there, so they keep a
    /// margin of their own.
    private static let topButtons: CGFloat = 44
    private static let lowTopButtons: CGFloat = 68
    private static let gap = Theme.Space.s
    /// What the system's time bar and the row of buttons over it take from the bottom of the safe area, and a gap.
    static let overTransport = 104 + gap
    /// An iPhone held sideways: below this the column and the skip row do not fit one over the other around the middle.
    private static let lowHeight: CGFloat = 500

    /// The safe area, less the margin where that leaves none at the sides.
    let edges = UILayoutGuide()
    /// `edges` under the system's buttons at the top, for the cards that say something up there.
    let underButtons = UILayoutGuide()
    private lazy var underButtonsTop = underButtons.topAnchor.constraint(equalTo: edges.topAnchor)
    private var held: [Held] = []
    private var safeAreaConstraints: [NSLayoutConstraint] = []
    private var isLow = false

    /// The room of the overlay `host`, made the first time something asks for it.
    static func of(_ host: UIView) -> PlayerRoom {
        for case let room as PlayerRoom in host.subviews { return room }
        return PlayerRoom(in: host)
    }

    private init(in host: UIView) {
        super.init(frame: host.bounds)
        isUserInteractionEnabled = false
        translatesAutoresizingMaskIntoConstraints = false
        host.insertSubview(self, at: 0)
        addLayoutGuide(edges)
        addLayoutGuide(underButtons)
        isLow = isLow(host.bounds)
        placeUnderButtons()
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: host.leadingAnchor),
            trailingAnchor.constraint(equalTo: host.trailingAnchor),
            topAnchor.constraint(equalTo: host.topAnchor),
            bottomAnchor.constraint(equalTo: host.bottomAnchor),
            edges.topAnchor.constraint(equalTo: topAnchor).withPriority(.defaultHigh),
            edges.bottomAnchor.constraint(equalTo: bottomAnchor).withPriority(.defaultHigh),
            edges.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.margin).withPriority(.defaultHigh),
            edges.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.margin).withPriority(.defaultHigh),
            edges.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: Self.margin).withPriority(.breakable),
            edges.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Self.margin).withPriority(.breakable),
            underButtonsTop,
            underButtons.leadingAnchor.constraint(equalTo: edges.leadingAnchor),
            underButtons.trailingAnchor.constraint(equalTo: edges.trailingAnchor),
            underButtons.bottomAnchor.constraint(equalTo: edges.bottomAnchor).withPriority(.breakable),
        ])
        followSafeArea()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Puts `view` over the picture at `place`, and moves it along when the picture changes shape.
    func hold(_ view: UIView, at place: Place) {
        guard let host = superview else { return }
        view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(view)
        let constraints = constraints(for: view, at: place)
        NSLayoutConstraint.activate(constraints)
        held.removeAll { $0.view?.superview !== host }
        held.append(Held(view: view, place: place, constraints: constraints))
    }

    /// `deck` only when it shares a view tree with `host`: a phone without a fold makes a deck it never shows, and pinning a view to
    /// one in no common tree raises and ends the app.
    static func anchor(_ deck: UIView?, sharingTreeWith host: UIView) -> UIView? {
        var ancestor = deck?.superview
        while let view = ancestor {
            if host.isDescendant(of: view) { return deck }
            ancestor = view.superview
        }
        return nil
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        followSafeArea()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let low = isLow(bounds)
        guard low != isLow else { return }
        isLow = low
        placeUnderButtons()
        placeAgain()
    }

    private func isLow(_ bounds: CGRect) -> Bool {
        bounds.height > 0 && bounds.height < Self.lowHeight
    }

    private func placeUnderButtons() {
        underButtonsTop.constant = (isLow ? Self.lowTopButtons : Self.topButtons) + Self.gap
    }

    private func placeAgain() {
        held.removeAll { $0.view?.superview !== superview }
        for index in held.indices {
            guard let view = held[index].view else { continue }
            NSLayoutConstraint.deactivate(held[index].constraints)
            held[index].constraints = constraints(for: view, at: held[index].place)
            NSLayoutConstraint.activate(held[index].constraints)
        }
    }

    /// Takes the player's safe area once the overlay is on screen; before that the two share no view tree.
    private func followSafeArea() {
        NSLayoutConstraint.deactivate(safeAreaConstraints)
        safeAreaConstraints = []
        guard window != nil, let player = sequence(first: self as UIView, next: \.superview).first(where: { $0.next is AVPlayerViewController }) else { return }
        let safe = player.safeAreaLayoutGuide
        safeAreaConstraints = [
            edges.topAnchor.constraint(equalTo: safe.topAnchor).withPriority(.breakable),
            edges.bottomAnchor.constraint(equalTo: safe.bottomAnchor).withPriority(.breakable),
            edges.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor).withPriority(.breakable),
            edges.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor).withPriority(.breakable),
        ]
        NSLayoutConstraint.activate(safeAreaConstraints)
    }

    private func constraints(for view: UIView, at place: Place) -> [NSLayoutConstraint] {
        let row = -Self.overTransport
        let overRow = row - SkipPillView.height - Self.gap
        let trailing = view.trailingAnchor.constraint(equalTo: edges.trailingAnchor)
        switch place {
        case .column:
            return [trailing, isLow ? view.bottomAnchor.constraint(equalTo: edges.bottomAnchor, constant: overRow) : view.centerYAnchor.constraint(equalTo: centerYAnchor)]
        case .channels:
            return [trailing, isLow ? view.bottomAnchor.constraint(equalTo: edges.bottomAnchor, constant: row) : view.centerYAnchor.constraint(equalTo: centerYAnchor)]
        case .skip:
            return [trailing, view.bottomAnchor.constraint(equalTo: edges.bottomAnchor, constant: row)]
        case .credits:
            return [
                isLow ? view.trailingAnchor.constraint(lessThanOrEqualTo: edges.trailingAnchor) : trailing,
                isLow ? view.leadingAnchor.constraint(equalTo: edges.leadingAnchor) : view.leadingAnchor.constraint(greaterThanOrEqualTo: edges.leadingAnchor),
                view.bottomAnchor.constraint(equalTo: edges.bottomAnchor, constant: isLow ? row : overRow),
            ]
        }
    }
}

extension UILayoutPriority {
    /// Holds like a required constraint but gives way without a word while the player has no size, as it does while it comes and goes.
    fileprivate static let breakable = UILayoutPriority(999)
}
