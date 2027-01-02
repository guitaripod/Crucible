import CrucibleDesign
@preconcurrency import UIKit

/// A choice shown on the clip's own first frame: a look, or a format in its own proportions.
@MainActor
final class ClipSampleButton: UIButton {
    private let picture = UIImageView()
    private let name = UILabel()
    private let detail = UILabel()
    private var pictureWidth: NSLayoutConstraint?
    private var pictureHeight: NSLayoutConstraint?

    /// The room a format's picture may take, whatever its proportions.
    private static let room = CGSize(width: 74, height: 50)

    /// `detail` stands under the name, in place of some of the picture's height.
    init(name text: String, detail line: String? = nil) {
        super.init(frame: .zero)
        picture.contentMode = .scaleAspectFill
        picture.clipsToBounds = true
        picture.backgroundColor = Theme.Color.surfaceHigh
        picture.layer.cornerCurve = .continuous
        picture.layer.borderColor = UIColor(hex: 0xFF9F0A).cgColor
        name.text = text
        name.font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        detail.text = line
        detail.font = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        detail.textColor = Theme.Color.labelTertiary
        for label in [name, detail] { label.textAlignment = .center }
        let column = UIStackView(arrangedSubviews: line == nil ? [picture, name] : [picture, name, detail])
        column.axis = .vertical
        column.alignment = .center
        column.spacing = line == nil ? 5 : 1
        column.setCustomSpacing(5, after: picture)
        column.isUserInteractionEnabled = false
        column.translatesAutoresizingMaskIntoConstraints = false
        addSubview(column)
        let (width, height) = (picture.widthAnchor.constraint(equalToConstant: 60), picture.heightAnchor.constraint(equalToConstant: 60))
        (pictureWidth, pictureHeight) = (width, height)
        NSLayoutConstraint.activate([
            column.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            column.bottomAnchor.constraint(equalTo: bottomAnchor),
            column.leadingAnchor.constraint(equalTo: leadingAnchor),
            column.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 80),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 52),
            width, height,
        ])
        picture.layer.cornerRadius = 12
        isAccessibilityElement = true
        accessibilityLabel = [text, line].compactMap { $0 }.joined(separator: ", ")
        isPointerInteractionEnabled = true
        mark()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isSelected: Bool { didSet { mark() } }

    override var isHighlighted: Bool {
        didSet { UIView.animate(withDuration: 0.15) { [self] in alpha = isHighlighted ? 0.6 : 1 } }
    }

    private func mark() {
        picture.layer.borderWidth = isSelected ? 2.5 : 0
        name.textColor = isSelected ? Theme.Color.accent : Theme.Color.labelSecondary
        accessibilityTraits = isSelected ? [.button, .selected] : .button
    }

    /// Gives the picture the proportions `aspect`, as large as its room lets it be.
    func show(aspect: Double) {
        let height = min(Self.room.height, Self.room.width / aspect)
        pictureWidth?.constant = (height * aspect).rounded()
        pictureHeight?.constant = height.rounded()
        picture.layer.cornerRadius = 6
    }

    func show(sample: CGImage?) {
        guard let sample else { return }
        picture.image = UIImage(cgImage: sample)
    }
}
