import Foundation

/// The length bands YouTube's own search offers: under 4 minutes, 4 to 20 minutes and over 20 minutes. A length limit
/// searches inside its band, so the results are the videos it asks for rather than the first ones whatever their length.
package enum WebFeedLength: String, Sendable, Codable, Equatable {
    case underFour
    case fourToTwenty
    case overTwenty

    /// The band whose results hold every length the limits allow, or nil when no single band does.
    package static func band(minMinutes: Double?, maxMinutes: Double?) -> WebFeedLength? {
        if let maxMinutes, maxMinutes <= 4 { return .underFour }
        if let minMinutes, minMinutes >= 20 { return .overTwenty }
        if let maxMinutes, maxMinutes <= 20 { return .fourToTwenty }
        return nil
    }

    /// The `sp` parameter of YouTube's results page for this band.
    package var parameter: String {
        switch self {
        case .underFour: "EgIYAQ=="
        case .fourToTwenty: "EgIYAw=="
        case .overTwenty: "EgIYAg=="
        }
    }
}

/// What a custom feed searches for and which videos it may keep, read from the person's own model's answer to their
/// sentence. The model proposes; the limits it names are applied in code, never left to the choosing.
package struct WebFeedPlan: Sendable, Codable, Equatable {
    package static let queryLimit = 4
    package static let resultsPerQuery = 40

    package var queries: [String]
    package var maxMinutes: Double?
    package var minMinutes: Double?
    package var shorts: Bool
    package var live: Bool
    package var title: String

    package init(queries: [String], maxMinutes: Double? = nil, minMinutes: Double? = nil, shorts: Bool = false, live: Bool = false, title: String = "") {
        var unique: [String] = []
        for query in queries.map({ WebFeedText.cleaned($0, limit: 80) }) where !query.isEmpty {
            guard !unique.contains(where: { $0.caseInsensitiveCompare(query) == .orderedSame }) else { continue }
            unique.append(query)
        }
        self.queries = Array(unique.prefix(Self.queryLimit))
        let most = Self.positive(maxMinutes)
        let least = Self.positive(minMinutes).flatMap { lowest -> Double? in
            guard let most else { return lowest }
            return lowest <= most ? lowest : nil
        }
        self.maxMinutes = most
        self.minMinutes = least
        self.shorts = shorts
        self.live = live
        self.title = WebFeedText.cleaned(title, limit: 40)
    }

    /// The plan the person's model wrote, read leniently: a number may come as text and a missing key counts as none. Nil
    /// when no search is among it.
    package static func parse(_ reply: String) -> WebFeedPlan? {
        guard let data = WebFeedJSON.object(in: reply), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let queries = (root["queries"] as? [Any])?.compactMap { $0 as? String } ?? []
        let plan = WebFeedPlan(queries: queries, maxMinutes: minutes(root["max_minutes"]), minMinutes: minutes(root["min_minutes"]),
                               shorts: root["shorts"] as? Bool ?? false, live: root["live"] as? Bool ?? false,
                               title: root["title"] as? String ?? "")
        return plan.queries.isEmpty ? nil : plan
    }

    /// The length band the searches use, when one YouTube filter holds every length the limits allow.
    package var length: WebFeedLength? {
        WebFeedLength.band(minMinutes: minMinutes, maxMinutes: maxMinutes)
    }

    /// The address one query is searched at: YouTube's results page filtered to the band, or the first results of a plain
    /// search when no band fits.
    package func searchAddress(for query: String) -> String {
        guard let length else { return "ytsearch\(Self.resultsPerQuery):\(query)" }
        var components = URLComponents(string: "https://www.youtube.com/results")
        components?.queryItems = [URLQueryItem(name: "search_query", value: query), URLQueryItem(name: "sp", value: length.parameter)]
        return components?.string ?? "ytsearch\(Self.resultsPerQuery):\(query)"
    }

    private static func positive(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }

    private static func minutes(_ value: Any?) -> Double? {
        if let number = value as? Double { return positive(number) }
        if let number = value as? Int { return positive(Double(number)) }
        if let text = value as? String { return positive(Double(text.trimmingCharacters(in: .whitespaces))) }
        return nil
    }
}

/// The videos a custom feed may keep, from the results of its searches: each video once, in the order the searches
/// ranked them, round by round across the queries, with the limits of the plan applied and no channel flooding the list.
package enum WebFeedPool {
    package static let limit = 60
    package static let channelLimit = 4
    /// The longest video a feed keeps when its request names no maximum length.
    package static let defaultCeilingMinutes: Double = 180

    package static func candidates(_ results: [[WebEntry]], plan: WebFeedPlan) -> [WebEntry] {
        var seen = Set<String>()
        var perChannel: [String: Int] = [:]
        var pool: [WebEntry] = []
        let depth = results.map(\.count).max() ?? 0
        for index in 0..<depth {
            for list in results where index < list.count && pool.count < limit {
                let entry = list[index]
                guard fits(entry, plan: plan), !seen.contains(entry.id) else { continue }
                let channel = entry.channelID ?? entry.channel ?? ""
                guard perChannel[channel, default: 0] < channelLimit else { continue }
                seen.insert(entry.id)
                perChannel[channel, default: 0] += 1
                pool.append(entry)
            }
        }
        return pool
    }

    /// Whether a search result is a video the plan asks for: a broadcast only when live is asked, a Short only when
    /// Shorts are asked, and a length inside the limits, which default to the ceiling when the request names no maximum.
    package static func fits(_ entry: WebEntry, plan: WebFeedPlan) -> Bool {
        guard entry.kind == .video, !entry.isUpcoming else { return false }
        if plan.live { return entry.isLive }
        if entry.isLive { return false }
        let isShort = entry.isShort || (entry.duration.map { $0 <= 60 } ?? false)
        if plan.shorts { return isShort }
        if isShort { return false }
        guard let duration = entry.duration else { return plan.maxMinutes == nil && plan.minMinutes == nil }
        let minutes = duration / 60
        return minutes <= (plan.maxMinutes ?? defaultCeilingMinutes) && minutes >= (plan.minMinutes ?? 0)
    }
}

