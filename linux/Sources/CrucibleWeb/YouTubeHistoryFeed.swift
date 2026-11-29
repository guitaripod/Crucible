import Foundation

/// A video of the signed-in account's own watch history, with how far the account says it was watched.
package struct YouTubeAccountWatch: Sendable, Equatable {
    package var entry: WebEntry
    /// How much of the video was watched, from 0 to 100.
    package var percent: Double
    /// When it was watched, to the minute where this machine knows it and to the order the account lists it in otherwise.
    package var watchedAt: Date

    package init(entry: WebEntry, percent: Double, watchedAt: Date) {
        self.entry = entry
        self.percent = percent
        self.watchedAt = watchedAt
    }
}

/// One page of the account's watch history (`browse` of `FEhistory`, and the pages after it): the videos in the order the
/// site lists them, the latest first, each under the day the site files it under, and where the next page is. The site
/// names a day, never a time, and says nothing of Shorts beyond a shelf, which is left out.
package struct YouTubeHistoryFeed: Sendable {
    package struct Item: Sendable, Equatable {
        package var id: String
        package var title: String
        package var channel: String?
        package var duration: Double
        /// How much was watched, from 0 to 100; the site never shows less than 10 for a video it was begun.
        package var percent: Double
        /// The title of the section the site lists the video in: "Today", "Yesterday", a weekday or a date.
        package var day: String
    }

    package let items: [Item]
    package let continuation: String?

    package init(items: [Item], continuation: String? = nil) {
        self.items = items
        self.continuation = continuation
    }

    package init(data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw YouTubeError.unreadable }
        let context = (root["responseContext"] as? [String: Any])?["mainAppWebResponseContext"] as? [String: Any]
        if context?["loggedOut"] as? Bool == true { throw YouTubeError.signedOut }
        var found: [Item] = []
        Self.collect(root, into: &found)
        items = found
        continuation = Self.continuation(in: root)
    }

    private static func collect(_ value: Any, into items: inout [Item]) {
        if let dictionary = value as? [String: Any] {
            if let section = dictionary["itemSectionRenderer"] as? [String: Any] {
                read(section, into: &items)
                return
            }
            for child in dictionary.values { collect(child, into: &items) }
        } else if let list = value as? [Any] {
            for child in list { collect(child, into: &items) }
        }
    }

    private static func read(_ section: [String: Any], into items: inout [Item]) {
        let header = (section["header"] as? [String: Any])?["itemSectionHeaderRenderer"] as? [String: Any]
        let day = text(header?["title"]) ?? ""
        for content in section["contents"] as? [[String: Any]] ?? [] {
            guard let lockup = content["lockupViewModel"] as? [String: Any], lockup["contentType"] as? String == "LOCKUP_CONTENT_TYPE_VIDEO",
                  let id = lockup["contentId"] as? String else { continue }
            let metadata = (lockup["metadata"] as? [String: Any])?["lockupMetadataViewModel"] as? [String: Any]
            let title = ((metadata?["title"] as? [String: Any])?["content"] as? String) ?? ""
            items.append(Item(id: id, title: title, channel: channel(in: metadata), duration: duration(in: lockup),
                              percent: first("startPercent", in: lockup).flatMap(number) ?? 0, day: day))
        }
    }

    private static func channel(in metadata: [String: Any]?) -> String? {
        let rows = ((((metadata?["metadata"] as? [String: Any])?["contentMetadataViewModel"]) as? [String: Any])?["metadataRows"]) as? [[String: Any]]
        let part = (rows?.first?["metadataParts"] as? [[String: Any]])?.first
        return ((part?["text"] as? [String: Any])?["content"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The length the thumbnail's badge shows ("24:45", "1:36:36"); 0 for a badge that is not a length.
    private static func duration(in lockup: [String: Any]) -> Double {
        var badges: [[String: Any]] = []
        collectAll("thumbnailBadgeViewModel", in: lockup, into: &badges)
        for badge in badges {
            guard let label = badge["text"] as? String else { continue }
            let parts = label.split(separator: ":").map { Double($0) }
            guard (2...3).contains(parts.count), parts.allSatisfy({ $0 != nil }) else { continue }
            return parts.reduce(0) { $0 * 60 + ($1 ?? 0) }
        }
        return 0
    }

    private static func first(_ key: String, in value: Any) -> Any? {
        if let dictionary = value as? [String: Any] {
            if let found = dictionary[key] { return found }
            for child in dictionary.values { if let found = first(key, in: child) { return found } }
        } else if let list = value as? [Any] {
            for child in list { if let found = first(key, in: child) { return found } }
        }
        return nil
    }

    private static func collectAll(_ key: String, in value: Any, into found: inout [[String: Any]]) {
        if let dictionary = value as? [String: Any] {
            if let match = dictionary[key] as? [String: Any] { found.append(match) }
            for child in dictionary.values { collectAll(key, in: child, into: &found) }
        } else if let list = value as? [Any] {
            for child in list { collectAll(key, in: child, into: &found) }
        }
    }

    private static func continuation(in root: [String: Any]) -> String? {
        let endpoint = (first("continuationItemRenderer", in: root) as? [String: Any])?["continuationEndpoint"] as? [String: Any]
        return (endpoint?["continuationCommand"] as? [String: Any])?["token"] as? String
    }

    private static func number(_ value: Any) -> Double? {
        if let number = value as? Double { return number }
        if let number = value as? Int { return Double(number) }
        return nil
    }

    private static func text(_ value: Any?) -> String? {
        guard let dictionary = value as? [String: Any] else { return nil }
        if let simple = dictionary["simpleText"] as? String { return simple }
        let runs = (dictionary["runs"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined()
        return runs.flatMap { $0.isEmpty ? nil : $0 }
    }
}

extension YouTubeHistoryFeed {
    private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    private static let dateFormats = ["MMM d, yyyy", "MMMM d, yyyy", "d MMM yyyy", "MMM d yyyy", "MMM d", "MMMM d", "d MMM", "d MMMM"]

    /// The start of the day a section title names: today, yesterday, a weekday of the last week or a date; nil for a title
    /// that is none of those.
    package static func day(of title: String, now: Date, calendar: Calendar) -> Date? {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let today = calendar.startOfDay(for: now)
        switch text.lowercased() {
        case "today": return today
        case "yesterday": return calendar.date(byAdding: .day, value: -1, to: today)
        default: break
        }
        if let weekday = weekdays.firstIndex(of: text.lowercased()) {
            for back in 2...7 {
                guard let day = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
                if calendar.component(.weekday, from: day) == weekday + 1 { return day }
            }
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        for format in dateFormats {
            formatter.dateFormat = format
            guard var date = formatter.date(from: text) else { continue }
            if !format.contains("y") {
                var components = calendar.dateComponents([.month, .day], from: date)
                components.year = calendar.component(.year, from: today)
                guard let thisYear = calendar.date(from: components) else { continue }
                date = thisYear > today ? (calendar.date(byAdding: .year, value: -1, to: thisYear) ?? thisYear) : thisYear
            }
            return calendar.startOfDay(for: date)
        }
        return nil
    }

    /// The videos as watches with a time each. A video this machine knows the time of (`knownTime`) keeps it when it fits
    /// the day and the order the site lists; the others are spread between their neighbours within their day, so the
    /// latest one still comes first.
    package func watches(now: Date, calendar: Calendar = .current, knownTime: (String) -> Date? = { _ in nil }) -> [YouTubeAccountWatch] {
        guard !items.isEmpty else { return [] }
        var days: [Date] = []
        var previous = calendar.startOfDay(for: now)
        for item in items {
            previous = Self.day(of: item.day, now: now, calendar: calendar) ?? previous
            days.append(previous)
        }
        var times = [Date?](repeating: nil, count: items.count)
        var start = 0
        while start < items.count {
            var end = start
            while end < items.count, days[end] == days[start] { end += 1 }
            let day = days[start]
            let ceiling = calendar.isDate(day, inSameDayAs: now) ? now : day.addingTimeInterval(86_399)
            var limit = ceiling
            for index in start..<end {
                guard let known = knownTime(items[index].id), known >= day, known <= limit else { continue }
                times[index] = known
                limit = known
            }
            var cursor = start
            var upper = ceiling
            while cursor < end {
                if let time = times[cursor] {
                    upper = time
                    cursor += 1
                    continue
                }
                var run = cursor
                while run < end, times[run] == nil { run += 1 }
                let lower = run < end ? (times[run] ?? day) : day
                let count = run - cursor
                for offset in 0..<count {
                    times[cursor + offset] = upper.addingTimeInterval(-upper.timeIntervalSince(lower) * Double(offset + 1) / Double(count + 1))
                }
                cursor = run
            }
            start = end
        }
        return items.indices.map { index in
            let item = items[index]
            let address = "https://www.youtube.com/watch?v=\(item.id)"
            let entry = WebEntry(id: item.id, url: address, title: item.title, channel: item.channel, duration: item.duration > 0 ? item.duration : nil,
                                 thumbnail: "https://i.ytimg.com/vi/\(item.id)/hqdefault.jpg")
            return YouTubeAccountWatch(entry: entry, percent: item.percent, watchedAt: times[index] ?? now)
        }
    }
}
