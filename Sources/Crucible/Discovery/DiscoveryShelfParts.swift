import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The top of a Discover shelf: the red Trakt eyebrow, the shelf's name and subtitle, and the way to its whole chart.
final class DiscoveryShelfHeaderView: UICollectionReusableView {
    static let reuseIdentifier = "discovery.shelf.header"

    var onAction: (() -> Void)?

    private let eyebrowLabel = UILabel()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let actionButton = UIButton(configuration: .plain())
    private var shelfTitle = ""
    private var actionTitle: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        onAction = nil
        shelfTitle = ""
        actionTitle = nil
        titleLabel.text = nil
        subtitleLabel.text = nil
        subtitleLabel.isHidden = true
        actionButton.isHidden = true
    }

    func configure(title: String, subtitle: String?, actionTitle: String?) {
        shelfTitle = title
        self.actionTitle = actionTitle
        titleLabel.text = title
        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = (subtitle ?? "").isEmpty
        applyActionTitle()
    }

    private func setupViews() {
        applyEyebrow()

        titleLabel.font = DiscoveryType.shelfTitle
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = 2
        titleLabel.accessibilityTraits = .header
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        subtitleLabel.font = DiscoveryType.shelfSubtitle
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.textColor = Theme.Color.labelSecondary
        subtitleLabel.numberOfLines = 2
        subtitleLabel.isHidden = true

        actionButton.setContentHuggingPriority(.required, for: .horizontal)
        actionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        actionButton.isPointerInteractionEnabled = true
        actionButton.isHidden = true
        actionButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.minTarget).isActive = true
        actionButton.addAction(UIAction { [weak self] _ in self?.onAction?() }, for: .primaryActionTriggered)

        let titleRow = UIStackView(arrangedSubviews: [titleLabel, actionButton])
        titleRow.axis = .horizontal
        titleRow.alignment = .center
        titleRow.spacing = 8

        let stack = UIStackView(arrangedSubviews: [eyebrowLabel, titleRow, subtitleLabel])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 2
        stack.setCustomSpacing(2, after: eyebrowLabel)
        stack.setCustomSpacing(2, after: titleRow)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitUserInterfaceStyle.self]) { (view: DiscoveryShelfHeaderView, _: UITraitCollection) in
            view.applyEyebrow()
            view.applyActionTitle()
        }
    }

    private func applyEyebrow() {
        eyebrowLabel.attributedText = NSAttributedString(
            string: TraktCopy.name.uppercased(),
            attributes: [
                .font: DiscoveryType.eyebrow,
                .foregroundColor: DiscoveryPalette.accentText.resolvedColor(with: traitCollection),
                .kern: 1.4,
            ]
        )
    }

    private func applyActionTitle() {
        guard let actionTitle, !actionTitle.isEmpty else {
            actionButton.isHidden = true
            actionButton.configuration = nil
            return
        }
        actionButton.isHidden = false
        var config = UIButton.Configuration.plain()
        config.title = actionTitle
        config.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))
        config.imagePlacement = .trailing
        config.imagePadding = 3
        config.baseForegroundColor = DiscoveryPalette.accentText.resolvedColor(with: traitCollection)
        config.contentInsets = NSDirectionalEdgeInsets(top: 11, leading: 8, bottom: 11, trailing: 0)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = DiscoveryType.cardTitle
            return outgoing
        }
        actionButton.configuration = config
        actionButton.accessibilityLabel = "\(actionTitle) \(shelfTitle)"
    }
}

/// The Discover feed while Trakt is not connected: Trakt's mark, what the tab gives, the way to connect it, and a line for
/// whatever else has to be said about this build.
final class DiscoveryConnectView: UIView {
    var secondaryLine: String? {
        didSet { applySecondaryLine() }
    }

    private let onConnect: () -> Void
    private let card = UIView()
    private let mark = UIImageView()
    private let titleLabel = UILabel()
    private let storyLabel = UILabel()
    private let connectButton = UIButton()
    private let secondaryLabel = UILabel()

