import CrucibleCore
import Foundation

/// Where Statistics was opened from. The screen opens on the range that belongs to that place — the
/// week from Home's week card, the year from Year in Review — and otherwise on the range the viewer
/// last chose, so arriving from anywhere shows the numbers that place was talking about.
package enum StatsEntryPoint: String, CaseIterable, Hashable, Sendable {
    case homeWeek
    case yearInReview
    case statistics
    case weeklyRecap
    case yearRecap
    case tour

    /// The range this place is about, or nil when the viewer's own last choice decides.
    package var preferredRange: StatsRange? {
        switch self {
        case .homeWeek, .weeklyRecap: return .week
        case .yearInReview, .yearRecap, .tour: return .year
        case .statistics: return nil
        }
    }

    /// The preferred range when it is available, else the remembered one, else the best free or Pro default.
    @MainActor
    package func initialRange(pro: Bool) -> StatsRange {
        if let preferred = preferredRange, pro || preferred == .week { return preferred }
        if let remembered = StatsRangeChoice.remembered(), pro || remembered == .week { return remembered }
        return pro ? .year : .week
    }
}

/// The Statistics range the viewer last picked, kept on the device. A range chosen by the place they
/// arrived from is only for that visit; only a tap on the chips is remembered.
@MainActor
package enum StatsRangeChoice {
    private static let key = "stats.range"

    package static func initial(for entry: StatsEntryPoint, pro: Bool = ProAccess.shared.hasFullAccess) -> StatsRange {
        entry.initialRange(pro: pro)
    }

    package static func remembered() -> StatsRange? {
        guard let raw = UserDefaults.standard.object(forKey: key) as? Int else { return nil }
        return StatsRange(rawValue: raw)
    }

    package static func remember(_ range: StatsRange) {
        UserDefaults.standard.set(range.rawValue, forKey: key)
    }
}
