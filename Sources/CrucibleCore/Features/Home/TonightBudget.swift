import Foundation

/// How long the viewer has tonight. Home keeps only what can finish inside it, so nothing it offers runs past bedtime.
package enum TonightBudget: String, CaseIterable, Codable, Sendable {
    case any
    case halfHour
    case hour
    case twoHours

    /// The budget in seconds, nil for no limit.
    package var seconds: Double? {
        switch self {
        case .any: nil
        case .halfHour: 30 * 60
        case .hour: 60 * 60
        case .twoHours: 120 * 60
        }
    }

    /// The chip's word: "Any length", "30 min", "1 hour", "2 hours".
    package var title: String {
        switch self {
        case .any: String(localized: "Any length", comment: "Tonight I have: the choice that keeps every title on Home, whatever its runtime")
        case .halfHour: String(localized: "30 min", comment: "Tonight I have: half an hour; Home keeps only what finishes in it")
        case .hour: String(localized: "1 hour", comment: "Tonight I have: one hour; Home keeps only what finishes in it")
        case .twoHours: String(localized: "2 hours", comment: "Tonight I have: two hours; Home keeps only what finishes in it")
        }
    }

    /// Whether `needed` seconds of watching fit, with a little grace for end credits: a 32-minute episode still fits half an hour.
    package func fits(_ needed: Double) -> Bool {
        guard let seconds else { return true }
        return needed <= seconds + Self.creditsGrace(for: seconds)
    }

    /// A tenth of the budget, at most five minutes: most runtimes carry a few minutes of credits nobody sits through.
    private static func creditsGrace(for seconds: Double) -> Double {
        min(5 * 60, seconds / 10)
    }

    /// Whether `item` can finish inside the budget from `position`. A movie or episode needs what is left of it; a show
    /// needs one episode, whose runtime the server reports on the show. A title without a runtime never fits a limit, since
    /// nobody can promise it ends in time.
    package func fits(_ item: PlexMetadata, position: Double) -> Bool {
        guard seconds != nil else { return true }
        guard let needed = Self.secondsNeeded(item, position: position) else { return false }
        return fits(needed)
    }

    /// Seconds `item` needs to finish when it starts now from `position`, nil when the server sent no runtime.
    package static func secondsNeeded(_ item: PlexMetadata, position: Double) -> Double? {
        let duration = item.durationSecs
        guard duration > 0 else { return nil }
        guard ["movie", "episode"].contains(item.mediaType), position > 0, position < duration else { return duration }
        return duration - position
    }
}

/// The words around the Tonight I have choice, shared by every platform.
package enum TonightCopy {
    /// The question the chips answer, and their spoken name.
    package static var prompt: String {
        String(localized: "Tonight I have", comment: "Label before the time choices on Home (Any length, 30 min, 1 hour, 2 hours)")
    }

    /// The menu's own label where the times are behind one control, e.g. "Tonight I have: 1 hour".
    package static func choiceTitle(_ budget: TonightBudget) -> String {
        String(localized: "Tonight I have: \(budget.title)", comment: "Menu button on Apple TV Home that picks a time, e.g. Tonight I have: 1 hour")
    }

    /// "Everything here ends by 10:15 PM": the latest anything on Home can finish when the budget starts now.
    package static func endsBy(_ budget: TonightBudget, now: Date = Date()) -> String? {
        guard let seconds = budget.seconds else { return nil }
        let time = now.addingTimeInterval(seconds).formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(Formatters.displayLocale))
        return String(localized: "Everything here ends by \(time)", comment: "Under the Tonight I have choices on Home, e.g. Everything here ends by 10:15 PM")
    }

    /// Title of the message Home shows when a budget leaves nothing on it.
    package static func nothingFitsTitle(_ budget: TonightBudget) -> String {
        String(localized: "Nothing Here Fits in \(budget.title)", comment: "Home after the viewer chose a time and nothing fits, e.g. Nothing Here Fits in 30 min")
    }

    /// How many titles Home set aside for needing longer.
    package static func nothingFitsMessage(hidden: Int) -> String {
        String(localized: "\(hidden) titles on Home need longer. Pick more time, or show everything.", comment: "Home after the viewer chose a time and nothing fits; the number is how many titles it set aside")
    }

    /// The button that drops the budget again.
    package static var showEverything: String {
        String(localized: "Show Everything", comment: "Button that drops the Tonight I have time limit so Home shows every title again")
    }

    /// What choosing `budget` does, for VoiceOver.
    package static func hint(_ budget: TonightBudget) -> String {
        budget == .any
            ? String(localized: "Shows every title on Home.", comment: "VoiceOver hint for the Any length choice of Tonight I have")
            : String(localized: "Keeps only what finishes in this time.", comment: "VoiceOver hint for a time choice of Tonight I have (30 min, 1 hour, 2 hours)")
    }
}

/// Keeps tonight's budget. Tonight ends at five in the morning, so a budget set before the last 5 AM has lapsed and Home
/// opens on Any length again the next day.
@MainActor
package enum TonightBudgetStore {
    nonisolated package static let storageKey = "tonightBudget.v1"
    private static var observers = [UUID: @MainActor () -> Void]()

    private struct Saved: Codable {
        let budget: TonightBudget
        let setAt: Date
    }

    nonisolated package static func current(in defaults: UserDefaults = .standard, now: Date = Date(), calendar: Calendar = .current) -> TonightBudget {
        guard let data = defaults.data(forKey: storageKey),
              let saved = try? JSONDecoder().decode(Saved.self, from: data),
              saved.setAt >= nightStart(before: now, calendar: calendar),
              saved.setAt <= now.addingTimeInterval(60) else { return .any }
        return saved.budget
    }

    package static func set(_ budget: TonightBudget, in defaults: UserDefaults = .standard, now: Date = Date()) {
        if budget == .any {
            defaults.removeObject(forKey: storageKey)
        } else if let data = try? JSONEncoder().encode(Saved(budget: budget, setAt: now)) {
            defaults.set(data, forKey: storageKey)
        }
        observers.values.forEach { $0() }
    }

    /// The last 5 AM at or before `now`: where tonight began.
    nonisolated package static func nightStart(before now: Date, calendar: Calendar = .current) -> Date {
        let fiveToday = calendar.date(bySettingHour: 5, minute: 0, second: 0, of: now) ?? now
        return fiveToday <= now ? fiveToday : calendar.date(byAdding: .day, value: -1, to: fiveToday) ?? fiveToday
    }

    @discardableResult
    package static func addObserver(_ handler: @escaping @MainActor () -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    package static func removeObserver(_ token: UUID) {
        observers[token] = nil
    }
}
