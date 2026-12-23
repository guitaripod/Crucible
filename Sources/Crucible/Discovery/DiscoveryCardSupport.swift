import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// An invisible element that reads a card or a hero as one sentence and hands its activation to the cell it sits in.
final class DiscoverySummaryElement: UIView {
    var onActivate: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityActivate() -> Bool {
        guard let onActivate else { return false }
        onActivate()
        return true
    }
}

/// A vertical gradient whose colours are resolved again for each interface style, so a fade into the canvas follows the canvas.
final class DiscoveryGradientView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    private let colors: () -> [UIColor]
    private var locations: [CGFloat] {
        didSet { applyLocations() }
    }

    init(colors: @escaping () -> [UIColor], locations: [CGFloat]) {
        self.colors = colors
        self.locations = locations
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        guard let gradient = layer as? CAGradientLayer else { return }
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        applyColors()
        applyLocations()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: DiscoveryGradientView, _: UITraitCollection) in
            view.applyColors()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func applyColors() {
        traitCollection.performAsCurrent {
            (layer as? CAGradientLayer)?.colors = colors().map(\.cgColor)
        }
    }

    private func applyLocations() {
        (layer as? CAGradientLayer)?.locations = locations.map { NSNumber(value: Double($0)) }
    }
}

/// The colour a title's availability wears: Plex gold on the server, green once ready, Trakt purple on its way, muted when refused.
func discoveryAvailabilityColor(_ availability: DiscoveryAvailability) -> UIColor? {
    switch availability {
    case .onServer:
        return DiscoveryPalette.gold
    case .inSeerr(let state):
        switch state {
        case .available, .partiallyAvailable:
            return DiscoveryPalette.ok
        case .declined, .failed, .blocklisted:
            return UIColor.white.withAlphaComponent(0.7)
        case .notRequested, .pending, .approved, .downloading:
            return DiscoveryPalette.accentOnArt
        }
    case .notAvailable, .unknown:
        return nil
    }
}

/// The Trakt score as a card and a hero read it aloud, or that it is blurred.
func spokenScore(of item: DiscoveryItem) -> String? {
    guard let rating = item.visibleRating else { return nil }
    guard !rating.isCovered else { return CoverCopy.spokenScores }
    guard let value = Int(rating.text.dropLast()) else { return nil }
    return String(localized: "\(value) percent on Trakt", comment: "A Trakt score read aloud on a Discover card, e.g. 84 percent on Trakt")
}

extension UIView {
    /// Lays this view over all four edges of the view that holds it.
    func pinEdges(to container: UIView) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            topAnchor.constraint(equalTo: container.topAnchor),
            leadingAnchor.constraint(equalTo: container.leadingAnchor),
            trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
    }
}
