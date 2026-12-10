import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// The Discover filters (`DiscoveryFilterSheet`): genres as chips chosen together, then one chooser each for the decade, the
/// lowest Trakt score, the length, the language, the country and a show's network, the last three read from Trakt's choices.
/// Reset clears every field and stays open; Apply hands the filters back and leaves. The screen reads nothing itself: it
/// loads Trakt's choices when it was opened without them and lets the caller run the feed or the search again.
@MainActor
final class DiscoverFilterScreen: ScreenView {
    private enum RowID {
        static let decade = "filter.decade"
        static let rating = "filter.rating"
        static let runtime = "filter.runtime"
        static let language = "filter.language"
        static let country = "filter.country"
        static let network = "filter.network"
        static let retry = "filter.retry"
    }

    private struct ChoiceSet {
        var title: String
        var names: [String]
        var selected: Int?
    }

    private static let allGenreID = "genre.all"

    /// The most entries a couch menu can show on screen; a longer list (the languages, the countries) is a page of rows.
    private static let menuLimit = 12

    private let api: APIClient
    private let kind: DiscoveryKind
    private let onApply: (DiscoveryFilters) -> Void
    private let page = PageView()
    private let heading = ScreenTitleView(title: DiscoveryCopy.filters)
    private let optionsLine = StatusLineView()
    private lazy var optionsRow = MarginRow(content: optionsLine)
    private let genresTitle = SectionTitleView(title: DiscoveryCopy.genres)
    private let genres = ChipRowView()
    private let rows = RowListView()
    private let actions = DetailActionRow()
    private var filters: DiscoveryFilters
    private var options: DiscoveryOptions?
    private var isLoadingOptions = false
    private var optionsFailed = false
    private var optionsTask: Task<Void, Never>?

    init(kind: DiscoveryKind, filters: DiscoveryFilters, options: DiscoveryOptions?, api: APIClient,
         onApply: @escaping (DiscoveryFilters) -> Void) {
        self.kind = kind
        self.api = api
        self.options = options
        self.onApply = onApply
        var starting = filters
        if kind == .movie { starting.network = nil }
        self.filters = starting
        super.init()
        addSubview(page)
        genres.tint = Brand.trakt
        actions.tint = Brand.trakt
        rows.isLeadingAligned = true
        page.setSections([heading, optionsRow, genresTitle, genres, rows, actions])
        page.onScroll = { [weak self] offset in self?.rootView?.contentScrolled(offset: offset) }
        genres.onSelect = { [weak self] chip in self?.toggleGenre(chip) }
        rows.onSelect = { [weak self] item in self?.selected(row: item.id) }
        rows.onChoose = { [weak self] item, index, anchor in
            guard let self else { return }
            if let index {
                self.choose(item.id, at: index)
            } else {
                self.presentChoices(for: item.id, at: anchor)
            }
        }
        actions.setActions([
            DetailAction(id: "filter.reset", title: DiscoveryCopy.reset, symbol: "arrow.clockwise",
                         behaviour: .run { [weak self] in self?.reset() }),
            DetailAction(id: "filter.apply", title: DiscoveryCopy.apply, symbol: "checkmark", isPrimary: true,
                         behaviour: .run { [weak self] in self?.apply() }),
        ])
        render()
        if options == nil { loadOptions() }
    }

    override var preferredFocusView: View? {
        if !genres.isHidden, let first = genres.preferredFocusView { return first }
        return rows.preferredFocusView ?? actions.preferredFocusView
    }

    override var remembersFocus: Bool { true }

    override func screenDidAppear() {
        if options == nil { loadOptions() }
    }

    override func screenWillDisappear() {
        optionsTask?.cancel()
        optionsTask = nil
        isLoadingOptions = false
    }

    // MARK: - Trakt's choices

    /// Reads the genres, languages, countries and networks for this kind, which the store keeps for a day; the screen says
    /// which part it is in and offers Retry where Trakt did not answer.
    private func loadOptions() {
        guard options == nil, !isLoadingOptions else { return }
        isLoadingOptions = true
        optionsFailed = false
        render()
        let kind = kind
        optionsTask?.cancel()
        optionsTask = Task { [weak self] in
            let loaded = try? await DiscoveryStore.shared.options(kind: kind)
            guard !Task.isCancelled, let self else { return }
            self.isLoadingOptions = false
            self.options = loaded
            self.optionsFailed = loaded == nil
            self.render()
        }
    }

    // MARK: - The controls

    private func toggleGenre(_ chip: ChipRowView.Chip) {
        if chip.id == Self.allGenreID {
            filters.genres = []
        } else if filters.genres.contains(chip.id) {
            filters.genres.remove(chip.id)
        } else {
            filters.genres.insert(chip.id)
        }
        render()
    }