/// One video a custom feed shows, with the sentence the person's model wrote about why it fits.
package struct WebFeedPick: Sendable, Codable, Equatable {
    package var entry: WebEntry
    package var why: String
}

/// The person's model's choice among the candidates: the picks in its order, each video once, no more than two from one
/// channel, and the note it wrote when it found fewer than three.
package enum WebFeedChoice {
    package static let limit = 12
    package static let channelLimit = 2

    package struct Answer: Sendable, Equatable {
        package let picks: [WebFeedPick]
        package let note: String
    }

    package static func read(_ reply: String, candidates: [WebEntry]) -> Answer? {
        guard let data = WebFeedJSON.object(in: reply), let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["picks"] as? [Any] else { return nil }
        var chosen = Set<Int>()
        var perChannel: [String: Int] = [:]
        var picks: [WebFeedPick] = []
        for case let item as [String: Any] in items where picks.count < limit {
            guard let number = index(item["n"]), candidates.indices.contains(number - 1), chosen.insert(number).inserted else { continue }
            let entry = candidates[number - 1]
            let channel = entry.channelID ?? entry.channel ?? ""
            guard perChannel[channel, default: 0] < channelLimit else { continue }
            perChannel[channel, default: 0] += 1
            picks.append(WebFeedPick(entry: entry, why: WebFeedText.cleaned(item["why"] as? String ?? "", limit: 160)))
        }
        return Answer(picks: picks, note: WebFeedText.cleaned(root["note"] as? String ?? "", limit: 200))
    }

    private static func index(_ value: Any?) -> Int? {
        if let number = value as? Int { return number }
        if let number = value as? Double, number.rounded() == number { return Int(number) }
        if let text = value as? String { return Int(text.trimmingCharacters(in: .whitespaces)) }
        return nil
    }
}

/// A saved custom feed: the sentence it came from, its plan, what it showed and when, kept in the viewer's library. Its
/// picks are refreshed when they are older than six hours, or when the viewer asks.
package struct WebCustomFeed: Sendable, Codable, Equatable, Identifiable {
    package static let lifetime: TimeInterval = 6 * 60 * 60

    package let id: String
    package var request: String
    package var title: String
    package var plan: WebFeedPlan
    package var picks: [WebFeedPick]
    package var createdAt: Date
    package var refreshedAt: Date

    package init(id: String = UUID().uuidString, request: String, title: String, plan: WebFeedPlan, picks: [WebFeedPick], createdAt: Date, refreshedAt: Date) {
        self.id = id
        self.request = request
        self.title = title
        self.plan = plan
        self.picks = picks
        self.createdAt = createdAt
        self.refreshedAt = refreshedAt
    }

    package func isStale(at now: Date = Date()) -> Bool {
        now.timeIntervalSince(refreshedAt) >= Self.lifetime
    }

    package func refreshed(picks: [WebFeedPick], at date: Date) -> WebCustomFeed {
        var copy = self
        copy.picks = picks
        copy.refreshedAt = date
        return copy
    }
}

/// What goes to the person's model: their sentence, the year, and the search results as numbered lines.
package enum WebFeedPrompts {
    package static let requestLimit = 300
    package static let summaryLimit = 120

    package static func planInput(_ request: String, year: Int) -> String {
        "Year: \(year)\nRequest: \(WebFeedText.cleaned(request, limit: requestLimit))"
    }

    package static func pickInput(_ request: String, candidates: [WebEntry]) -> String {
        let lines = candidates.enumerated().map { offset, entry in
            [String(offset + 1), WebFeedText.cleaned(entry.title, limit: 160), WebFeedText.cleaned(entry.channel ?? "", limit: 60),
             length(entry), views(entry), WebFeedText.cleaned(entry.summary ?? "", limit: summaryLimit)].joined(separator: "|")
        }
        return "Request: \(WebFeedText.cleaned(request, limit: requestLimit))\nMost to choose: \(WebFeedChoice.limit)\nResults:\n" + lines.joined(separator: "\n")
    }

    private static func length(_ entry: WebEntry) -> String {
        if entry.isLive { return "live" }
        guard let duration = entry.duration, duration > 0 else { return "unknown" }
        return "\(max(1, Int((duration / 60).rounded()))) min"
    }

    private static func views(_ entry: WebEntry) -> String {
        guard let count = entry.viewCount else { return "unknown views" }
        return "\(count) views"
    }
}

/// The first JSON object in a model's reply, past any reasoning it wrote first and any code fence around it.
package enum WebFeedJSON {
    package static func object(in text: String) -> Data? {
        var body = text
        if let close = body.range(of: "</think>", options: .backwards) { body = String(body[close.upperBound...]) }
        guard let start = body.firstIndex(of: "{"), let end = body.lastIndex(of: "}"), start < end else { return nil }
        return Data(body[start...end].utf8)
    }
}

/// Text as the model and the screens take it: one line, no quote marks, no pipes that would break a numbered line, and
/// at most a limit of characters.
package enum WebFeedText {
    package static func cleaned(_ text: String, limit: Int) -> String {
        let flat = text
            .components(separatedBy: CharacterSet.whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "|", with: "/")
        return String(flat.prefix(limit)).trimmingCharacters(in: .whitespaces)
    }
}
