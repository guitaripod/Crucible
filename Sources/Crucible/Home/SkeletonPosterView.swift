import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// A placeholder block for cold-start loading: a raised-surface fill with a 1.4s linear highlight
/// sweep. With Reduce Motion the block stays static.
final class ShimmerView: UIView {
    private let highlight = CAGradientLayer()

    init(cornerRadius: CGFloat = Theme.Radius.s) {
        super.init(frame: .zero)
        backgroundColor = Theme.Color.surfaceRaised
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        clipsToBounds = true
        isAccessibilityElement = false

        highlight.startPoint = CGPoint(x: 0, y: 0.5)
        highlight.endPoint = CGPoint(x: 1, y: 0.5)
        highlight.locations = [0, 0.5, 1]
        layer.addSublayer(highlight)
        applyHighlightColors()

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: ShimmerView, _: UITraitCollection) in
            view.applyHighlightColors()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func applyHighlightColors() {
        traitCollection.performAsCurrent {
            let edge = Theme.Color.surfaceHigh.withAlphaComponent(0).cgColor
            let center = Theme.Color.surfaceHigh.cgColor
            highlight.colors = [edge, center, edge]
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        highlight.frame = bounds
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        highlight.removeAllAnimations()
        if window != nil {
            startAnimating()
        }
    }

    private func startAnimating() {
        guard !UIAccessibility.isReduceMotionEnabled else {
            highlight.isHidden = true
            return
        }
        highlight.isHidden = false
        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.preferredFrameRateRange = MidgarFrameRate.drift.range()
        sweep.fromValue = [-1.0, -0.5, 0.0]
        sweep.toValue = [1.0, 1.5, 2.0]
        sweep.duration = 1.4
        sweep.timingFunction = CAMediaTimingFunction(name: .linear)
        sweep.repeatCount = .infinity
        highlight.add(sweep, forKey: "shimmer")
    }
}

/// Cold-start Home placeholder in the shape of what comes: the stage's words where they will stand, a section title and two
/// landscape cards.
struct HomeSkeletonConfiguration: UIContentConfiguration, Hashable {
    let isUpright: Bool
    /// The stage's room under the bars.
    let stageHeight: CGFloat

    func makeContentView() -> UIView & UIContentView {
        HomeSkeletonContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> HomeSkeletonConfiguration {
        self
    }
}

final class HomeSkeletonContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let words = UIStackView()
    private var stageFoot: NSLayoutConstraint!
    private var centred: NSLayoutConstraint!
    private var leading: NSLayoutConstraint!

    init(configuration: HomeSkeletonConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        clipsToBounds = true
        isAccessibilityElement = true
        accessibilityLabel = String(localized: "Loading")
        accessibilityTraits = .updatesFrequently

        [
            Self.block(width: 240, height: 64, radius: Theme.Radius.s), Self.block(width: 170, height: 14, radius: Theme.Radius.xs),
            Self.block(width: 230, height: Theme.Size.primaryButtonHeight, radius: Theme.Size.primaryButtonHeight / 2),
        ].forEach(words.addArrangedSubview)
        words.axis = .vertical
        words.spacing = Theme.Space.m
        let title = Self.block(width: 170, height: 20, radius: Theme.Radius.xs)
        let rail = UIStackView(arrangedSubviews: (0..<2).map { _ in
            Self.block(width: Theme.Size.landscapeCardWidth, height: Theme.Size.landscapeCardHeight, radius: 12)
        })
        rail.spacing = Theme.Space.s
        [words, title, rail].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        stageFoot = words.bottomAnchor.constraint(equalTo: topAnchor, constant: 0)
        centred = words.centerXAnchor.constraint(equalTo: centerXAnchor)
        leading = words.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m)
        NSLayoutConstraint.activate([
            stageFoot,
            title.topAnchor.constraint(equalTo: words.bottomAnchor, constant: Theme.Space.xl),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            rail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: Theme.Space.s),
            rail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            rail.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private static func block(width: CGFloat, height: CGFloat, radius: CGFloat) -> UIView {
        let block = ShimmerView(cornerRadius: radius)
        NSLayoutConstraint.activate([block.widthAnchor.constraint(equalToConstant: width), block.heightAnchor.constraint(equalToConstant: height)])
        return block
    }

    private func apply() {
        guard let configuration = configuration as? HomeSkeletonConfiguration else { return }
        stageFoot.constant = configuration.stageHeight - Theme.Space.l
        words.alignment = configuration.isUpright ? .center : .leading
        leading.isActive = !configuration.isUpright
        centred.isActive = configuration.isUpright
    }
}