    private func selected(row id: String) {
        if id == RowID.retry {
            loadOptions()
            return
        }
        presentChoices(for: id)
    }

    private func choose(_ id: String, at index: Int) {
        switch id {
        case RowID.decade:
            guard DiscoveryDecade.allCases.indices.contains(index) else { return }
            filters.decade = DiscoveryDecade.allCases[index]
        case RowID.rating:
            guard DiscoveryFilters.ratingOptions.indices.contains(index) else { return }
            filters.minimumRating = DiscoveryFilters.ratingOptions[index]
        case RowID.runtime:
            guard DiscoveryRuntimeFilter.allCases.indices.contains(index) else { return }
            filters.runtime = DiscoveryRuntimeFilter.allCases[index]
        case RowID.language:
            guard let options else { return }
            filters.language = slug(at: index, in: options.languages)
        case RowID.country:
            guard let options else { return }
            filters.country = slug(at: index, in: options.countries)
        case RowID.network:
            guard let options else { return }
            filters.network = slug(at: index, in: options.networks)
        default:
            return
        }
        render()
    }

    /// The slug of the chosen entry in a menu that leads with Any.
    private func slug(at index: Int, in options: [DiscoveryOption]) -> String? {
        guard index > 0 else { return nil }
        let sorted = sorted(options)
        guard sorted.indices.contains(index - 1) else { return nil }
        return sorted[index - 1].slug
    }

    private func presentChoices(for id: String, at anchor: Rect? = nil) {
        guard let set = choiceSet(for: id) else { return }
        if Theme.current.density == .couch, set.names.count > Self.menuLimit {
            let chooser = DiscoverFilterChoiceScreen(title: set.title, options: set.names, selected: set.selected) { [weak self] index in
                self?.choose(id, at: index)
            }
            navigation?.push(chooser)
            return
        }
        guard let window else { return }
        let origin = anchor ?? rows.row(id: id)?.frameInWindow ?? Rect(x: frameInWindow.midX, y: frameInWindow.midY, width: 1, height: 1)
        let items = set.names.enumerated().map { index, name in
            MenuView.Item(id: String(index), title: name, isChecked: index == set.selected)
        }
        let menu = MenuView(title: set.title, items: items, anchor: origin)
        menu.onSelect = { [weak self] item in
            guard let index = Int(item.id) else { return }
            self?.choose(id, at: index)
        }
        menu.present(in: window)
    }

    private func reset() {
        filters = DiscoveryFilters()
        render()
    }

    private func apply() {
        onApply(filters)
        navigation?.pop()
    }

    // MARK: - Rendering

    private func render() {
        heading.summary = countText
        genresTitle.isHidden = options == nil
        genres.isHidden = options == nil
        if let options { genres.setChips(genreChips(options)) }
        optionsRow.isHidden = !isLoadingOptions && !optionsFailed
        if isLoadingOptions {
            optionsLine.show(String(localized: "Loading…", comment: "The Discover filter choices are on their way"), busy: true)
        } else if optionsFailed {
            optionsLine.show(String(localized: "Couldn’t Load", comment: "The Discover filter choices could not be read"), tone: .error)
        } else {
            optionsLine.show(nil)
        }
        rows.setItems(rowItems())
        page.setNeedsLayout()
        setNeedsLayout()
    }

    private func genreChips(_ options: DiscoveryOptions) -> [ChipRowView.Chip] {
        var chips = [ChipRowView.Chip(id: Self.allGenreID, title: DiscoveryCopy.allGenres, isSelected: filters.genres.isEmpty)]
        chips += sorted(options.genres).map { option in
            ChipRowView.Chip(id: option.slug, title: option.name, isSelected: filters.genres.contains(option.slug))
        }
        return chips
    }

    private func rowItems() -> [RowItem] {
        var items: [RowItem] = []
        if let set = choiceSet(for: RowID.decade) {
            items.append(.choice(id: RowID.decade, title: set.title, options: set.names, selected: set.selected, symbol: "calendar"))
        }
        if let set = choiceSet(for: RowID.rating) {
            items.append(.choice(id: RowID.rating, title: set.title, options: set.names, selected: set.selected, symbol: "star"))
        }
        if let set = choiceSet(for: RowID.runtime) {
            items.append(.choice(id: RowID.runtime, title: set.title, options: set.names, selected: set.selected, symbol: "clock"))
        }
        if let set = choiceSet(for: RowID.language) {
            items.append(.choice(id: RowID.language, title: set.title, options: set.names, selected: set.selected, symbol: "globe"))
        }
        if let set = choiceSet(for: RowID.country) {
            items.append(.choice(id: RowID.country, title: set.title, options: set.names, selected: set.selected,
                                 symbol: "mappin.and.ellipse"))
        }
        if kind == .show, let set = choiceSet(for: RowID.network) {
            items.append(.choice(id: RowID.network, title: set.title, options: set.names, selected: set.selected, symbol: "network"))
        }
        if optionsFailed {
            items.append(RowItem(id: RowID.retry, title: String(localized: "Try Again", comment: "Button that reads the Discover filter choices again"),
                                 symbol: "arrow.clockwise"))
        }
        return items
    }

