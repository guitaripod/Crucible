import Foundation

/// What the Top Shelf, and the widget on iPhone and iPad, do for the current Pro status. Both are Pro features: free installs
/// publish no titles.
package enum ProTVTopShelf {
    package enum Action: Equatable, Sendable {
        case publish
        case clear
        case wait
    }

    /// Pro publishes, and so does a free install while its Pro Week runs; otherwise a free install clears whatever an earlier
    /// version, an expired plan or an ended week left. An unanswered store waits, so a Pro user's Top Shelf is not wiped and
    /// rewritten while the first answer is on its way.
    package static func action(for status: ProStatus, isProWeekActive: Bool = false) -> Action {
        switch status {
        case .pro: return .publish
        case .free: return isProWeekActive ? .publish : .clear
        case .unknown: return .wait
        }
    }
}
