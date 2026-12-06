import Foundation

/// The words a period is called by on the dashboard, the journey and every share surface. One home,
/// so a poster and the screen it came from never name the same window differently.
package enum StatsRangeCopy {
    package static func period(_ range: StatsRange, year: Int) -> String {
        switch range {
        case .week: return String(localized: "LAST 7 DAYS")
        case .month: return String(localized: "LAST 30 DAYS")
        case .year: return "\(year)"
        case .allTime: return String(localized: "ALL TIME")
        }
    }

    package static func headline(_ range: StatsRange, year: Int) -> String {
        switch range {
        case .week: return String(localized: "My Week in Crucible")
        case .month: return String(localized: "My Month in Crucible")
        case .year: return String(localized: "My \(String(year)) in Crucible")
        case .allTime: return String(localized: "My Crucible, All Time")
        }
    }
}
