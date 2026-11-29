import Foundation

/// Which of the viewer's watches the History shows.
package enum WebHistoryFilter: String, CaseIterable, Sendable {
    case all, inProgress, watched, shorts
}

/// The History laid out by when it was watched: today and yesterday, each day of the week before, then a month at a time,
/// the latest first, with how much was watched in each.
package struct WebHistoryGuide: Sendable {
    /// A stretch of time the watches of a section fall in.
    package enum Bucket: Sendable, Hashable {
        case today, yesterday
        /// A day in the last week, named by its weekday.
        case day(Date)
        /// A month, for everything older than a week.
        case month(Date)
    }

    package struct Section: Sendable, Hashable, Identifiable {
        package var bucket: Bucket
        package var items: [WebWatch]

        package var id: String {
            switch bucket {
            case .today: "today"
            case .yesterday: "yesterday"
            case .day(let date): "day-\(Int(date.timeIntervalSince1970))"
            case .month(let date): "month-\(Int(date.timeIntervalSince1970))"
            }
        }

        /// How much of the videos of the section was watched, in seconds.
        package var watchedSeconds: Double { items.reduce(0) { $0 + WebHistoryGuide.watchedSeconds(of: $1) } }
    }

    package let sections: [Section]
    package let filter: WebHistoryFilter
    package let query: String

    /// How many watches the guide shows.
    package var count: Int { sections.reduce(0) { $0 + $1.items.count } }

    /// How much of what the guide shows was watched, in seconds.
    package var watchedSeconds: Double { sections.reduce(0) { $0 + $1.watchedSeconds } }

    package var isEmpty: Bool { sections.isEmpty }

    /// The watches in the order they happened, the latest first, are the ones that pass `filter` and match every word of
    /// `query` in a title or a channel's name.
    package init(history: [WebWatch], filter: WebHistoryFilter = .all, query: String = "", now: Date = Date(), calendar: Calendar = .current) {
        self.filter = filter
        self.query = query
        let words = Self.words(of: query)
        let kept = history.filter { Self.passes($0, filter) && Self.matches($0.entry, words) }.sorted { $0.watchedAt > $1.watchedAt }
        var built: [Section] = []
        for watch in kept {
            let bucket = Self.bucket(of: watch.watchedAt, now: now, calendar: calendar)
            if built.last?.bucket == bucket {
                built[built.count - 1].items.append(watch)
            } else {
                built.append(Section(bucket: bucket, items: [watch]))
            }
        }
        sections = built
    }

    /// A video longer than this is taken for a stream, whose bar full says it was left running, not watched through.
    private static let streamLength: Double = 3 * 3600

    /// What a watch counts for in the time watched: the time actually played where that was kept, else how far the viewer got
    /// (the whole video once finished); a long video whose time was not kept counts for nothing, since how much of it was
    /// watched is not known.
    package static func watchedSeconds(of watch: WebWatch) -> Double {
        if let played = watch.played { return min(played, max(watch.duration, watch.position)) }
        if watch.duration > streamLength { return 0 }
        return watch.isFinished ? max(watch.duration, watch.position) : watch.position
    }

    /// The videos begun and left, the latest first, which Resume plays one after another.
    package static func unfinished(in history: [WebWatch]) -> [WebWatch] {
        history.filter { passes($0, .inProgress) }.sorted { $0.watchedAt > $1.watchedAt }
    }

    /// The entries whose title or channel has every word of `query`, in the order given; all of them for no words.
    package static func filtered(_ entries: [WebEntry], query: String) -> [WebEntry] {
        let words = words(of: query)
        return entries.filter { matches($0, words) }
    }

    private static func passes(_ watch: WebWatch, _ filter: WebHistoryFilter) -> Bool {
        switch filter {
        case .all: true
        case .inProgress: !watch.isFinished && watch.position >= WebLibrary.worthResuming && !watch.entry.isLive
        case .watched: watch.isFinished
        case .shorts: watch.entry.isShort
        }
    }

    private static func words(of query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map { $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
    }

    private static func matches(_ entry: WebEntry, _ words: [String]) -> Bool {
        guard !words.isEmpty else { return true }
        let haystack = [entry.title, entry.channel ?? ""].joined(separator: " ").folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return words.allSatisfy { haystack.contains($0) }
    }

    private static func bucket(of date: Date, now: Date, calendar: Calendar) -> Bucket {
        let day = calendar.startOfDay(for: date)
        let days = calendar.dateComponents([.day], from: day, to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case ..<1: return .today
        case 1: return .yesterday
        case 2..<7: return .day(day)
        default: return .month(calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? day)
        }
    }
}
