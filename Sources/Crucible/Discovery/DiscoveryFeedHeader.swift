import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// The top of the Discover feed: the Movies and Shows switch, the genre chips the viewer narrows by, the filter button and,
/// when Seerr has requests on their way, the strip that opens them.
final class DiscoveryFeedHeaderCell: UICollectionViewCell {
    static let reuseIdentifier = "discovery.feed.header"
    static let allChipID = "all"

    private let kindSwitch = DiscoveryKindSwitchView()
    private let chips = FilterChipsView()
    private let filterButton = UIButton(configuration: .plain())
    private let filterDot = UIView()
    private let requestsButton = UIButton(configuration: .plain())
    private let stack = UIStackView()

    private var onKind: ((DiscoveryKind) -> Void)?
    private var onGenre: ((String?) -> Void)?
    private var onFilters: (() -> Void)?
    private var onRequests: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(
        kind: DiscoveryKind,
        genres: [DiscoveryOption],
        selectedGenres: Set<String>,
        filtersActive: Bool,
        filtersLoading: Bool,
        requestCount: Int,
        onKind: @escaping (DiscoveryKind) -> Void,
        onGenre: @escaping (String?) -> Void,
        onFilters: @escaping () -> Void,
        onRequests: @escaping () -> Void
    ) {
        self.onKind = onKind
        self.onGenre = onGenre
        self.onFilters = onFilters
        self.onRequests = onRequests
        kindSwitch.select(kind)
        updateFilterButton(active: filtersActive, loading: filtersLoading)
        updateRequests(requestCount)
        var rows = [FilterChipsView.Chip(
            id: Self.allChipID,
            title: DiscoveryCopy.allGenres,
            isSelected: selectedGenres.isEmpty,
            tint: DiscoveryPalette.accent
        )]
        rows.append(contentsOf: genres.map { option in
            FilterChipsView.Chip(
                id: option.slug,
                title: option.name,
                isSelected: selectedGenres.contains(option.slug),
                tint: DiscoveryPalette.accent
            )
        })
        chips.setChips(rows)
    }

    private func setupViews() {
        contentView.backgroundColor = .clear
        kindSwitch.onSelect = { [weak self] kind in self?.onKind?(kind) }

        chips.accessibilityIdentifier = "discover.genres"
        chips.sideInset = 0
        chips.order = ControlOrder(scope: "discoverGenres")
        chips.onSelect = { [weak self] identifier in
            self?.onGenre?(identifier == Self.allChipID ? nil : identifier)
        }

        configureFilterButton()
        configureRequestsButton()

        let topRow = UIStackView(arrangedSubviews: [kindSwitch, UIView(), filterButton])
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = Theme.Space.s
        kindSwitch.widthAnchor.constraint(equalToConstant: 220).isActive = true

        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = Theme.Space.xs
        stack.addArrangedSubview(topRow)
        stack.addArrangedSubview(chips)
        stack.addArrangedSubview(requestsButton)
        stack.setCustomSpacing(Theme.Space.s, after: topRow)
        stack.setCustomSpacing(Theme.Space.xs, after: chips)
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Theme.Space.xs),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Theme.Space.xs),
        ])
    }

    private func configureFilterButton() {
        filterButton.configuration = filterConfiguration(active: false)
        filterButton.translatesAutoresizingMaskIntoConstraints = false
        filterButton.clipsToBounds = false
        filterButton.accessibilityLabel = DiscoveryCopy.filters
        filterButton.accessibilityIdentifier = "discover.filters"
        filterButton.addAction(UIAction { [weak self] _ in self?.onFilters?() }, for: .primaryActionTriggered)

        filterDot.backgroundColor = DiscoveryPalette.accentText
        filterDot.layer.cornerRadius = 4
        filterDot.isUserInteractionEnabled = false
        filterDot.isHidden = true
        filterDot.translatesAutoresizingMaskIntoConstraints = false
        filterButton.addSubview(filterDot)

        NSLayoutConstraint.activate([
            filterButton.widthAnchor.constraint(equalToConstant: Theme.Size.minTarget),
            filterButton.heightAnchor.constraint(equalToConstant: Theme.Size.minTarget),
            filterDot.widthAnchor.constraint(equalToConstant: 8),
            filterDot.heightAnchor.constraint(equalToConstant: 8),
            filterDot.topAnchor.constraint(equalTo: filterButton.topAnchor, constant: 5),
            filterDot.trailingAnchor.constraint(equalTo: filterButton.trailingAnchor, constant: -5),
        ])
    }

    private func configureRequestsButton() {
        requestsButton.isHidden = true
        requestsButton.isPointerInteractionEnabled = true
        requestsButton.accessibilityIdentifier = "discover.requests"
        requestsButton.addAction(UIAction { [weak self] _ in self?.onRequests?() }, for: .primaryActionTriggered)
        requestsButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.minTarget).isActive = true
    }

    private func filterConfiguration(active: Bool) -> UIButton.Configuration {
        var config = UIButton.Configuration.plain()
        config.image = UIImage(
            systemName: "line.3.horizontal.decrease",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)
        )
        config.contentInsets = .zero
        config.baseForegroundColor = active ? DiscoveryPalette.accentText : Theme.Color.label
        return config
    }

    private func updateFilterButton(active: Bool, loading: Bool) {
        filterDot.isHidden = !active
        var config = filterConfiguration(active: active)
        config.showsActivityIndicator = loading
        filterButton.configuration = config
        filterButton.isEnabled = !loading
        filterButton.accessibilityTraits = active ? [.button, .selected] : .button
    }

    private func updateRequests(_ count: Int) {
        requestsButton.isHidden = count == 0
        guard count > 0 else { return }
        var config = UIButton.Configuration.plain()
        config.title = DiscoveryCopy.requestsOnTheirWay(count)
        config.image = UIImage(
            systemName: "arrow.down.circle",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)
        )
        config.imagePadding = 8
        config.baseForegroundColor = DiscoveryPalette.accentText
        config.background.backgroundColor = DiscoveryPalette.accentTint
        config.background.cornerRadius = Theme.Radius.s
        config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.footnoteSemibold
            return outgoing
        }
        requestsButton.configuration = config
    }
}