    init(onConnect: @escaping () -> Void) {
        self.onConnect = onConnect
        super.init(frame: .zero)
        setupViews()
        applySecondaryLine()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func setupViews() {
        card.backgroundColor = Theme.Color.surface
        card.layer.cornerRadius = Theme.Radius.m
        card.layer.cornerCurve = .continuous
        card.layer.borderWidth = 1
        card.layer.borderColor = Theme.Color.separator.cgColor

        mark.image = BrandMark.trakt.image
        mark.contentMode = .scaleAspectFit
        mark.isAccessibilityElement = false
        mark.heightAnchor.constraint(equalToConstant: 40).isActive = true

        titleLabel.text = DiscoveryCopy.connectTitle
        titleLabel.font = DiscoveryType.shelfTitle
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.Color.label
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 0
        titleLabel.accessibilityTraits = .header

        storyLabel.text = DiscoveryCopy.connectStory
        storyLabel.font = DiscoveryType.body
        storyLabel.adjustsFontForContentSizeCategory = true
        storyLabel.textColor = Theme.Color.labelSecondary
        storyLabel.textAlignment = .center
        storyLabel.numberOfLines = 0

        DiscoveryStyle.applyPrimary(connectButton, title: TraktCopy.connect, symbol: "link")
        connectButton.isPointerInteractionEnabled = true
        connectButton.accessibilityIdentifier = "discover.connect"
        connectButton.addAction(UIAction { [weak self] _ in self?.onConnect() }, for: .primaryActionTriggered)
        connectButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.primaryButtonHeight).isActive = true

        secondaryLabel.font = Theme.Font.footnote
        secondaryLabel.adjustsFontForContentSizeCategory = true
        secondaryLabel.textColor = Theme.Color.labelTertiary
        secondaryLabel.textAlignment = .center
        secondaryLabel.numberOfLines = 0
        secondaryLabel.isHidden = true

        let stack = UIStackView(arrangedSubviews: [mark, titleLabel, storyLabel, connectButton, secondaryLabel])
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 8
        stack.setCustomSpacing(12, after: titleLabel)
        stack.setCustomSpacing(20, after: storyLabel)
        stack.setCustomSpacing(12, after: connectButton)
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)

        let fill = card.widthAnchor.constraint(equalTo: widthAnchor, constant: -32)
        fill.priority = .defaultHigh

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
            card.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 8),
            card.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
            fill,

            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -24),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -24),
        ])
    }

    private func applySecondaryLine() {
        secondaryLabel.text = secondaryLine
        secondaryLabel.isHidden = (secondaryLine ?? "").isEmpty
    }
}

/// A poster place while the Discover feed is on its way: the artwork block and the room its caption takes, under one light.
final class DiscoverySkeletonCell: UICollectionViewCell {
    static let reuseIdentifier = "discovery.skeleton"

    private let canvas = SkeletonCanvasView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func setupViews() {
        contentView.backgroundColor = .clear
        canvas.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(canvas)
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: contentView.topAnchor),
            canvas.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ])

        let poster = canvas.makeBlock(cornerRadius: Theme.Radius.s)
        let titleHeight = ceil(DiscoveryType.cardTitle.lineHeight)
        let metaHeight = ceil(DiscoveryType.cardMeta.lineHeight)
        let lines = UIStackView()
        lines.axis = .vertical
        lines.spacing = 6
        lines.translatesAutoresizingMaskIntoConstraints = false

        canvas.addSubview(poster)
        canvas.addSubview(lines)
        poster.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            poster.topAnchor.constraint(equalTo: canvas.topAnchor),
            poster.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
            poster.trailingAnchor.constraint(equalTo: canvas.trailingAnchor),
            poster.heightAnchor.constraint(equalTo: poster.widthAnchor, multiplier: Theme.Size.posterAspect),

            lines.topAnchor.constraint(equalTo: poster.bottomAnchor, constant: 8),
            lines.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
            lines.trailingAnchor.constraint(equalTo: canvas.trailingAnchor),
        ])

        canvas.addLine(0.92, to: lines, height: titleHeight, cornerRadius: 4)
        canvas.addLine(0.6, to: lines, height: titleHeight, cornerRadius: 4)
        canvas.addLine(0.45, to: lines, height: metaHeight, cornerRadius: 4)
    }
}
