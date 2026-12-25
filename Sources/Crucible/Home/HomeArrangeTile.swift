import CrucibleCore
import CrucibleDesign
import UIKit

/// One of Home's rows while they are arranged: its name, a strip of what it holds and whether Home shows it.
struct HomeArrangeTile: UIContentConfiguration {
    var row: HomeRow
    var artwork: [String]
    var isOn: Bool
    var index: Int
    var onToggle: (() -> Void)?

    func makeContentView() -> UIView & UIContentView { HomeArrangeTileView(configuration: self) }
    func updated(for state: UIConfigurationState) -> HomeArrangeTile { self }
}

final class HomeArrangeTileView: UIView, UIContentView {
    private static let thumbs = 5

    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let card = UIView()
    private let symbol = UIImageView()
    private let title = UILabel()
    private let toggle = UIButton(configuration: .plain())
    private let strip = UIStackView()
    private var thumbs: [UIImageView] = []
    private var shownArtwork: [String] = []
    private var artworkTask: Task<Void, Never>?

    init(configuration: HomeArrangeTile) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        setupViews()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { artworkTask?.cancel() }

    /// A layer drops its animations whenever it leaves the window, so the wiggle starts again each time the tile comes back.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        Wiggle.stop(card)
        if window != nil { startWiggling() }
    }

    private func setupViews() {
        card.backgroundColor = Theme.Color.surface
        card.layer.cornerRadius = Theme.Radius.m
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.allowsEdgeAntialiasing = true
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        symbol.tintColor = Theme.Color.accentText
        symbol.contentMode = .center
        symbol.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .body, scale: .medium)
        symbol.setContentHuggingPriority(.required, for: .horizontal)
        symbol.widthAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
        title.font = Theme.Font.scaled(.body, 17, .semibold)
        title.adjustsFontForContentSizeCategory = true
        title.textColor = Theme.Color.label
        title.numberOfLines = 2
        toggle.setContentHuggingPriority(.required, for: .horizontal)
        toggle.addAction(UIAction { [weak self] _ in
            Haptics.selection()
            (self?.configuration as? HomeArrangeTile)?.onToggle?()
        }, for: .primaryActionTriggered)

        let heading = UIStackView(arrangedSubviews: [symbol, title, toggle])
        heading.alignment = .center
        heading.spacing = Theme.Space.xs

        strip.spacing = Theme.Space.xxs + 2
        strip.distribution = .fillEqually
        for _ in 0..<Self.thumbs {
            let thumb = UIImageView()
            thumb.contentMode = .scaleAspectFill
            thumb.clipsToBounds = true
            thumb.layer.cornerRadius = 6
            thumb.layer.cornerCurve = .continuous
            thumb.backgroundColor = Theme.Color.surfaceRaised
            thumbs.append(thumb)
            strip.addArrangedSubview(thumb)
        }
        let shape = thumbs[0].heightAnchor.constraint(equalTo: thumbs[0].widthAnchor, multiplier: 9.0 / 16.0)
        shape.priority = .required - 1
        shape.isActive = true

        let column = UIStackView(arrangedSubviews: [heading, strip])
        column.axis = .vertical
        column.spacing = Theme.Space.xs
        column.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(column)
        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.xxs),
            card.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.xxs),
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            column.topAnchor.constraint(equalTo: card.topAnchor, constant: Theme.Space.xs),
            column.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Theme.Space.s),
            column.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Theme.Space.s),
            column.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Theme.Space.s),
        ])
    }

    private func apply() {
        guard let config = configuration as? HomeArrangeTile else { return }
        title.text = config.row.title
        symbol.image = UIImage(systemName: config.row.symbol)
        card.layer.borderColor = Theme.Color.separator.resolvedColor(with: traitCollection).cgColor
        var look = UIButton.Configuration.plain()
        look.image = UIImage(systemName: config.isOn ? "eye" : "eye.slash")
        look.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(textStyle: .body, scale: .medium)
        look.baseForegroundColor = config.isOn ? Theme.Color.accentText : Theme.Color.labelSecondary
        toggle.configuration = look
        for view in [symbol, title, strip] { view.alpha = config.isOn ? 1 : 0.4 }
        strip.isHidden = config.artwork.isEmpty
        toggle.accessibilityLabel = config.row.title
        toggle.accessibilityValue = config.isOn ? String(localized: "On") : String(localized: "Off")
        toggle.accessibilityIdentifier = "home.arrange.toggle.\(config.row.rawValue)"
        showArtwork(config.artwork)
        startWiggling()
    }

    private func startWiggling() {
        guard let config = configuration as? HomeArrangeTile else { return }
        Wiggle.start(card, index: config.index, degrees: 0.45)
    }

    private func showArtwork(_ paths: [String]) {
        guard paths != shownArtwork else { return }
        shownArtwork = paths
        artworkTask?.cancel()
        for (index, thumb) in thumbs.enumerated() {
            thumb.image = nil
            thumb.alpha = index < paths.count ? 1 : 0
        }
        artworkTask = Task { [weak self] in
            for (index, path) in paths.prefix(Self.thumbs).enumerated() {
                let image = await ImageLoader.shared.loadBackdrop(path: path, width: 240)
                guard !Task.isCancelled, let self else { return }
                thumbs[index].image = image
            }
        }
    }
}
