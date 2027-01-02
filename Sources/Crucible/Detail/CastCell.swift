import CrucibleCore
import CrucibleDesign
import UIKit

struct CastContentConfiguration: UIContentConfiguration, Hashable {
    /// Whether a finger or pointer holds the card down.
    var isPressed = false
    var thumbPath: String?
    var name: String = ""
    var role: String?

    func makeContentView() -> UIView & UIContentView {
        CastContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> CastContentConfiguration {
        var updated = self
        updated.isPressed = state.isPressed
        return updated
    }
}

final class CastContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private static let avatarSize = Theme.Size.castAvatar

    private let avatar = CastAvatarView()
    /// The round picture, which the person's page zooms out of.
    var avatarView: UIView { avatar }
    private let initialsLabel = UILabel()
    private let photoView = UIImageView()
    private let nameLabel = UILabel()
    private let roleLabel = UILabel()
    private var imageTask: Task<Void, Never>?
    private var currentPath: String? = "__unset__"

    init(configuration: CastContentConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        setupViews()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { imageTask?.cancel() }

    private func setupViews() {
        let size = Self.avatarSize
        avatar.layer.cornerRadius = size / 2
        avatar.hoverStyle = UIHoverStyle(effect: .lift, shape: .capsule)
        avatar.layer.borderWidth = 1
        avatar.layer.borderColor = Theme.Color.artHairline.cgColor
        avatar.clipsToBounds = true
        avatar.translatesAutoresizingMaskIntoConstraints = false

        initialsLabel.font = Theme.Font.scaled(.title2, 22, .bold, maximum: 26)
        initialsLabel.textColor = Theme.Color.onArt.withAlphaComponent(0.92)
        initialsLabel.textAlignment = .center
        initialsLabel.translatesAutoresizingMaskIntoConstraints = false

        photoView.contentMode = .scaleAspectFill
        photoView.clipsToBounds = true
        photoView.translatesAutoresizingMaskIntoConstraints = false

        avatar.addSubview(initialsLabel)
        avatar.addSubview(photoView)

        nameLabel.font = Theme.Font.caption1
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.textColor = Theme.Color.label
        nameLabel.numberOfLines = 2
        nameLabel.textAlignment = .center

        roleLabel.font = Theme.Font.caption2Regular
        roleLabel.adjustsFontForContentSizeCategory = true
        roleLabel.textColor = Theme.Color.labelSecondary
        roleLabel.numberOfLines = 2
        roleLabel.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [avatar, nameLabel, roleLabel])
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 0
        stack.setCustomSpacing(6, after: avatar)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: size),
            avatar.heightAnchor.constraint(equalToConstant: size),
            initialsLabel.leadingAnchor.constraint(equalTo: avatar.leadingAnchor),
            initialsLabel.trailingAnchor.constraint(equalTo: avatar.trailingAnchor),
            initialsLabel.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
            photoView.topAnchor.constraint(equalTo: avatar.topAnchor),
            photoView.leadingAnchor.constraint(equalTo: avatar.leadingAnchor),
            photoView.trailingAnchor.constraint(equalTo: avatar.trailingAnchor),
            photoView.bottomAnchor.constraint(equalTo: avatar.bottomAnchor),
            nameLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            roleLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
        ])

        isAccessibilityElement = true
    }

    private func apply() {
        guard let config = configuration as? CastContentConfiguration else { return }
        avatar.showsPress(config.isPressed)
        nameLabel.text = config.name
        roleLabel.text = config.role
        roleLabel.isHidden = (config.role ?? "").isEmpty
        initialsLabel.text = DetailFormat.initials(config.name)
        avatar.paint(for: config.name)
        accessibilityLabel = [config.name, config.role].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        loadThumb(config.thumbPath)
    }

    private func loadThumb(_ path: String?) {
        guard path != currentPath else { return }
        imageTask?.cancel()
        imageTask = nil
        currentPath = path
        photoView.image = path.flatMap { ImageLoader.shared.cachedImage(path: $0, width: Int(Self.avatarSize * 3)) }
        photoView.isHidden = photoView.image == nil
        photoView.alpha = 1
        guard let path, !path.isEmpty, photoView.image == nil else { return }
        imageTask = Task { [weak self] in
            let image = await ImageLoader.shared.loadImage(path: path, width: Int(Self.avatarSize * 3))
            guard !Task.isCancelled, let self, let image else { return }
            self.reveal(image)
        }
    }

    /// Fades a photo that arrived after the card appeared in over the initials; one already cached shows at once.
    private func reveal(_ image: UIImage) {
        photoView.image = image
        photoView.isHidden = false
        photoView.alpha = 1
        guard !UIAccessibility.isReduceMotionEnabled, window != nil else { return }
        photoView.alpha = 0
        UIView.animate(withDuration: 0.22, delay: 0, options: [.allowUserInteraction, .curveEaseOut]) {
            self.photoView.alpha = 1
        }
    }
}

/// The round ground a person's initials stand on, in the two colours their name gives. The gradient is the view's own layer, so it is as
/// large as the view from the first layout on: a layer of its own, sized by the cell around it, could stay empty under white initials.
private final class CastAvatarView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }

    func paint(for name: String) {
        guard let gradient = layer as? CAGradientLayer else { return }
        let palette = CastAvatar.gradient(for: name)
        gradient.startPoint = CGPoint(x: 0, y: 0)
        gradient.endPoint = CGPoint(x: 1, y: 1)
        gradient.colors = [UIColor(hex: palette.start).cgColor, UIColor(hex: palette.end).cgColor]
    }
}
