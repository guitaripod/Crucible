import CrucibleCore
@preconcurrency import UIKit

/// How something the viewer has blurred says so: a small capsule with a closed eye over the middle of what is out of focus, or the
/// eye alone where the words do not fit.
package final class CoverBadgeView: UIView {
    private let icon = UIImageView()
    private let label = UILabel()
    private let row = UIStackView()
    private var words: String?

    package init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        backgroundColor = Theme.Color.surfaceHigh.withAlphaComponent(0.88)
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = Theme.Color.separator.cgColor
        icon.image = UIImage(systemName: "eye.slash", withConfiguration: UIImage.SymbolConfiguration(font: Theme.Font.footnoteSemibold, scale: .medium))
        icon.tintColor = Theme.Color.labelSecondary
        icon.contentMode = .center
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.font = Theme.Font.footnoteSemibold
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.label
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        row.addArrangedSubview(icon)
        row.addArrangedSubview(label)
        row.alignment = .center
        row.spacing = Theme.Space.xs - 2
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.xs - 1),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: 1 - Theme.Space.xs),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.s),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.s),
        ])
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: CoverBadgeView, _: UITraitCollection) in
            view.layer.borderColor = Theme.Color.separator.cgColor
        }
    }

    @available(*, unavailable)
    package required init?(coder: NSCoder) { fatalError() }

    /// Says `words`, or only shows the eye when `width` is too narrow for them.
    package func show(_ words: String?, within width: CGFloat) {
        if words != self.words {
            self.words = words
            label.text = words
        }
        label.isHidden = false
        let needed = systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width
        label.isHidden = needed > width
    }

    package override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }
}
