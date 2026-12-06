import Foundation

/// The words and numbers of the "Share Your Year" poster, resolved from a page without any artwork so
/// the same facts can be laid out for any format. The iPhone adds the downloaded posters on top.
package struct StatsShareFacts: Sendable {
    package struct Figure: Hashable, Sendable {
        package let value: String
        package let label: String
    }

    package struct Title: Hashable, Sendable {
        package let rank: Int
        package let name: String
        package let caption: String
        package let thumb: String?
        package let placeholderSymbol: String
    }

    package let period: String
    package let shareTitle: String
    package let eyebrow: String
    package let heroValue: String
    package let heroUnit: String
    package let heroDetail: String
    package let figures: [Figure]
    package let titles: [Title]
    package let genres: [String]
    package let heatmap: HeatmapModel?
    package let summary: String

    package init(page: StatsPage, time: StatsTime = StatsTime(), now: Date = Date()) {
        let overview = page.snapshot.overview
        let hero = page.hero
        let year = time.calendar.component(.year, from: now)
        let titles = Self.rankedTitles(in: page.snapshot)
        let value = hero.value.formatted()
        let detail = hero.detail.components(separatedBy: " · ").first ?? hero.detail
        period = StatsRangeCopy.period(page.range, year: year)
        shareTitle = StatsRangeCopy.headline(page.range, year: year)
        eyebrow = hero.eyebrow
        heroValue = value
        heroUnit = hero.unit
        heroDetail = detail
        figures = [
            Figure(value: StatsFormat.abbreviatedCount(overview.totalPlays), label: String(localized: "Plays")),
            Figure(value: "\(overview.daysActive)", label: String(localized: "Days Active")),
            Figure(value: "\(overview.longestStreak)", label: String(localized: "Day Streak")),
            page.longestBinge.map { Figure(value: $0.value.replacingOccurrences(of: " ", with: ""), label: String(localized: "Longest Binge")) }
                ?? Figure(value: StatsFormat.abbreviatedCount(overview.showsWatched + overview.moviesWatched), label: String(localized: "Titles")),
        ]
        self.titles = titles
        genres = page.snapshot.genres.prefix(4).map(\.genre)
        heatmap = page.heatmap.cells.isEmpty ? nil : page.heatmap
        let names = titles.map(\.name).joined(separator: ", ")
        summary = String(localized: "\(shareTitle): \(value) \(hero.unit) \(detail), \(overview.totalPlays) plays, \(overview.daysActive) days active.")
            + (titles.isEmpty ? "" : " " + String(localized: "Most watched: \(names)."))
    }

    /// The three most-played titles across shows and movies. Ties go to shows.
    private static func rankedTitles(in snapshot: StatsSnapshot) -> [Title] {
        StatsTitleRanking.top(snapshot, limit: 3).enumerated().map { index, entry in
            Title(
                rank: index + 1,
                name: entry.name,
                caption: entry.caption,
                thumb: entry.thumb,
                placeholderSymbol: entry.placeholderSymbol
            )
        }
    }
}