/// The two-pill Movies and Shows switch at the top of the feed: the chosen kind in Trakt's red inside a raised track.
final class DiscoveryKindSwitchView: UIView {
    var onSelect: ((DiscoveryKind) -> Void)?

    private let movieButton = UIButton(configuration: .plain())
    private let showButton = UIButton(configuration: .plain())
    private let stack = UIStackView()
    private var selectedKind: DiscoveryKind = .movie

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func select(_ kind: DiscoveryKind) {
        selectedKind = kind
        applySelection()
    }

    private func setupViews() {
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = Theme.Color.surfaceRaised
        layer.cornerRadius = 22
        layer.cornerCurve = .continuous

        movieButton.accessibilityIdentifier = "discover.kind.movies"
        movieButton.accessibilityLabel = DiscoveryCopy.movies
        movieButton.addAction(UIAction { [weak self] _ in self?.chose(.movie) }, for: .primaryActionTriggered)
        showButton.accessibilityIdentifier = "discover.kind.shows"
        showButton.accessibilityLabel = DiscoveryCopy.shows
        showButton.addAction(UIAction { [weak self] _ in self?.chose(.show) }, for: .primaryActionTriggered)

        stack.axis = .horizontal
        stack.alignment = .fill
        stack.distribution = .fillEqually
        stack.spacing = 3
        stack.addArrangedSubview(movieButton)
        stack.addArrangedSubview(showButton)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 3),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 3),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3),
            heightAnchor.constraint(equalToConstant: 44),
            movieButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 38),
        ])
        applySelection()
    }

    private func chose(_ kind: DiscoveryKind) {
        guard kind != selectedKind else { return }
        selectedKind = kind
        applySelection()
        Haptics.selection()
        onSelect?(kind)
    }

    private func applySelection() {
        apply(.movie, to: movieButton)
        apply(.show, to: showButton)
    }

    private func apply(_ kind: DiscoveryKind, to button: UIButton) {
        let selected = kind == selectedKind
        button.configuration = FilterChipsView.chipConfiguration(
            title: kind == .movie ? DiscoveryCopy.movies : DiscoveryCopy.shows,
            isSelected: selected,
            tint: DiscoveryPalette.accent
        )
        button.accessibilityTraits = selected ? [.button, .selected] : .button
    }
}

/// The slim line under the feed's header when a refresh failed and the last feed stayed on screen.
final class DiscoveryOfflineNoticeView: UICollectionReusableView {
    static let reuseIdentifier = "discovery.offline.notice"

    private let icon = UIImageView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ text: String) {
        label.text = text
    }

    private func setupViews() {
        icon.image = UIImage(systemName: "wifi.exclamationmark")
        icon.tintColor = Theme.Color.labelSecondary
        icon.contentMode = .scaleAspectFit
        icon.setContentHuggingPriority(.required, for: .horizontal)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 16).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 16).isActive = true

        label.font = Theme.Font.footnote
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.labelSecondary
        label.numberOfLines = 0

        let row = UIStackView(arrangedSubviews: [icon, label])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.xs
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.xs),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.xs),
        ])
    }
}
