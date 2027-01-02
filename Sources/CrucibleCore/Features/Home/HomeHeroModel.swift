import Foundation

/// Platform-neutral display data for the Home hero.
package struct HomeHeroModel: Hashable, Sendable {
    package let id: String
    package let backdropPath: String?
    /// The backdrop for a stage taller than it is wide: the server's own square cut where it has one.
    package let uprightPath: String?
    /// The title's own lettering, which stands in for its name.
    package let logoPath: String?
    package let light: TitleLight?
    /// The eyebrow says something the row the title sits in does not ("New Season").
    package let isNews: Bool
    package let eyebrow: String
    package let title: String
    package let subtitle: String?
    package let metaParts: [String]
    /// The chips under the facts: "4K" for an Ultra HD file, then the content rating.
    package let badges: [String]
    /// The facts on one short line under a logo: the episode, or the year, kind, length and rating of a film.
    package let stageFacts: String
    package let actionTitle: String
    package let trailingText: String?
    package let progress: Double?
    package let spokenLabel: String
    package let accessibilityText: String

    package init(item: PlexMetadata, eyebrow: String, cachedArt: [String: String] = [:], continuing: Bool = false, now: Date = Date()) {
        let position = continuing ? item.continueSecs : item.resumeSecs
        let resuming = position > 0
        id = item.id
        backdropPath = Self.backdropPath(for: item, cachedArt: cachedArt)
        uprightPath = item.artKit?.square ?? backdropPath
        logoPath = item.artKit?.logo
        light = item.artKit?.light
        let news = continuing ? nil : HomeFormat.episodeNews(item, now: now)?.eyebrow
        isNews = news != nil
        self.eyebrow = news ?? eyebrow
        title = HomeFormat.title(for: item)
        subtitle = HomeFormat.heroSubtitle(for: item)
        metaParts = Self.metaParts(for: item, position: position) + [HomeFormat.endsAt(item, position: position, now: now)].compactMap { $0 }
        badges = [Self.isUltraHD(item) ? "4K" : nil, item.contentRating].compactMap { $0 }.filter { !$0.isEmpty }
        stageFacts = Self.stageFacts(for: item, position: position)
        actionTitle = resuming ? String(localized: "Resume", comment: "Button or menu label that resumes playback from the saved position") : String(localized: "Play", comment: "Button or menu label that starts playback")
        trailingText = HomeFormat.remaining(item, position: position)
            ?? HomeFormat.elapsed(item, position: position)
            ?? DetailFormat.runtime(item.durationSecs)
        progress = resuming
            ? (continuing
                ? (item.durationSecs > 0 ? item.continueSecs / item.durationSecs : 0)
                : item.progressFraction)
            : nil
        let episode = item.mediaType == "episode" ? HomeFormat.spokenEpisode(season: item.parentIndex, episode: item.index) : nil
        let timePhrase = Self.timePhrase(for: item, position: position)
        spokenLabel = [
            String(localized: "\(actionTitle) \(title)"),
            episode,
            timePhrase,
        ].compactMap { $0 }.joined(separator: ", ")
        accessibilityText = [self.eyebrow, title, episode, timePhrase, item.plainSynopsis]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: ". ")
    }

    /// Show backdrop for episodes, the item's own backdrop otherwise; the cached snapshot's art
    /// stands in on a cold launch, and the thumb is the last resort.
    package static func backdropPath(for item: PlexMetadata, cachedArt: [String: String]) -> String? {
        if item.mediaType == "episode" {
            return item.grandparentArt ?? item.art ?? cachedArt[item.id] ?? item.visibleThumb
        }
        return item.art ?? cachedArt[item.id] ?? item.thumb ?? item.grandparentThumb
    }

    /// A 4K file by its resolution tag or its frame, so a scope picture (3840×1600) counts too.
    private static func isUltraHD(_ item: PlexMetadata) -> Bool {
        guard let media = item.Media?.first else { return false }
        return media.videoResolution?.lowercased() == "4k" || (media.width ?? 0) >= 3840 || (media.height ?? 0) >= 2160
    }

    /// The facts line of a hero as separate parts, the time left or runtime last: "S2 · E4", the
    /// episode title and "17 min left" for an episode; the year and runtime for a movie.
    private static func metaParts(for item: PlexMetadata, position: Double) -> [String] {
        let year = item.year.map(String.init)
        let time = HomeFormat.remaining(item, position: position) ?? DetailFormat.runtime(item.durationSecs)
        let parts: [String?]
        switch item.mediaType {
        case "episode":
            parts = [HomeFormat.episodeLine(season: item.parentIndex, episode: item.index, tail: nil), item.visibleTitle, time]
        case "season":
            parts = [item.title, year]
        case "show":
            parts = [year]
        default:
            parts = [year, time]
        }
        return parts.compactMap { $0 }.filter { !$0.isEmpty }
    }

    private static func stageFacts(for item: PlexMetadata, position: Double) -> String {
        let year = item.year.map(String.init)
        let length = position > 0 ? nil : DetailFormat.runtime(item.durationSecs)
        let parts: [String?]
        switch item.mediaType {
        case "episode":
            parts = [HomeFormat.episodeLine(season: item.parentIndex, episode: item.index, tail: nil), item.visibleTitle, length]
        case "season":
            parts = [item.title, year]
        case "show":
            parts = [year, item.Genre?.first?.tag, item.contentRating]
        default:
            parts = [year, item.Genre?.first?.tag, length, item.contentRating, isUltraHD(item) ? "4K" : nil]
        }
        return parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private static func timePhrase(for item: PlexMetadata, position: Double) -> String? {
        if let left = HomeFormat.remainingSeconds(item, position: position) { return String(localized: "\(HomeFormat.spoken(left)) left") }
        return item.durationSecs > 0 ? HomeFormat.spoken(item.durationSecs) : nil
    }
}
