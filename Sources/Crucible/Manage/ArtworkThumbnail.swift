import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// One picture in Change Artwork's grid: ringed and named when the title uses it now, with a circle to check while several
/// are being picked.
struct ArtworkThumbnailConfiguration: UIContentConfiguration, Hashable {
    var path: String?
    var isWide: Bool
    var isInUse: Bool
    var isPicking = false
    var isPicked = false

    func makeContentView() -> UIView & UIContentView { ArtworkThumbnailView(self) }

    func updated(for state: UIConfigurationState) -> ArtworkThumbnailConfiguration {
        guard let cell = state as? UICellConfigurationState else { return self }
        var updated = self
        updated.isPicking = cell.isEditing
        updated.isPicked = cell.isEditing && cell.isSelected
        return updated
    }
}

final class ArtworkThumbnailView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    let imageView = UIImageView()
    private let badge = UIButton(configuration: ArtworkThumbnailView.badgeConfiguration())
    private let mark = UIImageView()
    private var shownPath: String?
    private var imageTask: Task<Void, Never>?

    init(_ configuration: ArtworkThumbnailConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = Theme.Color.surfaceRaised
        imageView.layer.cornerRadius = Theme.Radius.s
        imageView.layer.cornerCurve = .continuous
        imageView.liftsOnHover(cornerRadius: Theme.Radius.s)
        badge.isUserInteractionEnabled = false
        mark.contentMode = .center
        mark.layer.shadowOpacity = 0.35
        mark.layer.shadowRadius = 3
        mark.layer.shadowOffset = .zero
        [imageView, badge, mark].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            badge.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7),
            badge.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
            badge.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -7),
            mark.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
            mark.topAnchor.constraint(equalTo: topAnchor, constant: 7),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { imageTask?.cancel() }

    private static func badgeConfiguration() -> UIButton.Configuration {
        var badge = UIButton.Configuration.filled()
        badge.title = ArtworkCopy.inUse
        badge.baseBackgroundColor = Theme.Color.accent
        badge.baseForegroundColor = Theme.Color.onAccent
        badge.cornerStyle = .capsule
        badge.titleLineBreakMode = .byTruncatingTail
        badge.contentInsets = NSDirectionalEdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8)
        badge.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = .systemFont(ofSize: 11, weight: .semibold)
            return outgoing
        }
        return badge
    }

    private static func markImage(isPicked: Bool) -> UIImage? {
        let size = UIImage.SymbolConfiguration(pointSize: 22, weight: .semibold)
        let colors = isPicked ? [Theme.Color.onAccent, Theme.Color.accent] : [UIColor.white]
        return UIImage(systemName: isPicked ? "checkmark.circle.fill" : "circle", withConfiguration: size.applying(UIImage.SymbolConfiguration(paletteColors: colors)))
    }

    /// The picture as the grid shows it, when it is already decoded.
    static func cached(_ path: String, isWide: Bool) -> UIImage? {
        isWide ? ImageLoader.shared.cachedBackdrop(path: path, width: width(isWide)) : ImageLoader.shared.cachedImage(path: path, width: width(isWide))
    }

    private static func width(_ isWide: Bool) -> Int { isWide ? 600 : 360 }

    private func apply() {
        guard let shown = configuration as? ArtworkThumbnailConfiguration else { return }
        badge.isHidden = !shown.isInUse
        mark.isHidden = !shown.isPicking
        mark.image = shown.isPicking ? Self.markImage(isPicked: shown.isPicked) : nil
        let isRinged = shown.isPicking ? shown.isPicked : shown.isInUse
        imageView.alpha = shown.isPicked ? 0.7 : 1
        imageView.layer.borderWidth = isRinged ? 3 : 1
        imageView.layer.borderColor = (isRinged ? Theme.Color.accent : Theme.Color.artHairline).resolvedColor(with: traitCollection).cgColor
        guard shown.path != shownPath else { return }
        shownPath = shown.path
        imageTask?.cancel()
        imageView.image = shown.path.flatMap { Self.cached($0, isWide: shown.isWide) }
        guard imageView.image == nil, let path = shown.path else { return }
        imageTask = Task { [weak self] in
            let width = Self.width(shown.isWide)
            let image = shown.isWide ? await ImageLoader.shared.loadBackdrop(path: path, width: width) : await ImageLoader.shared.loadImage(path: path, width: width)
            guard let self, !Task.isCancelled else { return }
            imageView.image = image
        }
    }
}
