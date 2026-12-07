import CrucibleCore
import Foundation

/// The blocks a One View can carry. Every block is optional and every choice is kept on the device,
/// so the card a viewer shares holds exactly the parts of their data they chose to show.
package enum StatsOneViewModule: String, CaseIterable, Hashable, Sendable {
    case hours
    case vitals
    case titles
    case taste
    case rhythm
    case libraries

    package var title: String {
        switch self {
        case .hours: return String(localized: "The Headline", comment: "One View module: the big hours number")
        case .vitals: return String(localized: "Vitals", comment: "One View module: days, streak, shows, movies")
        case .titles: return String(localized: "Top Titles", comment: "One View module: the most-watched posters")
        case .taste: return String(localized: "Taste", comment: "One View module: genres")
        case .rhythm: return String(localized: "Rhythm", comment: "One View module: the activity heatmap")
        case .libraries: return String(localized: "Libraries", comment: "One View module: plays by library")
        }
    }

    package var systemImage: String {
        switch self {
        case .hours: return "hourglass"
        case .vitals: return "chart.bar.fill"
        case .titles: return "popcorn.fill"
        case .taste: return "fork.knife"
        case .rhythm: return "calendar"
        case .libraries: return "square.stack.3d.up.fill"
        }
    }

    package func isAvailable(in page: StatsPage) -> Bool {
        switch self {
        case .hours: return !page.isEmpty
        case .vitals: return !page.tiles.isEmpty
        case .titles: return !page.topShows.isEmpty || !page.topMovies.isEmpty
        case .taste:
            if case .ranked = page.genres { return true }
            return false
        case .rhythm: return !page.heatmap.cells.isEmpty
        case .libraries: return page.libraries.segments.count >= 2
        }
    }

    /// What a range starts with: the week keeps it to the essentials, a year shows everything it can.
    /// The short card: the number, the vitals and the posters, whatever the range.
    package static let essentials: Set<StatsOneViewModule> = [.hours, .vitals, .titles]

    package static func defaults(for range: StatsRange) -> Set<StatsOneViewModule> {
        switch range {
        case .week: return [.hours, .vitals, .titles, .taste]
        case .month: return [.hours, .vitals, .titles, .taste, .rhythm]
        case .year, .allTime: return Set(allCases)
        }
    }
}

/// The shape of the exported card. Portrait is the feed card, square the grid post, story the vertical share.
package enum StatsOneViewFormat: String, CaseIterable, Hashable, Sendable {
    case portrait
    case square
    case story

    package var title: String {
        switch self {
        case .portrait: return String(localized: "Portrait")
        case .square: return String(localized: "Square")
        case .story: return String(localized: "Story")
        }
    }

    package var size: CGSize {
        switch self {
        case .portrait: return CGSize(width: 1080, height: 1350)
        case .square: return CGSize(width: 1080, height: 1080)
        case .story: return CGSize(width: 1080, height: 1920)
        }
    }
}

