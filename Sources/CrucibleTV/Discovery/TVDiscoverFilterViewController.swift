import CrucibleCore
import CrucibleDesign
import UIKit

/// The Discover filters on Apple TV: genres, decade, minimum Trakt score, runtime and the language, country and network
/// lists. Changes stay in a draft until Apply, while Reset clears everything and applies at once.
final class TVDiscoverFilterViewController: TVSettingsScaffold {
    private enum RowID {
        static let genres = "discover.filters.genres"
        static let decade = "discover.filters.decade"
        static let rating = "discover.filters.rating"
        static let runtime = "discover.filters.runtime"
        static let language = "discover.filters.language"
        static let country = "discover.filters.country"
        static let network = "discover.filters.network"
        static let apply = "discover.filters.apply"
        static let reset = "discover.filters.reset"
    }

    private let kind: DiscoveryKind
    private let options: DiscoveryOptions
    private let onApply: @MainActor (DiscoveryFilters) -> Void
    private var draft: DiscoveryFilters
    private let heading = TVSettingsHeading(title: DiscoveryCopy.filters)

    init(
        kind: DiscoveryKind,
        options: DiscoveryOptions,
        filters: DiscoveryFilters,
        onApply: @escaping @MainActor (DiscoveryFilters) -> Void
    ) {
        self.kind = kind
        self.options = options
        self.onApply = onApply
        var starting = filters
        if kind == .movie { starting.network = nil }
        draft = starting
        super.init()
        title = DiscoveryCopy.filters
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusRowID: String? {
        RowID.genres
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHeading(heading)
        render()
    }


    private func render() {
        var rows: [TVRowItem] = [
            TVRowItem(id: RowID.genres, title: DiscoveryCopy.genres, value: genresValue, symbol: "theatermasks", accessory: .chevron),
            TVRowItem(id: RowID.decade, title: DiscoveryCopy.decade, value: draft.decade.title, symbol: "calendar", accessory: .chevron),
            TVRowItem(id: RowID.rating, title: DiscoveryCopy.minimumRating, value: DiscoveryCopy.ratingOptionTitle(draft.minimumRating), symbol: "star", accessory: .chevron),
            TVRowItem(id: RowID.runtime, title: DiscoveryCopy.runtime, value: draft.runtime.title, symbol: "clock", accessory: .chevron),
            TVRowItem(id: RowID.language, title: DiscoveryCopy.language, value: optionName(draft.language, in: options.languages), symbol: "globe", accessory: .chevron),
            TVRowItem(id: RowID.country, title: DiscoveryCopy.country, value: optionName(draft.country, in: options.countries), symbol: "map", accessory: .chevron),
        ]
        if kind == .show {
            rows.append(TVRowItem(
                id: RowID.network,
                title: DiscoveryCopy.network,
                value: optionName(draft.network, in: options.networks),
                symbol: "antenna.radiowaves.left.and.right",
                accessory: .chevron
            ))
        }
        rows.append(TVRowItem(id: RowID.apply, title: DiscoveryCopy.apply, symbol: "checkmark"))
        rows.append(TVRowItem(id: RowID.reset, title: DiscoveryCopy.reset, symbol: "arrow.counterclockwise"))
        heading.setBody(bodyText())
        setRows(rows)
    }

    private var genresValue: String {
        guard !draft.genres.isEmpty else { return DiscoveryCopy.any }
        let names = draft.genres.map { slug in
            options.genres.first { $0.slug == slug }?.name ?? slug.replacingOccurrences(of: "-", with: " ").capitalized
        }
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.joined(separator: ", ")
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

    private var activeCountText: String {
        let count = activeCount
        switch count {
        case 0:
            return String(localized: "No filters", comment: "Filter sheet line when nothing narrows the Discover feed")
        case 1:
            return String(localized: "1 filter", comment: "Filter sheet line when one filter narrows the Discover feed")
        default:
            return String(localized: "\(count) filters", comment: "Filter sheet line naming how many filters narrow the Discover feed")
        }
    }

    private func bodyText() -> String {
        var lines = [activeCountText]
        if !draft.genres.isEmpty {
            lines.append("\(DiscoveryCopy.genres): \(genresValue)")
        }
        if draft.decade != .any {
            lines.append("\(DiscoveryCopy.decade): \(draft.decade.title)")
        }
        if draft.minimumRating > 0 {
            lines.append("\(DiscoveryCopy.minimumRating): \(DiscoveryCopy.ratingOptionTitle(draft.minimumRating))")
        }
        if draft.runtime != .any {
            lines.append("\(DiscoveryCopy.runtime): \(draft.runtime.title)")
        }
        if let language = draft.language, !language.isEmpty {
            lines.append("\(DiscoveryCopy.language): \(optionName(language, in: options.languages))")
        }
        if let country = draft.country, !country.isEmpty {
            lines.append("\(DiscoveryCopy.country): \(optionName(country, in: options.countries))")
        }
        if let network = draft.network, !network.isEmpty {
            lines.append("\(DiscoveryCopy.network): \(optionName(network, in: options.networks))")
        }
        return lines.joined(separator: "\n")
    }

    private func optionName(_ slug: String?, in options: [DiscoveryOption]) -> String {
        guard let slug, !slug.isEmpty else { return DiscoveryCopy.any }
        return options.first { $0.slug == slug }?.name ?? slug
    }

    private func sorted(_ options: [DiscoveryOption]) -> [DiscoveryOption] {
        options.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    override func rowDidSelect(_ id: String) {
        switch id {
        case RowID.genres: openGenres()
        case RowID.decade: openDecade()
        case RowID.rating: openRating()
        case RowID.runtime: openRuntime()
        case RowID.language: openLanguage()
        case RowID.country: openCountry()
        case RowID.network: openNetwork()
        case RowID.apply: applyAndClose()
        case RowID.reset: resetAndClose()
        default: break
        }
    }

    private func openGenres() {
        let picker = TVDiscoverGenrePickerViewController(options: options, selected: draft.genres) { [weak self] updated in
            guard let self else { return }
            self.draft.genres = updated
            self.render()
        }
        TVNavigation.push(picker, from: self)
    }

    private func openDecade() {
        let choices = DiscoveryDecade.allCases.map { TVDiscoverChoice(id: $0.rawValue, title: $0.title) }
        let screen = TVDiscoverChoiceViewController(
            title: DiscoveryCopy.decade,
            choices: choices,
            selectedID: draft.decade.rawValue
        ) { [weak self] id in
            guard let self, let decade = DiscoveryDecade(rawValue: id) else { return }
            self.draft.decade = decade
            self.render()
        }
        TVNavigation.push(screen, from: self)
    }

    private func openRating() {
        let choices = DiscoveryFilters.ratingOptions.map { value in
            TVDiscoverChoice(id: String(value), title: DiscoveryCopy.ratingOptionTitle(value))
        }
        let screen = TVDiscoverChoiceViewController(
            title: DiscoveryCopy.minimumRating,
            choices: choices,
            selectedID: String(draft.minimumRating)
        ) { [weak self] id in
            guard let self, let value = Int(id) else { return }
            self.draft.minimumRating = value
            self.render()
        }
        TVNavigation.push(screen, from: self)
    }

    private func openRuntime() {
        let choices = DiscoveryRuntimeFilter.allCases.map { TVDiscoverChoice(id: $0.rawValue, title: $0.title) }
        let screen = TVDiscoverChoiceViewController(
            title: DiscoveryCopy.runtime,
            choices: choices,
            selectedID: draft.runtime.rawValue
        ) { [weak self] id in
            guard let self, let runtime = DiscoveryRuntimeFilter(rawValue: id) else { return }
            self.draft.runtime = runtime
            self.render()
        }
        TVNavigation.push(screen, from: self)
    }

    private func openLanguage() {
        let choices = [TVDiscoverChoice(id: "", title: DiscoveryCopy.any)] + sorted(options.languages).map {
            TVDiscoverChoice(id: $0.slug, title: $0.name)
        }
        let screen = TVDiscoverChoiceViewController(
            title: DiscoveryCopy.language,
            choices: choices,
            selectedID: draft.language ?? ""
        ) { [weak self] id in
            guard let self else { return }
            self.draft.language = id.isEmpty ? nil : id
            self.render()
        }
        TVNavigation.push(screen, from: self)
    }

    private func openCountry() {
        let choices = [TVDiscoverChoice(id: "", title: DiscoveryCopy.any)] + sorted(options.countries).map {
            TVDiscoverChoice(id: $0.slug, title: $0.name)
        }
        let screen = TVDiscoverChoiceViewController(
            title: DiscoveryCopy.country,
            choices: choices,
            selectedID: draft.country ?? ""
        ) { [weak self] id in
            guard let self else { return }
            self.draft.country = id.isEmpty ? nil : id
            self.render()
        }
        TVNavigation.push(screen, from: self)
    }

    private func openNetwork() {
        guard kind == .show else { return }
        let choices = [TVDiscoverChoice(id: "", title: DiscoveryCopy.any)] + sorted(options.networks).map {
            TVDiscoverChoice(id: $0.slug, title: $0.name)
        }
        let screen = TVDiscoverChoiceViewController(
            title: DiscoveryCopy.network,
            choices: choices,
            selectedID: draft.network ?? ""
        ) { [weak self] id in
            guard let self else { return }
            self.draft.network = id.isEmpty ? nil : id
            self.render()
        }
        TVNavigation.push(screen, from: self)
    }

    private func applyAndClose() {
        Haptics.selection()
        let updated = draft
        onApply(updated)
        TVNavigation.pop(from: self)
    }

    private func resetAndClose() {
        Haptics.selection()
        draft = DiscoveryFilters()
        onApply(draft)
        TVNavigation.pop(from: self)
    }
}

/// One choice of a single-select Discover filter.
struct TVDiscoverChoice: Hashable, Sendable {
    let id: String
    let title: String
}

/// The single-select list a Discover filter opens: one row per choice with a checkmark on the current one.
final class TVDiscoverChoiceViewController: TVSettingsScaffold {
    private let heading: TVSettingsHeading
    private let choices: [TVDiscoverChoice]
    private let onPick: @MainActor (String) -> Void
    private var selectedID: String

    init(
        title: String,
        bodyText: String? = nil,
        choices: [TVDiscoverChoice],
        selectedID: String,
        onPick: @escaping @MainActor (String) -> Void
    ) {
        self.choices = choices
        self.onPick = onPick
        self.selectedID = selectedID
        heading = TVSettingsHeading(title: title, body: bodyText)
        super.init()
        self.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusRowID: String? {
        "discover.choice.\(selectedID)"
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHeading(heading)
        renderRows()
    }

    override func rowDidSelect(_ id: String) {
        guard id.hasPrefix("discover.choice.") else { return }
        selectedID = String(id.dropFirst("discover.choice.".count))
        renderRows()
        onPick(selectedID)
        TVNavigation.pop(from: self)
    }

    private func renderRows() {
        setRows(choices.map { choice in
            TVRowItem(
                id: "discover.choice.\(choice.id)",
                title: choice.title,
                accessory: choice.id == selectedID ? .checkmark : .none
            )
        })
    }
}

/// The multi-select genre list: All clears the choice, every other row toggles while the screen stays open for more picks.
final class TVDiscoverGenrePickerViewController: TVSettingsScaffold {
    private static let allID = "discover.genre.choice.all"
    private static let rowPrefix = "discover.genre.choice."

    private let options: [DiscoveryOption]
    private let onChange: @MainActor (Set<String>) -> Void
    private let heading = TVSettingsHeading(title: DiscoveryCopy.genres)
    private var selected: Set<String>

    init(
        options: DiscoveryOptions,
        selected: Set<String>,
        onChange: @escaping @MainActor (Set<String>) -> Void
    ) {
        self.options = options.genres.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        self.selected = selected
        self.onChange = onChange
        super.init()
        title = DiscoveryCopy.genres
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusRowID: String? {
        guard let first = selected.sorted().first else { return Self.allID }
        return Self.rowPrefix + first
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHeading(heading)
        renderRows()
    }

    override func rowDidSelect(_ id: String) {
        if id == Self.allID {
            selected = []
        } else if id.hasPrefix(Self.rowPrefix) {
            let slug = String(id.dropFirst(Self.rowPrefix.count))
            if selected.contains(slug) {
                selected.remove(slug)
            } else {
                selected.insert(slug)
            }
        } else {
            return
        }
        onChange(selected)
        renderRows()
    }

    private func renderRows() {
        var rows: [TVRowItem] = [
            TVRowItem(
                id: Self.allID,
                title: DiscoveryCopy.allGenres,
                symbol: "square.grid.2x2",
                accessory: selected.isEmpty ? .checkmark : .none
            ),
        ]
        rows.append(contentsOf: options.map { option in
            TVRowItem(
                id: Self.rowPrefix + option.slug,
                title: option.name,
                accessory: selected.contains(option.slug) ? .checkmark : .none
            )
        })
        heading.setBody(selectedValue)
        setRows(rows)
    }

    private var selectedValue: String {
        guard !selected.isEmpty else { return DiscoveryCopy.allGenres }
        let names = selected.map { slug in
            options.first { $0.slug == slug }?.name ?? slug.replacingOccurrences(of: "-", with: " ").capitalized
        }
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.joined(separator: ", ")
    }
}