    private func choiceSet(for id: String) -> ChoiceSet? {
        switch id {
        case RowID.decade:
            let all = DiscoveryDecade.allCases
            return ChoiceSet(title: DiscoveryCopy.decade, names: all.map(\.title), selected: all.firstIndex(of: filters.decade))
        case RowID.rating:
            let all = DiscoveryFilters.ratingOptions
            return ChoiceSet(title: DiscoveryCopy.minimumRating, names: all.map { DiscoveryCopy.ratingOptionTitle($0) },
                             selected: all.firstIndex(of: filters.minimumRating))
        case RowID.runtime:
            let all = DiscoveryRuntimeFilter.allCases
            return ChoiceSet(title: DiscoveryCopy.runtime, names: all.map(\.title), selected: all.firstIndex(of: filters.runtime))
        case RowID.language:
            guard let options else { return nil }
            return optionSet(title: DiscoveryCopy.language, options: options.languages, selected: filters.language)
        case RowID.country:
            guard let options else { return nil }
            return optionSet(title: DiscoveryCopy.country, options: options.countries, selected: filters.country)
        case RowID.network:
            guard let options else { return nil }
            return optionSet(title: DiscoveryCopy.network, options: options.networks, selected: filters.network)
        default:
            return nil
        }
    }

    /// One Trakt choice as a menu that starts with Any, the chosen entry checked.
    private func optionSet(title: String, options: [DiscoveryOption], selected slug: String?) -> ChoiceSet {
        let sorted = sorted(options)
        let names = [DiscoveryCopy.any] + sorted.map(\.name)
        let index = slug.flatMap { value in sorted.firstIndex { $0.slug == value } }.map { $0 + 1 } ?? 0
        return ChoiceSet(title: title, names: names, selected: index)
    }

    private func sorted(_ options: [DiscoveryOption]) -> [DiscoveryOption] {
        options.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var activeCount: Int {
        var count = filters.genres.count
        if filters.decade != .any { count += 1 }
        if filters.minimumRating > 0 { count += 1 }
        if filters.runtime != .any { count += 1 }
        if filters.language?.isEmpty == false { count += 1 }
        if filters.country?.isEmpty == false { count += 1 }
        if filters.network?.isEmpty == false { count += 1 }
        return count
    }

    private var countText: String {
        switch activeCount {
        case 0: return String(localized: "No filters", comment: "Filter sheet line when nothing narrows the Discover feed")
        case 1: return String(localized: "1 filter", comment: "Filter sheet line when one filter narrows the Discover feed")
        default: return String(localized: "\(activeCount) filters", comment: "Filter sheet line naming how many filters narrow the Discover feed")
        }
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        page.topInset = metrics.tabBarClearance
        page.bottomInset = metrics.tv(60)
        page.frame = bounds
        rows.columnWidth = metrics.wideColumn
        page.setNeedsLayout()
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}

/// One filter's choices where a couch menu would run off the screen (the languages and countries Trakt lists by the
/// hundred): a settings list the page scrolls and the focus reveals, the chosen entry checked, and a choice that returns to
/// the filters.
@MainActor
private final class DiscoverFilterChoiceScreen: ScreenView {
    private let page = PageView()
    private let heading: ScreenTitleView
    private let rows = RowListView()
    private let selected: Int?
    private let onChoose: (Int) -> Void

    init(title: String, options: [String], selected: Int?, onChoose: @escaping (Int) -> Void) {
        self.selected = selected
        self.onChoose = onChoose
        heading = ScreenTitleView(title: title)
        super.init()
        addSubview(page)
        rows.isLeadingAligned = true
        page.setSections([heading, rows])
        page.onScroll = { [weak self] offset in self?.rootView?.contentScrolled(offset: offset) }
        rows.setItems(options.enumerated().map { index, name in
            RowItem(id: String(index), title: name, accessory: index == selected ? .checkmark : .none)
        })
        rows.onSelect = { [weak self] item in
            guard let self, let index = Int(item.id) else { return }
            self.onChoose(index)
            _ = self.navigation?.pop()
        }
    }

    override var preferredFocusView: View? { rows }

    override var remembersFocus: Bool { true }

    override func screenDidAppear() {
        layoutIfNeeded()
        page.layoutIfNeeded()
        guard let selected, let row = rows.row(id: String(selected)) else { return }
        window?.focus.focus(row, animated: false)
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        page.topInset = metrics.tabBarClearance
        page.frame = bounds
        rows.columnWidth = metrics.wideColumn
        page.setNeedsLayout()
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}
