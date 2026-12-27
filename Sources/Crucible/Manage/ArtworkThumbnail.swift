import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// One picture in Change Artwork's strip: ringed while it is the one shown large, checked when the title uses it now.
struct ArtworkThumbnailConfiguration: UIContentConfiguration, Hashable {
    var path: String?
    var isWide: Bool
    var isInUse: Bool
    var isLooked: Bool

    func makeContentView() -> UIView & UIContentView { ArtworkThumbnailView(self) }
    func updated(for state: UIConfigurationState) -> ArtworkThumbnailConfiguration { self }
}

final class ArtworkThumbnailView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let imageView = UIImageView()
    private let mark = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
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
        mark.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold)
            .applying(UIImage.SymbolConfiguration(paletteColors: [Theme.Color.onAccent, Theme.Color.accent]))
        [imageView, mark].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
            mark.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            mark.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { imageTask?.cancel() }

    /// The picture as the strip shows it, when it is already decoded.
    static func cached(_ path: String, isWide: Bool) -> UIImage? {
        isWide ? ImageLoader.shared.cachedBackdrop(path: path, width: width(isWide)) : ImageLoader.shared.cachedImage(path: path, width: width(isWide))
    }

    private static func width(_ isWide: Bool) -> Int { isWide ? 600 : 360 }

    private func apply() {
        guard let shown = configuration as? ArtworkThumbnailConfiguration else { return }
        mark.isHidden = !shown.isInUse
        imageView.layer.borderWidth = shown.isLooked ? 3 : 1
        imageView.layer.borderColor = (shown.isLooked ? Theme.Color.accent : Theme.Color.artHairline).resolvedColor(with: traitCollection).cgColor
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
