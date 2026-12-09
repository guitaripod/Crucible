import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The filters of the Discover tab: genres and a decade as chips, a lowest Trakt score and a length as one choice each, and
/// the language, country and network menus. Apply passes the edited filters back; Reset clears them and applies at once.
final class DiscoveryFilterSheet: UIViewController {
    private static let allGenreID = "all"

    private let options: DiscoveryOptions
    private let kind: DiscoveryKind
    private let onApply: (DiscoveryFilters) -> Void
    private var draft: DiscoveryFilters

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private let countLabel = UILabel()
    private let genreFlow = DiscoveryChipFlowView()
    private let decadeFlow = DiscoveryChipFlowView()
    private let ratingFlow = DiscoveryChipFlowView()
    private let runtimeFlow = DiscoveryChipFlowView()
    private let languageRow = DiscoveryFilterMenuRow()
    private let countryRow = DiscoveryFilterMenuRow()
    private let networkRow = DiscoveryFilterMenuRow()

    private init(
        filters: DiscoveryFilters,
        options: DiscoveryOptions,
        kind: DiscoveryKind,
        onApply: @escaping (DiscoveryFilters) -> Void
    ) {
        self.options = options
        self.kind = kind
        self.onApply = onApply
        var starting = filters
        if kind == .movie { starting.network = nil }
        self.draft = starting
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func present(
        filters: DiscoveryFilters,
        options: DiscoveryOptions,
        kind: DiscoveryKind,
        from host: UIViewController,
        onApply: @escaping (DiscoveryFilters) -> Void
    ) {
        let sheet = DiscoveryFilterSheet(filters: filters, options: options, kind: kind, onApply: onApply)
        let navigation = UINavigationController(rootViewController: sheet)
        navigation.modalPresentationStyle = .pageSheet
        if let presentation = navigation.sheetPresentationController {
            presentation.detents = [.large()]
            presentation.prefersGrabberVisible = true
        }
        host.present(navigation, animated: true)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = DiscoveryCopy.filters
        view.backgroundColor = Theme.Color.canvas
        navigationItem.largeTitleDisplayMode = .never
        configureNavigation()
        configureScroll()
        configureInteractions()
        buildChips()
        buildContent()
        applySelections()
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (sheet: DiscoveryFilterSheet, _: UITraitCollection) in
            sheet.buildChips()
            sheet.applySelections()
        }
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    private func configureNavigation() {
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })

        let apply = UIBarButtonItem(title: DiscoveryCopy.apply, primaryAction: UIAction { [weak self] _ in
            self?.applyAndClose()
        })
        apply.style = .done
        apply.tintColor = DiscoveryPalette.accentText
        apply.accessibilityIdentifier = "discover.filters.apply"

        let reset = UIBarButtonItem(title: DiscoveryCopy.reset, primaryAction: UIAction { [weak self] _ in
            self?.resetAndClose()
        })
        reset.accessibilityIdentifier = "discover.filters.reset"

