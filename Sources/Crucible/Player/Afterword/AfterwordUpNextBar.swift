import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The next episode, waiting under the comments until the viewer is done with them: its picture, its name and Play.
@MainActor
final class AfterwordUpNextBar: UIView {
    static let height: CGFloat = 64

    private let thumb = UIImageView()
    private let eyebrow = UILabel()
    private let title = UILabel()
    private var imageTask: Task<Void, Never>?
    var onPlay: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        let glass = Glass.effectView(fallback: .systemThinMaterialDark, interactive: false)
        glass.clipsToBounds = true
        glass.translatesAutoresizingMaskIntoConstraints = false
        if #available(iOS 26.0, *) {
            glass.cornerConfiguration = .corners(radius: .fixed(22))
        } else {
            glass.layer.cornerRadius = 22
            glass.layer.cornerCurve = .continuous
        }
        addSubview(glass)

        thumb.contentMode = .scaleAspectFill
        thumb.clipsToBounds = true
        thumb.backgroundColor = Theme.Color.surfaceHigh
        thumb.layer.cornerRadius = 10
        thumb.layer.cornerCurve = .continuous
        thumb.ignoreIntrinsicSize()
        eyebrow.font = Theme.Font.caption2
        eyebrow.textColor = Theme.Color.accent
        title.font = Theme.Font.subheadlineSemibold
        title.textColor = Theme.Color.label
        [eyebrow, title].forEach { $0.adjustsFontForContentSizeCategory = true; $0.maximumContentSizeCategory = .extraExtraExtraLarge }
        let texts = UIStackView(arrangedSubviews: [eyebrow, title])
        texts.axis = .vertical
        texts.spacing = 1
        texts.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        var config = ThemeButton.primaryConfiguration(title: String(localized: "Play"), symbol: "play.fill")
        config.contentInsets = NSDirectionalEdgeInsets(top: 9, leading: 16, bottom: 9, trailing: 18)
        config.imagePadding = 6
        let play = UIButton(configuration: config, primaryAction: UIAction { [weak self] _ in
            Haptics.light()
            self?.onPlay?()
        })
        play.isPointerInteractionEnabled = true
        play.accessibilityIdentifier = "afterword.playNext"
        play.setContentHuggingPriority(.required, for: .horizontal)
        play.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView(arrangedSubviews: [thumb, texts, play])
        row.spacing = Theme.Space.s
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(row)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            thumb.widthAnchor.constraint(equalToConstant: 78),
            thumb.heightAnchor.constraint(equalToConstant: 44),
            row.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: glass.contentView.centerYAnchor),
        ])
        accessibilityIdentifier = "afterword.upNext"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { imageTask?.cancel() }

    func show(_ offer: UpNextOffer) {
        let episode = offer.episode
        let code = Formatters.episodeCode(episode.parentIndex, episode.index)
        eyebrow.text = [UpNextText.eyebrow(asksStillWatching: false), code].compactMap { $0 }.joined(separator: " \u{00B7} ")
        title.text = episode.visibleTitle
        imageTask?.cancel()
        guard let path = episode.visibleThumb else { return }
        imageTask = Task { [weak self] in
            let image = await ImageLoader.shared.loadBackdrop(path: path, width: 256)
            guard !Task.isCancelled, let image else { return }
            self?.thumb.image = image
        }
    }
}
