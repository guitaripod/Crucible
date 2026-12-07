import Foundation

package enum HistorySummary {
    /// "14 plays this week · 7 h 20 m". The time is left out unless every play in the week has a
    /// known duration, so a partial total never reads as a real one.
    package static func text(for items: [HistoryItem], now: Date) -> String? {
        let weekAgo = Int(now.addingTimeInterval(-7 * 24 * 3600).timeIntervalSince1970)
        let week = items.filter { ($0.viewedAt ?? 0) >= weekAgo }
        guard !week.isEmpty else { return nil }
        return detail(for: week, weekTotal: true)
    }

    /// "14 plays" or "14 plays · 7 h 20 m" for a day, a search or any other group of plays.
    package static func detail(for items: [HistoryItem], weekTotal: Bool = false) -> String? {
        guard !items.isEmpty else { return nil }
        var text = playsText(items.count, weekTotal: weekTotal)
        if let minutes = minutes(of: items) {
            text += " · " + durationText(minutes: minutes)
        }
        return text
    }

    package static func playsText(_ count: Int, weekTotal: Bool = false) -> String {
        guard weekTotal else { return String(localized: "\(count) plays") }
        return count == 1 ? String(localized: "1 play this week") : String(localized: "\(count) plays this week")
    }

    /// The runtime of every item in whole minutes, or nil when any item came without a duration.
    package static func minutes(of items: [HistoryItem]) -> Int? {
        guard !items.isEmpty else { return nil }
        let durations = items.compactMap(\.duration)
        guard durations.count == items.count else { return nil }
        let minutes = durations.reduce(0, +) / 60_000
        return minutes > 0 ? minutes : nil
    }

    package static func durationText(minutes: Int) -> String {
        minutes >= 60 ? String(localized: "\(minutes / 60) h \(minutes % 60) m") : String(localized: "\(minutes) m")
    }
}
