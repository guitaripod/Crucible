import Foundation

/// A guided walk through the page, one idea at a time: the hours, the rhythm, the title, the taste,
/// the streaks, and an invitation to keep the whole thing. Built from a ``StatsPage`` so every
/// platform tells the same story in the same order, and only from what the range actually holds.
package struct StatsJourney: Equatable, Sendable {
    package enum Kind: String, CaseIterable, Hashable, Sendable {
        case hours, personality, title, taste, rhythm, finale
    }

    /// The one drawing a step leans on. Charts are kept as raw values so the screen can use its own
    /// chart view and the same journey can be drawn anywhere.
    package enum Art: Hashable, Sendable {
        case strip([Int])
        case clock([Int])
        case poster(thumb: String?, symbol: String)
        case chips([String])
        case trend([Double])
        case flame
    }

    package struct Step: Hashable, Sendable, Identifiable {
        package let kind: Kind
        package let eyebrow: String
        package let headline: String
        package let detail: String
        package let footnote: String?
        package let art: Art

        package var id: Kind { kind }

        package var accessibilityLabel: String {
            [eyebrow, headline, detail, footnote].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
        }
    }

    package let range: StatsRange
    package let periodText: String
    package let steps: [Step]

    /// A page with nothing to walk is only the opening and the wrap, which is not a path worth opening.
    package var isEmpty: Bool { steps.count < 3 }

    package init(page: StatsPage) {
        range = page.range
        periodText = page.periodText
        var steps: [Step] = [Self.hours(page)]
        if let personality = Self.personality(page) { steps.append(personality) }
        if let title = Self.title(page) { steps.append(title) }
        if let taste = Self.taste(page) { steps.append(taste) }
        if let rhythm = Self.rhythm(page) { steps.append(rhythm) }
        steps.append(Self.finale(page))
        self.steps = steps
    }

    private static func hours(_ page: StatsPage) -> Step {
        let hero = page.hero
        let detail = hero.detail.components(separatedBy: " · ").first ?? hero.detail
        return Step(
            kind: .hours,
            eyebrow: String(localized: "THE HOURS", comment: "First stop of the guided Statistics path"),
            headline: "\(hero.value.formatted()) \(hero.unit)",
            detail: detail,
            footnote: hero.since,
            art: levels(page).isEmpty ? .flame : .strip(levels(page))
        )
    }

    private static func personality(_ page: StatsPage) -> Step? {
        let clock = page.clock
        guard !clock.verdict.isEmpty, clock.hours.reduce(0, +) > 0 else { return nil }
        let detail = [clock.peakText, clock.peakWeekdayText].compactMap { $0 }.joined(separator: " · ")
        return Step(
            kind: .personality,
            eyebrow: String(localized: "YOUR RHYTHM", comment: "Second stop of the guided Statistics path"),
            headline: clock.verdict,
            detail: detail,
            footnote: nil,
            art: .clock(clock.hours)
        )
    }

    private static func title(_ page: StatsPage) -> Step? {
        if let show = page.topShows.first {
            let detail: String
            if let completion = show.completion {
                let percent = Int((completion * 100).rounded())
                detail = "\(show.valueText) · " + String(localized: "\(percent)% watched")
            } else {
                detail = show.valueText
            }
            return Step(
                kind: .title,
                eyebrow: String(localized: "YOUR SHOW", comment: "Third stop of the guided Statistics path"),
                headline: show.title,
                detail: detail,
                footnote: nil,
                art: .poster(thumb: show.thumb, symbol: "tv")
            )
        }
        if let movie = page.topMovies.first {
            return Step(
                kind: .title,
                eyebrow: String(localized: "YOUR FILM", comment: "Third stop of the guided Statistics path when no show ranked"),
                headline: movie.title,
                detail: movie.subtitle ?? String(localized: "Your most-watched film"),
                footnote: nil,
                art: .poster(thumb: movie.posterPath, symbol: movie.placeholderSymbol)
            )
        }
        return nil
    }

    private static func taste(_ page: StatsPage) -> Step? {
        guard case .ranked(let genres) = page.genres, let top = genres.first else { return nil }
        let percent = Int((top.share * 100).rounded())
        let others = genres.dropFirst().prefix(2).map(\.title)
        var detail = String(localized: "\(percent)% of your plays")
        if !others.isEmpty {
            detail += " · " + String(localized: "Then \(others.formatted(.list(type: .and)))")
        }
        return Step(
            kind: .taste,
            eyebrow: String(localized: "YOUR TASTE", comment: "Fourth stop of the guided Statistics path"),
            headline: top.title,
            detail: detail,
            footnote: nil,
            art: .chips(genres.prefix(4).map(\.title))
        )
    }

    private static func rhythm(_ page: StatsPage) -> Step? {
        let overview = page.snapshot.overview
        let headline: String
        if overview.currentStreak > 0 {
            headline = String(localized: "\(overview.currentStreak) day streak", comment: "Statistics path headline: the current run of days with a play")
        } else if overview.daysActive > 0 {
            headline = String(localized: "\(overview.daysActive) days watched", comment: "Statistics path headline: how many days had a play")
        } else {
            return nil
        }
        var detail = [String]()
        if let best = page.activity.bestDayText {
            detail.append(String(localized: "Best day \(best)"))
        }
        if let binge = page.longestBinge {
            detail.append(String(localized: "Longest binge \(binge.value) on \(binge.date)"))
        }
        let art: Art
        if let momentum = page.momentum, momentum.values.count >= 2 {
            art = .trend(momentum.values)
        } else {
            art = levels(page).isEmpty ? .flame : .strip(levels(page))
        }
        return Step(
            kind: .rhythm,
            eyebrow: String(localized: "YOUR STREAKS", comment: "Fifth stop of the guided Statistics path"),
            headline: headline,
            detail: detail.joined(separator: " · "),
            footnote: nil,
            art: art
        )
    }

    private static func finale(_ page: StatsPage) -> Step {
        Step(
            kind: .finale,
            eyebrow: String(localized: "THE WRAP", comment: "Last stop of the guided Statistics path"),
            headline: String(localized: "That's a wrap"),
            detail: String(localized: "Keep the numbers you care about on one card, then share it."),
            footnote: page.periodText,
            art: .flame
        )
    }

    /// The last 78 days of the heatmap as levels, for the strip art.
    private static func levels(_ page: StatsPage) -> [Int] {
        page.heatmap.cells
            .sorted { $0.dayEpoch < $1.dayEpoch }
            .suffix(78)
            .map(\.level)
    }
}
