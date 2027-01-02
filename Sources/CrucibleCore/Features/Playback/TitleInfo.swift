import Foundation

/// One section of the player's info panel: a heading and the label and value lines under it.
package struct TitleInfoSection: Hashable, Sendable {
    package let name: String
    package let lines: [StreamInfoLine]

    package init(name: String, lines: [StreamInfoLine]) {
        self.name = name
        self.lines = lines
    }
}

/// The player's info panel: what the title is, then how its stream reaches the screen. The content lines come from the
/// server's full record, which a player loads when it starts and may not have when the panel opens; the stream lines are
/// what the resolved stream itself says.
package enum TitleInfo {
    package static let title = String(localized: "Info", comment: "Title of the player's information panel (the title, its stream and its technical details)")
    /// On Apple TV, where the system's player has a tab of its own called Info beside this one.
    package static let tab = String(localized: "Details")

    package static let aboutHeading = String(localized: "About", comment: "Heading of the player's info panel section describing the title")

    package static func sections(
        stream: ResolvedStream,
        route: HomeServerRoute,
        quality: Preferences.Quality,
        audioId: Int?,
        subtitleId: Int?,
        detail: PlexMetadata?,
        durationSecs: Double?
    ) -> [TitleInfoSection] {
        var sections: [TitleInfoSection] = []
        let about = contentLines(detail: detail, durationSecs: durationSecs)
        if !about.isEmpty {
            sections.append(TitleInfoSection(
                name: aboutHeading,
                lines: about
            ))
        }
        sections.append(TitleInfoSection(
            name: StreamInfo.title,
            lines: StreamInfo.lines(stream: stream, route: route, quality: quality, audioId: audioId, subtitleId: subtitleId)
        ))
        return sections
    }

    /// Where the content lines are read.
    package enum Place: Sendable {
        /// The one place that says anything about the title.
        case alone
        /// Under a player's title, beside the synopsis and a tab of the people in it: the lines leave all of that out.
        case inThePlayer
    }

    /// What the server's record says about the title: its show and number, when it came out, what it is made of and who
    /// is in it, how long it runs, what it is rated and what it is about. Empty until the record arrives.
    package static func contentLines(detail: PlexMetadata?, durationSecs: Double?, for place: Place = .alone) -> [StreamInfoLine] {
        var lines: [StreamInfoLine] = []
        func add(_ label: String, _ value: String?, wraps: Bool = false) {
            guard let value, !value.isEmpty else { return }
            lines.append(StreamInfoLine(label: label, value: value, wraps: wraps))
        }
        if place == .alone, let show = detail?.grandparentTitle {
            add(String(localized: "Show", comment: "Player info label for the show an episode belongs to"), show)
        }
        if place == .alone, let code = Formatters.episodeCode(detail?.parentIndex, detail?.index) {
            add(String(localized: "Episode", comment: "Player info label for an episode's season and number"), code)
        }
        if let detail, detail.type == "movie", let year = detail.year {
            add(String(localized: "Released", comment: "Player info label for the year a movie was released"), String(year))
        } else if let aired = Formatters.plexDate(detail?.originallyAvailableAt) {
            add(String(localized: "Aired", comment: "Player info label for when an episode first aired"), aired)
        }
        let genres = detail?.genres.prefix(3).joined(separator: ", ")
        add(String(localized: "Genres", comment: "Player info label for the title's genres"), genres)
        let directors = detail?.directors.prefix(3)
        if let directors, !directors.isEmpty {
            add(directors.count > 1 ? String(localized: "Directors", comment: "Player info label for more than one director")
                                    : String(localized: "Director", comment: "Player info label for a film's or episode's director"),
                directors.joined(separator: ", "))
        }
        let writers = detail?.writers.prefix(3)
        if let writers, !writers.isEmpty {
            add(writers.count > 1 ? String(localized: "Writers") : String(localized: "Writer", comment: "Crew role label for a writer"), writers.joined(separator: ", "))
        }
        let cast = place == .inThePlayer ? nil : detail?.cast.prefix(5).compactMap { person -> String? in
            guard let name = person.tag, !name.isEmpty else { return nil }
            guard let role = person.role, !role.isEmpty else { return name }
            return "\(name) (\(role))"
        }
        add(String(localized: "Cast", comment: "Player info label for the people in the title"), cast?.joined(separator: ", "))
        add(String(localized: "Studio", comment: "Player info label for the studio or maker of the title"), detail?.studio)
        add(String(localized: "Runtime", comment: "Player info label for how long the title runs"), durationSecs.flatMap(DetailFormat.runtime))
        add(String(localized: "Rating", comment: "Player info label for the title's own rating"), detail.flatMap(scores))
        add(String(localized: "Summary", comment: "Player info label for the synopsis"), place == .inThePlayer ? nil : detail?.plainSynopsis, wraps: true)
        return lines
    }

    /// What the title scores where the server says so, "IMDb 8.1 · Rotten Tomatoes 93%". Nil when the viewer keeps scores covered.
    private static func scores(_ detail: PlexMetadata) -> String? {
        let ratings = DetailFormat.ratings(audience: detail.audienceRating, audienceImage: detail.audienceRatingImage,
                                           critic: detail.rating, criticImage: detail.ratingImage)
            .covered(for: detail.coverSubject)
            .filter { !$0.isCovered }
        return ratings.isEmpty ? nil : ratings.map { $0.scoreSource == nil ? $0.text : $0.spoken }.joined(separator: " · ")
    }
}
