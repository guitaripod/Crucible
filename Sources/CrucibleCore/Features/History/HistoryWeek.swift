import Foundation

/// The last seven days of plays as a summary card shows them: how many, how long, which day each
/// fell on and, when one title keeps coming back, what the week was mostly made of.
package struct HistoryWeek: Hashable, Sendable {
    package struct Day: Hashable, Sendable {
        package let day: Date
        package let count: Int
    }

    package let playCount: Int
    package let minutes: Int?
    package let topTitle: String?
    package let days: [Day]

    package static func make(for items: [HistoryItem], now: Date = Date(), calendar: Calendar = .current) -> HistoryWeek? {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -6, to: today) else { return nil }
        var counts = [Date: Int]()
        var week = [HistoryItem]()
        for item in items {
            guard let viewedAt = item.viewedAt else { continue }
            let day = calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(viewedAt)))
            guard day >= start, day <= today else { continue }
            counts[day, default: 0] += 1
            week.append(item)
        }
        guard !week.isEmpty else { return nil }
        var days = [Day]()
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            days.append(Day(day: day, count: counts[day] ?? 0))
        }
        return HistoryWeek(playCount: week.count, minutes: HistorySummary.minutes(of: week), topTitle: mostWatched(in: week), days: days)
    }

    /// The title played most in the week, counting every episode of a show as the show. Only a title played more than
    /// once counts, and a tie goes to the most recent play since the feed arrives newest first.
    private static func mostWatched(in week: [HistoryItem]) -> String? {
        var order = [String]()
        var counts = [String: Int]()
        for item in week {
            let name = (item.type == "episode" ? item.grandparentTitle : item.title)?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let name, !name.isEmpty else { continue }
            if counts[name] == nil { order.append(name) }
            counts[name, default: 0] += 1
        }
        var title: String?
        var best = 1
        for name in order {
            let count = counts[name] ?? 0
            if count > best {
                best = count
                title = name
            }
        }
        return title
    }
}
