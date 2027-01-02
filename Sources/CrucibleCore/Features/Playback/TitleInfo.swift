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
    package static let libraryHeading = String(localized: "Your Library", comment: "Player info heading: where the title is kept and how often the viewer watched it")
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
        /// Under a player's title, its length, scores and synopsis, beside a tab of the people in it: the lines leave all of that out,
        /// and name every genre.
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
        if let detail, let original = detail.originalTitle, original != detail.title {
            add(String(localized: "Original Title", comment: "Player info label for the name a film was made under"), original)
        }
        if let detail, detail.type == "movie", let year = detail.year {
            add(String(localized: "Released", comment: "Player info label for the year a movie was released"), String(year))
        } else if let aired = Formatters.plexDate(detail?.originallyAvailableAt) {
            add(String(localized: "Aired", comment: "Player info label for when an episode first aired"), aired)
        }
        let genres = detail?.genres.prefix(place == .inThePlayer ? 6 : 3).map(unbroken).joined(separator: ", ")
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
        add(String(localized: "Runtime", comment: "Player info label for how long the title runs"), place == .inThePlayer ? nil : durationSecs.flatMap(DetailFormat.runtime))
        add(String(localized: "Rating", comment: "Player info label for the title's own rating"), place == .inThePlayer ? nil : detail.flatMap(scores))
        add(String(localized: "Summary", comment: "Player info label for the synopsis"), place == .inThePlayer ? nil : detail?.plainSynopsis, wraps: true)
        return lines
    }

    /// A genre that a line never breaks inside: "Sci-Fi" would lose its second half to the next one.
    private static func unbroken(_ genre: String) -> String {
        genre.replacingOccurrences(of: "-", with: "\u{2011}")
    }

    /// Where the file says its parts are: how many chapters it has, and when its credits start.
    package static func partLines(_ stream: ResolvedStream) -> [StreamInfoLine] {
        var lines: [StreamInfoLine] = []
        if !stream.chapters.isEmpty {
            lines.append(StreamInfoLine(label: ChapterList.title, value: stream.chapters.count.formatted(.number.locale(Formatters.interfaceLocale))))
        }
        if let credits = stream.segments.last(where: { $0.kind == .credits }) {
            lines.append(StreamInfoLine(label: SkipKind(credits.kind).title, value: Formatters.timestamp(credits.startSecs)))
        }
        return lines
    }

    /// What the viewer's own server and history say about the title: where it is kept, in which of its versions it plays, since when,
    /// how often and when last it was watched, and the stars it was given. Empty until the record arrives.
    package static func libraryLines(detail: PlexMetadata?, serverName: String?, versionIndex: Int) -> [StreamInfoLine] {
        guard let detail else { return [] }
        var lines: [StreamInfoLine] = []
        func add(_ label: String, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            lines.append(StreamInfoLine(label: label, value: value))
        }
        add(String(localized: "Library", comment: "Player info label for the library the title is in"), detail.librarySectionTitle)
        add(String(localized: "Server", comment: "Player info label for the Plex server the title is on"), serverName)
        add(String(localized: "Collections", comment: "Player info label for the collections the title is in"), detail.collectionNames.prefix(3).joined(separator: ", "))
        if let versions = detail.Media?.count, versions > 1 {
            add(String(localized: "Version", comment: "Player info label for which of the title's files plays"), "\(versionIndex + 1) / \(versions)")
        }
        add(String(localized: "Added", comment: "Details row label for when the item was added"), DetailFormat.addedDate(detail.addedAt))
        if let plays = detail.viewCount, plays > 0 {
            add(String(localized: "Last Watched", comment: "Player info label for when the viewer last watched the title"), DetailFormat.addedDate(detail.lastViewedAt))
            add(String(localized: "Plays", comment: "Player info label for how often the viewer watched the title"), plays.formatted(.number.locale(Formatters.interfaceLocale)))
        }
        add(UserRatingCopy.title, detail.visibleRating.map(UserRatingCopy.detail))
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
