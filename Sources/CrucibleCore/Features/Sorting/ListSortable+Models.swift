import Foundation

extension PlexMetadata: ListSortable {
    package func sortValue(_ field: ListSortField) -> ListSortValue? {
        switch field {
        case .standard, .forYou, .channel, .popularity, .latestEpisode: return nil
        case .title: return .name(titleSort) ?? .name(shownTitle)
        case .show: return .name(grandparentTitle ?? parentTitle) ?? (mediaType == "show" ? .name(titleSort ?? title) : nil)
        case .episode: return episodePlace
        case .year: return .count(year ?? originallyAvailableAt.flatMap { Int($0.prefix(4)) })
        case .releaseDate, .airDate: return .name(originallyAvailableAt) ?? year.map { .text(String($0)) }
        case .dateAdded: return .count(addedAt)
        case .lastWatched: return .count(viewedAt ?? lastViewedAt)
        case .rating: return rating.map(ListSortValue.number)
        case .audienceRating: return audienceRating.map(ListSortValue.number)
        case .userRating: return userRating.flatMap { $0 > 0 ? .number($0) : nil }
        case .progress: return watchedShare.map(ListSortValue.number)
        case .plays: return viewCount.flatMap { $0 > 0 ? .count($0) : nil }
        case .duration: return duration.flatMap { $0 > 0 ? .count($0) : nil }
        case .itemCount: return mediaType == "playlist" ? .count(leafCount) : .count(childCount)
        case .unwatched: return mediaType == "show" || mediaType == "season" ? .count(leafCount.map { max(0, $0 - (viewedLeafCount ?? 0)) }) : nil
        case .size: return fileBytes.map { .number(Double($0)) }
        case .resolution: return .count(Media?.compactMap(\.height).max())
        case .bitrate: return .count(Media?.compactMap(\.bitrate).max())
        case .contentRating: return .count(AgeRating.age(contentRating))
        }
    }

    private var episodePlace: ListSortValue? {
        guard mediaType == "episode", let index else { return nil }
        return .count((parentIndex ?? 0) * 100_000 + index)
    }

    /// How much of a started title has been watched: of a film or an episode its length, of a show its episodes.
    /// How much of it is watched: the share of a show's episodes, or the place in anything else.
    var watchedShare: Double? {
        if let leafCount, leafCount > 0, let viewedLeafCount, viewedLeafCount > 0 { return Double(viewedLeafCount) / Double(leafCount) }
        guard let viewOffset, viewOffset > 0, let duration, duration > 0 else { return nil }
        return min(1, Double(viewOffset) / Double(duration))
    }

    private var fileBytes: Int64? {
        let sizes = (Media ?? []).flatMap { $0.Part ?? [] }.compactMap(\.size)
        return sizes.isEmpty ? nil : sizes.reduce(0, +)
    }
}

/// The age a certificate is for, so titles sort by it instead of by its letters: "PG" and "fi/K-7" both come before "R".
package enum AgeRating {
    private static let ages: [String: Int] = [
        "G": 0, "TV-Y": 0, "TV-G": 0, "U": 0, "S": 0, "TV-Y7": 7, "TV-Y7-FV": 7, "PG": 8, "TV-PG": 10, "PG-13": 13, "TV-14": 14,
        "M": 15, "MA15+": 15, "R": 17, "TV-MA": 17, "NC-17": 18, "R18": 18, "X": 18,
    ]

    package static func age(_ certificate: String?) -> Int? {
        guard let certificate, !certificate.isEmpty else { return nil }
        let name = certificate.split(separator: "/").last.map { $0.uppercased() } ?? ""
        if let age = ages[name] { return age }
        let digits = name.drop { !$0.isNumber }.prefix { $0.isNumber }
        return Int(digits).flatMap { (0...21).contains($0) ? $0 : nil }
    }
}

extension LibraryFolderListing {
    /// The folder with its titles in the chosen order. Sub-folders stay first and turn round only with a sort by title.
    package func sorted(by sort: ListSort) -> LibraryFolderListing {
        let folders = sort.field == .title || sort.field == .standard ? sort.sorted(folders) : folders
        return LibraryFolderListing(folders: folders, media: sort.sorted(media))
    }
}

extension LibraryFolderListing.Folder: ListSortable {
    package func sortValue(_ field: ListSortField) -> ListSortValue? { field == .title ? .name(title) : nil }
}

extension RatingAsk: ListSortable {
    package func sortValue(_ field: ListSortField) -> ListSortValue? {
        switch field {
        case .title: return .name(title)
        case .lastWatched: return .date(finishedAt)
        default: return nil
        }
    }
}

extension DiscoveryItem: ListSortable {
    package func sortValue(_ field: ListSortField) -> ListSortValue? {
        switch field {
        case .title: return .name(title)
        case .year: return .count(year)
        case .releaseDate: return .date(released ?? firstAired)
        case .rating: return rating.map(ListSortValue.number)
        case .popularity: return .count(votes)
        case .duration: return .count(runtime)
        case .contentRating: return .count(AgeRating.age(certification))
        default: return nil
        }
    }
}

extension PersonCreditCard: ListSortable {
    package func sortValue(_ field: ListSortField) -> ListSortValue? {
        switch field {
        case .title: return .name(title)
        case .year: return .count(year)
        case .releaseDate: return .name(credit.released) ?? year.map { .text(String($0)) }
        default: return local?.sortValue(field)
        }
    }
}

extension LiveChannel: ListSortable {
    package func sortValue(_ field: ListSortField) -> ListSortValue? {
        switch field {
        case .title: return .name(title)
        case .channel: return .name(number)
        default: return nil
        }
    }
}

extension ScheduledRecording: ListSortable {
    package func sortValue(_ field: ListSortField) -> ListSortValue? {
        switch field {
        case .title: return .name(title)
        case .airDate: return .date(start)
        default: return nil
        }
    }
}

extension RecordingRule: ListSortable {
    package func sortValue(_ field: ListSortField) -> ListSortValue? { field == .title ? .name(title) : nil }
}

extension SeerrRequestEntry: ListSortable {
    package func sortValue(_ field: ListSortField) -> ListSortValue? {
        switch field {
        case .title: return .name(title)
        case .year: return .count(year)
        case .dateAdded: return .date(request.created)
        default: return nil
        }
    }
}

extension IncompatibleTitles.Mark: ListSortable {
    package func sortValue(_ field: ListSortField) -> ListSortValue? {
        switch field {
        case .title: return .name(title)
        case .dateAdded: return .date(markedAt)
        default: return nil
        }
    }
}

extension TitleRulesStore.Entry: ListSortable {
    package func sortValue(_ field: ListSortField) -> ListSortValue? { field == .title ? .name(rules.name) : nil }
}