/// The page reduced to a handful of blocks and the words around them, resolved once so the live
/// preview and the exported image are drawn from the same content.
package struct StatsOneView: Equatable, Sendable {
    package struct Figure: Hashable, Sendable {
        package let value: String
        package let label: String
    }

    package struct Title: Hashable, Sendable {
        package let name: String
        package let caption: String
        package let thumb: String?
        package let symbol: String
    }

    package struct Cell: Hashable, Sendable {
        package let module: StatsOneViewModule
        package let title: String
        package let figures: [Figure]
        package let titles: [Title]
        package let chips: [String]
        package let fractions: [Double]
        package let note: String?
        package let heatmap: HeatmapModel?
    }

    package let range: StatsRange
    package let period: String
    package let headline: String
    package let heroEyebrow: String
    package let heroValue: String
    package let heroUnit: String
    package let heroDetail: String
    package let summary: String
    package let hasHero: Bool
    package let cells: [Cell]

    /// Poster thumbs in the order of the title cells, so a renderer can load them by this key.
    package var titleThumbs: [String] {
        cells.flatMap { $0.titles.compactMap(\.thumb) }
    }

    package init(page: StatsPage, modules: Set<StatsOneViewModule>, time: StatsTime = StatsTime(), now: Date = Date()) {
        let year = time.calendar.component(.year, from: now)
        range = page.range
        period = StatsRangeCopy.period(page.range, year: year)
        headline = StatsRangeCopy.headline(page.range, year: year)
        heroEyebrow = page.hero.eyebrow
        heroValue = page.hero.value.formatted()
        heroUnit = page.hero.unit
        heroDetail = page.hero.detail.components(separatedBy: " · ").first ?? page.hero.detail
        hasHero = modules.contains(.hours)

        var cells = [Cell]()
        for module in [StatsOneViewModule.vitals, .titles, .taste, .rhythm, .libraries] where modules.contains(module) {
            if let cell = Self.cell(module, page: page) { cells.append(cell) }
        }
        self.cells = cells
        let overview = page.snapshot.overview
        var sentences = [headline + "."]
        if hasHero {
            sentences.append(String(localized: "\(heroValue) \(heroUnit) \(heroDetail), \(overview.totalPlays) plays, \(overview.daysActive) days active."))
        }
        if let titles = cells.first(where: { $0.module == .titles }), !titles.titles.isEmpty {
            sentences.append(String(localized: "Most watched: \(titles.titles.map(\.name).joined(separator: ", "))."))
        }
        if let taste = cells.first(where: { $0.module == .taste }), let top = taste.chips.first {
            sentences.append(String(localized: "Top genre: \(top)."))
        }
        if let rhythm = cells.first(where: { $0.module == .rhythm }), let note = rhythm.note {
            sentences.append(note)
        }
        if let libraries = cells.first(where: { $0.module == .libraries }), let note = libraries.note {
            sentences.append(String(localized: "Plays by library, \(note)."))
        }
        summary = sentences.joined(separator: " ")
    }

    private static func cell(_ module: StatsOneViewModule, page: StatsPage) -> Cell? {
        switch module {
        case .hours:
            return nil
        case .vitals:
            let figures = page.tiles.prefix(4).map { Figure(value: $0.value, label: $0.title) }
            guard !figures.isEmpty else { return nil }
            return Cell(module: .vitals, title: module.title, figures: Array(figures), titles: [], chips: [], fractions: [], note: page.tiles.first(where: { $0.key == "days" })?.caption, heatmap: nil)
        case .titles:
            let titles = StatsTitleRanking.top(page.snapshot, limit: 3).map {
                Title(name: $0.name, caption: $0.caption, thumb: $0.thumb, symbol: $0.placeholderSymbol)
            }
            guard !titles.isEmpty else { return nil }
            return Cell(module: .titles, title: module.title, figures: [], titles: titles, chips: [], fractions: [], note: nil, heatmap: nil)
        case .taste:
            guard case .ranked(let genres) = page.genres, !genres.isEmpty else { return nil }
            let top = genres.prefix(4)
            let figures = top.map { Figure(value: "\(Int(($0.share * 100).rounded()))%", label: $0.title) }
            return Cell(module: .taste, title: module.title, figures: figures, titles: [], chips: top.map(\.title), fractions: top.map(\.share), note: nil, heatmap: nil)
        case .rhythm:
            guard !page.heatmap.cells.isEmpty else { return nil }
            return Cell(module: .rhythm, title: module.title, figures: [], titles: [], chips: [], fractions: [], note: page.activity.summary, heatmap: page.heatmap)
        case .libraries:
            let segments = page.libraries.segments.prefix(4)
            let total = max(1, segments.reduce(0) { $0 + $1.value })
            guard segments.count >= 2 else { return nil }
            let figures = segments.map { Figure(value: StatsFormat.abbreviatedCount($0.value), label: $0.label) }
            return Cell(
                module: .libraries,
                title: module.title,
                figures: Array(figures),
                titles: [],
                chips: segments.map(\.label),
                fractions: segments.map { Double($0.value) / Double(total) },
                note: String(localized: "\(StatsFormat.abbreviatedCount(total)) plays"),
                heatmap: nil
            )
        }
    }
}

/// The One View the viewer built last, kept on the device. Modules the current page cannot fill are
/// dropped on the way in, never written back, so turning a range back up restores the card.
@MainActor
package enum StatsOneViewChoice {
    private static let modulesKey = "stats.oneView.modules"
    private static let formatKey = "stats.oneView.format"

    package static func modules(for page: StatsPage) -> Set<StatsOneViewModule> {
        let available = Set(StatsOneViewModule.allCases.filter { $0.isAvailable(in: page) })
        guard let raw = UserDefaults.standard.stringArray(forKey: modulesKey) else {
            return StatsOneViewModule.defaults(for: page.range).intersection(available)
        }
        let stored = Set(raw.compactMap(StatsOneViewModule.init(rawValue:)))
        let usable = stored.intersection(available)
        return usable.isEmpty ? StatsOneViewModule.defaults(for: page.range).intersection(available) : usable
    }

    package static func format() -> StatsOneViewFormat {
        UserDefaults.standard.string(forKey: formatKey).flatMap(StatsOneViewFormat.init(rawValue:)) ?? .portrait
    }

    package static func remember(_ modules: Set<StatsOneViewModule>, format: StatsOneViewFormat) {
        UserDefaults.standard.set(modules.map(\.rawValue).sorted(), forKey: modulesKey)
        UserDefaults.standard.set(format.rawValue, forKey: formatKey)
    }

    package static func reset() {
        UserDefaults.standard.removeObject(forKey: modulesKey)
        UserDefaults.standard.removeObject(forKey: formatKey)
    }
}
