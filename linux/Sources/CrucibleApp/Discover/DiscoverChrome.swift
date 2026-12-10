import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// The Discover feed's pinned chrome: the Movies/Shows switch, the genre chips, the filter and search buttons, the strip
/// naming the requests on their way, and the line a failed refresh leaves. It sits above the page rather than in it, so
/// the switch and the chips stay in place while the shelves scroll.
@MainActor
final class DiscoverChrome: View {
    /// A kind was chosen.
    var onKind: ((DiscoveryKind) -> Void)?
    /// A genre chip was chosen; nil is All.
    var onGenre: ((String?) -> Void)?
    var onFilters: (() -> Void)?
    var onSearch: (() -> Void)?
    var onRequests: (() -> Void)?

    private static let kindPrefix = "kind."
    private static let allGenreID = "genre.all"
    private static let genrePrefix = "genre."
    private static let placeholderGenreID = "genre.placeholder"
    /// The genres the feed puts first, in this order; every other genre follows by name.
    private static let featuredGenres = ["drama", "comedy", "action", "thriller", "science-fiction", "horror", "romance",
                                         "documentary", "animation", "crime"]

    private let kinds = ChipRowView()
    private let genres = ChipRowView()
    private let filterButton = ButtonView(style: .chip(selected: false), title: DiscoveryCopy.filters, symbol: "line.3.horizontal.decrease")
    private let searchButton = ButtonView(style: .chip(selected: false), title: nil, symbol: "magnifyingglass")
    private let requestStrip = ButtonView(style: .glass, title: nil, symbol: "arrow.down.circle")
    private let offlineLine = StatusLineView()

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        [kinds, genres, filterButton, searchButton, requestStrip, offlineLine].forEach(addSubview)
        kinds.tint = Brand.trakt
        genres.tint = Brand.trakt
        filterButton.tint = Brand.trakt
        searchButton.tint = Brand.trakt
        searchButton.spokenTitle = DiscoveryCopy.searchTitle
        requestStrip.isHidden = true
        offlineLine.isHidden = true
        kinds.onSelect = { [weak self] chip in
            guard chip.id.hasPrefix(Self.kindPrefix),
                  let kind = DiscoveryKind(rawValue: String(chip.id.dropFirst(Self.kindPrefix.count))) else { return }
            self?.onKind?(kind)
        }
        genres.onSelect = { [weak self] chip in
            if chip.id == Self.allGenreID {
                self?.onGenre?(nil)
            } else if chip.id.hasPrefix(Self.genrePrefix), chip.id != Self.placeholderGenreID {
                self?.onGenre?(String(chip.id.dropFirst(Self.genrePrefix.count)))
            }
        }
        filterButton.onPress = { [weak self] in self?.onFilters?() }
        searchButton.onPress = { [weak self] in self?.onSearch?() }
        requestStrip.onPress = { [weak self] in self?.onRequests?() }
    }

    /// The chip Tab reaches from the feed.
    override var preferredFocusView: View? { kinds.preferredFocusView }

    /// Puts the feed's current kind, filters, genre choices and request count on the chrome.
    func apply(kind: DiscoveryKind, filters: DiscoveryFilters, options: DiscoveryOptions?, requestCount: Int, offlineText: String?) {
        kinds.setChips(DiscoveryKind.allCases.map { choice in
            ChipRowView.Chip(id: Self.kindPrefix + choice.rawValue, title: choice.pluralTitle, isSelected: choice == kind)
        })
        genres.setChips(genreChips(filters: filters, options: options))
        filterButton.style = .chip(selected: filters.isActive)
        requestStrip.title = DiscoveryCopy.requestsOnTheirWay(requestCount)
        requestStrip.isHidden = requestCount <= 0
        offlineLine.isHidden = offlineText == nil
        offlineLine.show(offlineText)
        setNeedsLayout()
        superview?.setNeedsLayout()
    }

    /// All, then Trakt's genres with the feed's own first and the rest by name. Before the choices arrive, All sits beside
    /// a dimmed placeholder rather than a row that looks broken.
    private func genreChips(filters: DiscoveryFilters, options: DiscoveryOptions?) -> [ChipRowView.Chip] {
        var chips = [ChipRowView.Chip(id: Self.allGenreID, title: DiscoveryCopy.allGenres, isSelected: filters.genres.isEmpty)]
        guard let options else {
            chips.append(ChipRowView.Chip(id: Self.placeholderGenreID, title: DiscoveryCopy.genres, isDimmed: true))
            return chips
        }
        chips += Self.sortedGenres(options.genres).map { option in
            ChipRowView.Chip(id: Self.genrePrefix + option.slug, title: option.name,
                             isSelected: filters.genres.contains(option.slug.lowercased()))
        }
        return chips
    }

    private static func sortedGenres(_ options: [DiscoveryOption]) -> [DiscoveryOption] {
        let order = Dictionary(uniqueKeysWithValues: featuredGenres.enumerated().map { index, slug in (slug, index) })
        return options.sorted { first, second in
            let leading = order[first.slug.lowercased()] ?? Int.max
            let trailing = order[second.slug.lowercased()] ?? Int.max
            if leading != trailing { return leading < trailing }
            return first.name.localizedCaseInsensitiveCompare(second.name) == .orderedAscending
        }
    }

    /// The buttons' natural widths, measured in the same pass as the layout.
    private func actionSizes() -> (search: Size, filter: Size) {
        let limit = Size(width: 1200, height: 0)
        return (searchButton.sizeThatFits(limit), filterButton.sizeThatFits(limit))
    }

    /// The width the kind switch may use before the two buttons begin.
    private func kindWidth(for width: Float) -> Float {
        let metrics = Theme.current.metrics
        let sizes = actionSizes()
        let buttons = sizes.search.width + sizes.filter.width + metrics.tv(16)
        return max(width - buttons - metrics.sideMargin * 2, metrics.tv(320))
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        var height = kinds.sizeThatFits(Size(width: kindWidth(for: size.width), height: 0)).height
        height += genres.sizeThatFits(Size(width: size.width, height: 0)).height
        let rowWidth = max(size.width - metrics.sideMargin * 2, 1)
        if !requestStrip.isHidden {
            height += metrics.tv(10) + requestStrip.sizeThatFits(Size(width: rowWidth, height: 0)).height
        }
        if !offlineLine.isHidden {
            height += metrics.tv(6) + offlineLine.sizeThatFits(Size(width: rowWidth, height: 0)).height
        }
        return Size(width: size.width, height: height + metrics.tv(6))
    }

    /// The chrome sits over the shelves: a canvas veil keeps the chips readable when a shelf scrolls under them,
    /// fading into the page at its foot instead of cutting the cards off.
    override func draw(_ context: inout DrawContext) {
        let canvas = Theme.current.palette.canvas
        let foot = Theme.current.metrics.tv(28)
        let solid = max(bounds.height - foot, 0)
        context.fill(Rect(x: 0, y: 0, width: bounds.width, height: solid), color: canvas.withAlpha(0.92))
        let fade = Rect(x: 0, y: solid, width: bounds.width, height: foot)
        context.gradient(fade, vertical: true, stops: [(0, canvas.withAlpha(0.92)), (1, canvas.withAlpha(0))])
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        let sizes = actionSizes()
        let gap = metrics.tv(16)
        let rowHeight = kinds.sizeThatFits(Size(width: kindWidth(for: frame.width), height: 0)).height
        let buttonY = ((rowHeight - max(sizes.search.height, sizes.filter.height)) / 2).rounded()
        filterButton.frame = Rect(x: frame.width - metrics.sideMargin - sizes.filter.width, y: buttonY,
                                  width: sizes.filter.width, height: sizes.filter.height)
        searchButton.frame = Rect(x: filterButton.frame.minX - gap - sizes.search.width, y: buttonY,
                                  width: sizes.search.width, height: sizes.search.height)
        kinds.frame = Rect(x: 0, y: 0, width: kindWidth(for: frame.width), height: rowHeight)
        var y = rowHeight
        let genresHeight = genres.sizeThatFits(Size(width: frame.width, height: 0)).height
        genres.frame = Rect(x: 0, y: y, width: frame.width, height: genresHeight)
        y += genresHeight
        let rowWidth = max(frame.width - metrics.sideMargin * 2, 1)
        if !requestStrip.isHidden {
            y += metrics.tv(10)
            let size = requestStrip.sizeThatFits(Size(width: rowWidth, height: 0))
            requestStrip.frame = Rect(x: metrics.sideMargin, y: y, width: min(size.width, rowWidth), height: size.height)
            y += size.height
        }
        if !offlineLine.isHidden {
            y += metrics.tv(6)
            offlineLine.frame = Rect(x: metrics.sideMargin, y: y, width: rowWidth,
                                     height: offlineLine.sizeThatFits(Size(width: rowWidth, height: 0)).height)
        }
    }
}