        navigationItem.rightBarButtonItems = [apply, reset]
    }

    private func configureScroll() {
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .onDrag
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        contentStack.axis = .vertical
        contentStack.alignment = .fill
        contentStack.spacing = 0
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(contentStack)

        let margin = Theme.Space.m
        let fill = contentStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor, constant: -margin * 2)
        fill.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: Theme.Space.m),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -Theme.Space.l),
            contentStack.centerXAnchor.constraint(equalTo: scrollView.frameLayoutGuide.centerXAnchor),
            contentStack.leadingAnchor.constraint(greaterThanOrEqualTo: scrollView.frameLayoutGuide.leadingAnchor, constant: margin),
            contentStack.trailingAnchor.constraint(lessThanOrEqualTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -margin),
            contentStack.widthAnchor.constraint(lessThanOrEqualToConstant: Theme.readableWidth),
            fill,
        ])

        countLabel.font = DiscoveryType.eyebrow
        countLabel.adjustsFontForContentSizeCategory = true
        countLabel.textColor = DiscoveryPalette.accentText
        countLabel.accessibilityIdentifier = "discover.filters.count"
    }

    private func configureInteractions() {
        genreFlow.onSelect = { [weak self] identifier in
            guard let self else { return }
            if identifier == Self.allGenreID {
                self.draft.genres = []
            } else if self.draft.genres.contains(identifier) {
                self.draft.genres.remove(identifier)
            } else {
                self.draft.genres.insert(identifier)
            }
            self.applySelections()
        }
        decadeFlow.onSelect = { [weak self] identifier in
            guard let self, let decade = DiscoveryDecade(rawValue: identifier) else { return }
            self.draft.decade = decade
            self.applySelections()
        }
        ratingFlow.onSelect = { [weak self] identifier in
            guard let self, let value = Int(identifier) else { return }
            self.draft.minimumRating = value
            self.applySelections()
        }
        runtimeFlow.onSelect = { [weak self] identifier in
            guard let self, let runtime = DiscoveryRuntimeFilter(rawValue: identifier) else { return }
            self.draft.runtime = runtime
            self.applySelections()
        }
    }

    private func buildChips() {
        genreFlow.setChips(genreChips, identifierPrefix: "discover.filters.genre.")
        decadeFlow.setChips(decadeChips, identifierPrefix: "discover.filters.decade.")
        ratingFlow.setChips(ratingChips, identifierPrefix: "discover.filters.rating.")
        runtimeFlow.setChips(runtimeChips, identifierPrefix: "discover.filters.runtime.")
    }

    private func buildContent() {
        contentStack.arrangedSubviews.forEach { view in
            contentStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        contentStack.addArrangedSubview(countLabel)
        contentStack.setCustomSpacing(Theme.Space.m, after: countLabel)
        addSection(title: DiscoveryCopy.genres, view: genreFlow)
        addSection(title: DiscoveryCopy.decade, view: decadeFlow)
        addSection(title: DiscoveryCopy.minimumRating, view: ratingFlow)
        addSection(title: DiscoveryCopy.runtime, view: runtimeFlow)
        contentStack.addArrangedSubview(languageRow)
        contentStack.addArrangedSubview(countryRow)
        if kind == .show {
            contentStack.addArrangedSubview(networkRow)
        }
    }

    private func addSection(title: String, view: UIView) {
        let label = UILabel()
        label.text = title
        label.font = Theme.Font.headline
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.label
        label.numberOfLines = 0
        label.accessibilityTraits = .header
        contentStack.addArrangedSubview(label)
        contentStack.setCustomSpacing(Theme.Space.s, after: label)
        contentStack.addArrangedSubview(view)
        contentStack.setCustomSpacing(Theme.Space.l, after: view)
    }

    private var genreChips: [DiscoveryChipFlowView.Chip] {
        var chips = [DiscoveryChipFlowView.Chip(
            id: Self.allGenreID,
            title: DiscoveryCopy.allGenres,
            isSelected: draft.genres.isEmpty
        )]
        chips.append(contentsOf: sorted(options.genres).map { option in
            DiscoveryChipFlowView.Chip(
                id: option.slug,
                title: option.name,
                isSelected: draft.genres.contains(option.slug)
            )
        })
        return chips
    }

    private var decadeChips: [DiscoveryChipFlowView.Chip] {
        DiscoveryDecade.allCases.map { decade in
            DiscoveryChipFlowView.Chip(id: decade.rawValue, title: decade.title, isSelected: draft.decade == decade)
        }
    }

    private var ratingChips: [DiscoveryChipFlowView.Chip] {
        DiscoveryFilters.ratingOptions.map { value in
            DiscoveryChipFlowView.Chip(
                id: String(value),
                title: DiscoveryCopy.ratingOptionTitle(value),
                isSelected: draft.minimumRating == value
            )
        }
    }

    private var runtimeChips: [DiscoveryChipFlowView.Chip] {
        DiscoveryRuntimeFilter.allCases.map { runtime in
            DiscoveryChipFlowView.Chip(id: runtime.rawValue, title: runtime.title, isSelected: draft.runtime == runtime)
        }
    }

    private func applySelections() {
        var selectedGenres = draft.genres
        if selectedGenres.isEmpty { selectedGenres = [Self.allGenreID] }
        genreFlow.setSelected(selectedGenres)
        decadeFlow.setSelected([draft.decade.rawValue])
        ratingFlow.setSelected([String(draft.minimumRating)])
        runtimeFlow.setSelected([draft.runtime.rawValue])
        configureRows()
        updateCount()
    }

    private func configureRows() {
        languageRow.configure(
            title: DiscoveryCopy.language,
            value: name(of: draft.language, in: options.languages),
            options: sorted(options.languages),
            selected: draft.language,
            identifier: "discover.filters.language"
        ) { [weak self] slug in
            self?.draft.language = slug
            self?.applySelections()
        }
        countryRow.configure(
            title: DiscoveryCopy.country,
            value: name(of: draft.country, in: options.countries),
            options: sorted(options.countries),
            selected: draft.country,
            identifier: "discover.filters.country"
        ) { [weak self] slug in
            self?.draft.country = slug
            self?.applySelections()
        }
        networkRow.configure(
            title: DiscoveryCopy.network,
            value: name(of: draft.network, in: options.networks),
            options: sorted(options.networks),
            selected: draft.network,
            identifier: "discover.filters.network"
        ) { [weak self] slug in
            self?.draft.network = slug
            self?.applySelections()
        }
    }

    private func name(of slug: String?, in options: [DiscoveryOption]) -> String {
        guard let slug else { return DiscoveryCopy.any }
        return options.first { $0.slug == slug }?.name ?? slug
    }

    private func sorted(_ options: [DiscoveryOption]) -> [DiscoveryOption] {
        options.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func updateCount() {
        let count = activeCount
        switch count {
        case 0:
            countLabel.text = String(localized: "No filters", comment: "Filter sheet line when nothing narrows the Discover feed")
        case 1:
            countLabel.text = String(localized: "1 filter", comment: "Filter sheet line when one filter narrows the Discover feed")
        default:
            countLabel.text = String(localized: "\(count) filters", comment: "Filter sheet line naming how many filters narrow the Discover feed")
        }
    }

    private var activeCount: Int {
        var count = draft.genres.count
        if draft.decade != .any { count += 1 }
        if draft.minimumRating > 0 { count += 1 }
        if draft.runtime != .any { count += 1 }
        if draft.language?.isEmpty == false { count += 1 }
        if draft.country?.isEmpty == false { count += 1 }
        if draft.network?.isEmpty == false { count += 1 }
        return count
    }

    private func applyAndClose() {
        Haptics.selection()
        onApply(draft)
        dismiss(animated: true)
    }

    private func resetAndClose() {
        Haptics.selection()
        draft = DiscoveryFilters()
        applySelections()
        onApply(draft)
        dismiss(animated: true)
    }
}

/// Chips drawn in rows that wrap to the sheet's width, with the chosen ones in Trakt's red. The rows are rebuilt when the
/// width changes, so a narrow phone and a wide sheet both keep every chip whole.
final class DiscoveryChipFlowView: UIView {
    struct Chip {
        let id: String
        let title: String
        var isSelected: Bool
    }

    var onSelect: ((String) -> Void)?

    private let rows = UIStackView()
    private var chips: [Chip] = []
    private var buttons: [UIButton] = []
    private var identifierPrefix = ""
    private var laidOutWidth: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        rows.axis = .vertical
        rows.alignment = .fill
        rows.spacing = Theme.Space.xs
        rows.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rows)
        NSLayoutConstraint.activate([
            rows.topAnchor.constraint(equalTo: topAnchor),
            rows.leadingAnchor.constraint(equalTo: leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: trailingAnchor),
            rows.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func setChips(_ chips: [Chip], identifierPrefix: String) {
        self.chips = chips
        self.identifierPrefix = identifierPrefix
        rows.arrangedSubviews.forEach { view in
            rows.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        buttons = chips.map(makeButton)
        laidOutWidth = 0
        reflow()
        setNeedsLayout()
    }

    func setSelected(_ identifiers: Set<String>) {
        for (chip, button) in zip(chips, buttons) {
            apply(chip, selected: identifiers.contains(chip.id), to: button)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width != laidOutWidth else { return }
        laidOutWidth = bounds.width
        reflow()
    }

    private func makeButton(for chip: Chip) -> UIButton {
        let button = UIButton(configuration: .plain())
        button.isPointerInteractionEnabled = true
        button.accessibilityIdentifier = identifierPrefix + chip.id
        button.addAction(UIAction { [weak self] _ in
            Haptics.selection()
            self?.onSelect?(chip.id)
        }, for: .primaryActionTriggered)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.minTarget).isActive = true
        apply(chip, selected: chip.isSelected, to: button)
        return button
    }

    private func apply(_ chip: Chip, selected: Bool, to button: UIButton) {
        var config = FilterChipsView.chipConfiguration(
            title: chip.title,
            isSelected: selected,
            tint: DiscoveryPalette.accentText
        )
        config.contentInsets = NSDirectionalEdgeInsets(top: 9, leading: 15, bottom: 9, trailing: 15)
        button.configuration = config
        button.accessibilityLabel = chip.title
        button.accessibilityTraits = selected ? [.button, .selected] : .button
    }

    private func reflow() {
        guard bounds.width > 0 else { return }
        rows.arrangedSubviews.forEach { view in
            rows.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        buttons.forEach { $0.removeFromSuperview() }
        guard !buttons.isEmpty else { return }
        var row = makeRow()
        var used: CGFloat = 0
        for button in buttons {
            let width = min(button.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width, bounds.width)
            if used > 0, used + Theme.Space.xs + width > bounds.width {
                add(row)
                row = makeRow()
                used = 0
            }
            row.addArrangedSubview(button)
            used += (used > 0 ? Theme.Space.xs : 0) + width
        }
        add(row)
    }

    private func makeRow() -> UIStackView {
        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .fill
        row.spacing = Theme.Space.xs
        return row
    }

    private func add(_ row: UIStackView) {
        let spacer = UIView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        row.addArrangedSubview(spacer)
        rows.addArrangedSubview(row)
    }
}

/// One filter that opens a menu, such as Language or Country: its name on the leading side and the chosen value with a
/// chevron on the trailing side, in Trakt's red once the value narrows anything.
final class DiscoveryFilterMenuRow: UIView {
    private let titleLabel = UILabel()
    private let valueButton = UIButton(configuration: .plain())
    private let separator = UIView()
    private var onSelect: ((String?) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(
        title: String,
        value: String,
        options: [DiscoveryOption],
        selected: String?,
        identifier: String,
        onSelect: @escaping (String?) -> Void
    ) {
        self.onSelect = onSelect
        titleLabel.text = title
        valueButton.accessibilityIdentifier = identifier
        valueButton.accessibilityLabel = "\(title), \(value)"
        var config = UIButton.Configuration.plain()
        config.title = value
        config.image = UIImage(
            systemName: "chevron.down",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold)
        )
        config.imagePlacement = .trailing
        config.imagePadding = 6
        config.baseForegroundColor = selected == nil ? Theme.Color.labelSecondary : DiscoveryPalette.accentText
        config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 8, bottom: 10, trailing: 0)
        config.titleLineBreakMode = .byTruncatingTail
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.subheadlineSemibold
            return outgoing
        }
        valueButton.configuration = config

        var actions: [UIAction] = [
            UIAction(title: DiscoveryCopy.any, state: selected == nil ? .on : .off) { [weak self] _ in
                self?.onSelect?(nil)
            },
        ]
        actions.append(contentsOf: options.map { option in
            UIAction(title: option.name, state: selected == option.slug ? .on : .off) { [weak self] _ in
                self?.onSelect?(option.slug)
            }
        })
        valueButton.menu = UIMenu(children: actions)
        valueButton.showsMenuAsPrimaryAction = true
    }

    private func setupViews() {
        titleLabel.font = Theme.Font.body
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = 2
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        valueButton.isPointerInteractionEnabled = true
        valueButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.minTarget).isActive = true

        let row = UIStackView(arrangedSubviews: [titleLabel, valueButton])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.s
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        separator.backgroundColor = Theme.Color.separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        addSubview(separator)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.xxs),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: separator.topAnchor, constant: -Theme.Space.xxs),

            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
        ])
    }
}
