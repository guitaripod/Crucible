import CrucibleCore
import CrucibleWeb
import Foundation

/// How web video's facts read on a card and in the player.
enum WebFormatting {
    /// A site's name as people write it; yt-dlp names its YouTube extractor "Youtube".
    static func siteName(_ site: String) -> String {
        switch site {
        case "Youtube", "YoutubeTab", "YoutubeSearch": "YouTube"
        case "Generic": String(localized: "the web", comment: "Where a web video comes from when yt-dlp names no site")
        default: site
        }
    }

    /// "1.2M views", in the app's language.
    static func views(_ count: Int) -> String {
        String(localized: "\(Formatters.compactCount(count)) views", comment: "How often a web video was watched, as in \"1.2M views\"")
    }

    /// "1.2M views · 3 days ago", with whichever of the two the entry has.
    static func facts(_ entry: WebEntry) -> String? {
        var parts: [String] = []
        if entry.isLive {
            parts.append(String(localized: "Live now", comment: "A web video that is being broadcast now"))
        } else if entry.isUpcoming {
            parts.append(upcoming(entry))
        }
        if let count = entry.viewCount, count > 0 { parts.append(views(count)) }
        if let published = entry.published, let age = Formatters.unixRelativeDate(Int(published.timeIntervalSince1970)) { parts.append(age) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "Starts in 6:58" while a scheduled start is ahead; "Upcoming" when the site named no start or it has passed.
    static func upcoming(_ entry: WebEntry, now: Date = .now) -> String {
        guard let startsAt = entry.startsAt, startsAt > now else {
            return String(localized: "Upcoming", comment: "A web video scheduled to premiere or go live later")
        }
        return startsIn(startsAt, now: now)
    }

    /// The countdown to a scheduled start: "Starts in 6:58" within a day, "Starts Dec 15, 8:00 PM" from further off.
    static func startsIn(_ start: Date, now: Date = .now) -> String {
        let remaining = start.timeIntervalSince(now)
        guard remaining < 86_400 else {
            return String(localized: "Starts \(startClock(start, now: now))", comment: "A scheduled web video starting more than a day from now, with its date and time")
        }
        return String(localized: "Starts in \(countdownClock(remaining))", comment: "A scheduled web video's countdown, as in \"Starts in 6:58\"")
    }

    /// A scheduled start on the viewer's clock: the time when it is today, the date and the time when it is not.
    static func startClock(_ start: Date, now: Date = .now) -> String {
        if Calendar.current.isDate(start, inSameDayAs: now) { return LiveGuideMath.slotLabel(start) }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: start)
    }

    /// "6:58", or "1:02:09" from an hour on.
    private static func countdownClock(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds.rounded(.up)), 0)
        let hours = total / 3_600
        let minutes = total % 3_600 / 60
        let remainder = total % 60
        func pad(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
        return hours > 0 ? "\(hours):\(pad(minutes)):\(pad(remainder))" : "\(minutes):\(pad(remainder))"
    }

    /// The channel and the facts on one line, for a card's second line.
    static func byline(_ entry: WebEntry) -> String? {
        let parts = [entry.channel, facts(entry)].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
