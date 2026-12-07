import CrucibleDesign
import UIKit

/// The request an answer belongs to: what was asked and, when the model said anything about the picks, its note.
struct WatchRequestConfiguration: UIContentConfiguration {
    var request: String = ""
    var note: String = ""

    func makeContentView() -> UIView & UIContentView {
        WatchRequestContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> WatchRequestConfiguration {
        self
    }
}

final class WatchRequestContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let cardView = UIView()
    private let quoteView = UIImageView()
    private let requestLabel = UILabel()
    private let noteLabel = UILabel()

    init(configuration: WatchRequestConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        setupViews()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func setupViews() {
        cardView.backgroundColor = Theme.Color.surface
        cardView.layer.cornerRadius = Theme.Radius.m
        cardView.layer.cornerCurve = .continuous
        cardView.layer.borderWidth = 1
        cardView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cardView)
        applyBorder()

        quoteView.image = UIImage(systemName: "text.quote", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .semibold))
        quoteView.tintColor = Theme.Color.accentText
        quoteView.contentMode = .scaleAspectFit
        quoteView.translatesAutoresizingMaskIntoConstraints = false
        quoteView.setContentHuggingPriority(.required, for: .horizontal)

        requestLabel.font = Theme.Font.title3
        requestLabel.textColor = Theme.Color.label
        requestLabel.numberOfLines = 0
        requestLabel.adjustsFontForContentSizeCategory = true

        noteLabel.font = Theme.Font.footnote
        noteLabel.textColor = Theme.Color.labelSecondary
        noteLabel.numberOfLines = 0
        noteLabel.adjustsFontForContentSizeCategory = true

        let text = UIStackView(arrangedSubviews: [requestLabel, noteLabel])
        text.axis = .vertical
        text.spacing = Theme.Space.xs

        let row = UIStackView(arrangedSubviews: [quoteView, text])
        row.axis = .horizontal
        row.alignment = .top
        row.spacing = Theme.Space.s
        row.pin(to: cardView, insets: NSDirectionalEdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 16))

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.xs),
            cardView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.xs),
            cardView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            cardView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m),
            quoteView.widthAnchor.constraint(equalToConstant: 22),
            quoteView.heightAnchor.constraint(equalToConstant: 22),
        ])

        isAccessibilityElement = true
        accessibilityTraits = .header
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: WatchRequestContentView, _: UITraitCollection) in
            view.applyBorder()
        }
    }

    private func apply() {
        guard let configuration = configuration as? WatchRequestConfiguration else { return }
        requestLabel.text = configuration.request
        noteLabel.text = configuration.note
        noteLabel.isHidden = configuration.note.isEmpty
        accessibilityLabel = [configuration.request, configuration.note].filter { !$0.isEmpty }.joined(separator: ". ")
    }

    private func applyBorder() {
        traitCollection.performAsCurrent {
            cardView.layer.borderColor = Theme.Color.separator.cgColor
        }
    }
}

/// The end of an answer: a fresh set of picks for the same request, leaving out the ones already on screen.
struct WatchMoreConfiguration: UIContentConfiguration {
    var isLoading: Bool
    var onAction: @MainActor () -> Void

    func makeContentView() -> UIView & UIContentView {
        WatchMoreContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> WatchMoreConfiguration {
        self
    }
}

final class WatchMoreContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private lazy var button = UIButton(configuration: ThemeButton.glassConfiguration(), primaryAction: UIAction { [weak self] _ in
        (self?.configuration as? WatchMoreConfiguration)?.onAction()
    })

    init(configuration: WatchMoreConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        button.accessibilityIdentifier = "watch.more"
        button.isPointerInteractionEnabled = true
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.xs),
            button.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.m),
            button.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: Theme.Space.m),
            button.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Theme.Space.m),
            button.centerXAnchor.constraint(equalTo: centerXAnchor),
            button.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.minTarget),
        ])
        let fill = button.widthAnchor.constraint(equalTo: widthAnchor, constant: -2 * Theme.Space.m)
        fill.priority = .defaultHigh
        fill.isActive = true
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let configuration = configuration as? WatchMoreConfiguration else { return }
        var buttonConfiguration = ThemeButton.glassConfiguration(title: String(localized: "Something Else"), symbol: configuration.isLoading ? nil : "shuffle")
        buttonConfiguration.showsActivityIndicator = configuration.isLoading
        button.configuration = buttonConfiguration
        button.isEnabled = !configuration.isLoading
    }
}

/// A pick-shaped placeholder while What to Watch reads the library and chooses: the poster and three lines, shimmering
/// until the answer takes their place.
struct WatchSkeletonConfiguration: UIContentConfiguration {
    func makeContentView() -> UIView & UIContentView {
        WatchSkeletonContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> WatchSkeletonConfiguration {
        self
    }
}

final class WatchSkeletonContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration

    init(configuration: WatchSkeletonConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        isAccessibilityElement = false
        isUserInteractionEnabled = false

        let poster = ShimmerView(cornerRadius: Theme.Radius.s)
        let title = ShimmerView(cornerRadius: Theme.Radius.xs)
        let facts = ShimmerView(cornerRadius: Theme.Radius.xs)
        let reason = ShimmerView(cornerRadius: Theme.Radius.xs)
        let lines = UIStackView(arrangedSubviews: [title, facts, reason])
        lines.axis = .vertical
        lines.spacing = Theme.Space.xs
        lines.alignment = .leading
        lines.translatesAutoresizingMaskIntoConstraints = false

        let row = UIStackView(arrangedSubviews: [poster, lines])
        row.axis = .horizontal
        row.alignment = .top
        row.spacing = 14
        row.pin(to: self, insets: NSDirectionalEdgeInsets(top: Theme.Space.s, leading: Theme.Space.l, bottom: Theme.Space.s, trailing: Theme.Space.l))

        NSLayoutConstraint.activate([
            poster.widthAnchor.constraint(equalToConstant: 68),
            poster.heightAnchor.constraint(equalTo: poster.widthAnchor, multiplier: Theme.Size.posterAspect),
            title.widthAnchor.constraint(equalTo: lines.widthAnchor, multiplier: 0.58),
            title.heightAnchor.constraint(equalToConstant: 18),
            facts.widthAnchor.constraint(equalTo: lines.widthAnchor, multiplier: 0.36),
            facts.heightAnchor.constraint(equalToConstant: 12),
            reason.widthAnchor.constraint(equalTo: lines.widthAnchor, multiplier: 0.82),
            reason.heightAnchor.constraint(equalToConstant: 12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
