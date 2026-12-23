import CrucibleCore
@preconcurrency import UIKit

/// Holds a view that may be out of focus. While it is covered, a blurred picture of it stands in its place, at the same size, with
/// a capsule over it that says what is behind; a tap anywhere on it asks to see it.
package final class CoverableView: UIView {
    package let content: UIView
    /// What a tap on it does while it is covered.
    package var onOpen: (() -> Void)?

    private let haze = CALayer()
    private let badge = CoverBadgeView()
    private let veil = UIControl()
    private let sigma: CGFloat
    private var words: String?

    package var isCovered: Bool { words != nil }

    /// `sigma` is how far out of focus the content is drawn.
    package init(_ content: UIView, sigma: CGFloat = SoftFocus.sigma(for: Theme.Font.title3)) {
        self.content = content
        self.sigma = sigma
        super.init(frame: .zero)
        content.translatesAutoresizingMaskIntoConstraints = false
        veil.translatesAutoresizingMaskIntoConstraints = false
        badge.translatesAutoresizingMaskIntoConstraints = false
        haze.contentsGravity = .resize
        addSubview(content)
        layer.addSublayer(haze)
        addSubview(veil)
        veil.addSubview(badge)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            veil.topAnchor.constraint(equalTo: topAnchor),
            veil.bottomAnchor.constraint(equalTo: bottomAnchor),
            veil.leadingAnchor.constraint(equalTo: leadingAnchor),
            veil.trailingAnchor.constraint(equalTo: trailingAnchor),
            badge.centerXAnchor.constraint(equalTo: veil.centerXAnchor),
            badge.centerYAnchor.constraint(equalTo: veil.centerYAnchor),
        ])
        veil.isHidden = true
        veil.isAccessibilityElement = true
        veil.accessibilityTraits = .button
        veil.accessibilityHint = CoverCopy.openHint
        veil.addAction(UIAction { [weak self] _ in
            Haptics.light()
            self?.onOpen?()
        }, for: .touchUpInside)
        registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self]) { (view: CoverableView, _: UITraitCollection) in
            view.setNeedsLayout()
        }
    }

    @available(*, unavailable)
    package required init?(coder: NSCoder) { fatalError() }

    /// Draws the content out of focus under `words`, or in focus for nil. Called after the content changed, it takes a new picture.
    /// Without `showsBadge` the words are only spoken, for two things covered side by side that need saying once.
    package func cover(_ words: String?, showsBadge: Bool = true) {
        let wasCovered = isCovered
        self.words = words
        badge.isHidden = !showsBadge
        veil.accessibilityLabel = words
        if wasCovered, words == nil, window != nil {
            UIView.transition(with: self, duration: UIAccessibility.isReduceMotionEnabled ? 0.2 : 0.35, options: [.transitionCrossDissolve, .allowUserInteraction]) { self.settle() }
        } else {
            settle()
        }
        setNeedsLayout()
    }

    private func settle() {
        content.alpha = isCovered ? 0 : 1
        content.accessibilityElementsHidden = isCovered
        veil.isHidden = !isCovered
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        haze.isHidden = !isCovered
        if !isCovered { haze.contents = nil }
        CATransaction.commit()
    }

    package override func layoutSubviews() {
        super.layoutSubviews()
        guard isCovered else { return }
        content.layoutIfNeeded()
        let reach = SoftFocus.reach(sigma)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.alpha = 1
        haze.contents = SoftFocus.picture(of: bounds.size, sigma: sigma, reach: reach) {
            guard let context = UIGraphicsGetCurrentContext() else { return }
            content.layer.render(in: context)
        }
        content.alpha = 0
        haze.frame = CGRect(x: -reach, y: -reach, width: ceil(bounds.width + 2 * reach), height: ceil(bounds.height + 2 * reach))
        CATransaction.commit()
        badge.show(words, within: bounds.width)
    }
}
