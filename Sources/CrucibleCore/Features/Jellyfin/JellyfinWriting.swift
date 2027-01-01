import Foundation

/// Writes what a Jellyfin or Emby server says about a title in the words of a Plex server, which every screen already reads.
enum JellyfinWriting {
    typealias Fields = [String: Any]

    /// The library a listing came from, which a Jellyfin title does not name itself.
    struct Section: Sendable, Equatable {
        let id: String
        let number: Int
        let title: String
        let kind: Kind

        enum Kind: String, Sendable { case movie, show }
    }

    static func kind(of item: JellyfinItem) -> String {
        switch item.type {
        case "Movie": "movie"
        case "Series": "show"
        case "Season": "season"
        case "Episode": "episode"
        case "BoxSet": "collection"
        case "Playlist": "playlist"
        case "Video", "MusicVideo": item.extraType == nil ? "movie" : "clip"
        default: "clip"
        }
    }

    /// The name a title goes by. One of a library of home videos says so, since its picture is a frame of its file (`hasFrameArtwork`).
    private static func guid(_ item: JellyfinItem, kind: String, of server: ServerKind) -> String {
        "\(server.rawValue)://\(kind == "movie" && item.type != "Movie" ? "video" : kind)/\(item.id)"
    }

    static func key(_ id: String) -> String { "/library/metadata/\(id)" }

    private static func address(_ id: String, kind: String) -> String {
        switch kind {
        case "show", "season": key(id) + "/children"
        case "collection": "/library/collections/\(id)/children"
        case "playlist": "/playlists/\(id)/items"
        default: key(id)
        }
    }

    /// A playlist or a collection, which is as watched as what is in it and not itself.
    private static func gathering(_ item: JellyfinItem, kind: String) -> Fields {
        var out: Fields = ["smart": false]
        let size = item.childCount ?? item.recursiveItemCount
        if kind == "playlist" {
            out["playlistType"] = "video"
            out["leafCount"] = size
            out["composite"] = item.imageTags?["Primary"].map { "\(key(item.id))/thumb/\($0)" }
        } else {
            out["childCount"] = size
        }
        return out
    }

    static func item(_ item: JellyfinItem, in section: Section? = nil, of server: ServerKind = .jellyfin) -> Fields {
        let kind = kind(of: item)
        var out: Fields = [
            "ratingKey": item.id, "type": kind, "title": item.name ?? "", "guid": guid(item, kind: kind, of: server),
            "key": address(item.id, kind: kind),
        ]
        func set(_ name: String, _ value: Any?) {
            if let value { out[name] = value }
        }
        set("titleSort", item.sortName)
        set("originalTitle", item.originalTitle)
        set("summary", item.overview)
        set("tagline", item.taglines?.first)
        set("contentRating", item.officialRating)
        set("studio", item.studios?.first?.name)
        set("year", item.productionYear)
        set("duration", JellyfinTime.milliseconds(item.runTimeTicks))
        set("originallyAvailableAt", JellyfinTime.day(item.premiereDate))
        set("addedAt", JellyfinTime.epoch(item.dateCreated))
        set("index", item.indexNumber)
        set("lastIndex", item.indexNumberEnd)
        set("parentIndex", item.parentIndexNumber)
        set("playlistItemID", item.playlistItemId.map(JellyfinNumber.of))
        set("Genre", item.genres.map { $0.map { ["id": JellyfinNumber.word($0), "tag": $0] } })
        set("Guid", sites(item))
        out.merge(ratings(item)) { $1 }
        out.merge(pictures(item)) { $1 }
        out.merge(family(item, kind: kind)) { $1 }
        out.merge(kind == "playlist" || kind == "collection" ? gathering(item, kind: kind) : watched(item, kind: kind)) { $1 }
        if let sources = item.mediaSources, !sources.isEmpty { out["Media"] = sources.map { media($0, of: item, on: server) } }
        if let section {
            out["librarySectionID"] = section.number
            out["librarySectionTitle"] = section.title
        }
        return out
    }

    /// The sites that know the title, by their numbers for it.
    private static func sites(_ item: JellyfinItem) -> [Fields]? {
        let guids = JellyfinSites(item.providerIds).guids.filter { ["imdb", "tmdb", "tvdb"].contains($0.prefix(4)) }
        return guids.isEmpty ? nil : guids.map { ["id": $0] }
    }

    private static func ratings(_ item: JellyfinItem) -> Fields {
        var out: Fields = [:]
        if let critics = item.criticRating {
            out["rating"] = critics / 10
            out["ratingImage"] = critics >= 60 ? "rottentomatoes://image.rating.ripe" : "rottentomatoes://image.rating.rotten"
        }
        if let community = item.communityRating {
            out["audienceRating"] = community
            out["audienceRatingImage"] = "themoviedb://image.rating"
        }
        if let own = item.userData?.rating, own > 0 { out["userRating"] = own }
        return out
    }

    /// Jellyfin has no picture of its own for an episode's show on the episode, only the tags of it.
    private static func pictures(_ item: JellyfinItem) -> Fields {
        var out: Fields = [:]
        if let tag = item.imageTags?["Primary"] { out["thumb"] = "\(key(item.id))/thumb/\(tag)" }
        if let tag = item.backdropImageTags?.first {
            out["art"] = "\(key(item.id))/art/\(tag)"
        } else if let parent = item.parentBackdropItemId, let tag = item.parentBackdropImageTags?.first {
            out["art"] = "\(key(parent))/art/\(tag)"
        }
        let logo = item.imageTags?["Logo"].map { "\(key(item.id))/clearLogo/\($0)" }
            ?? item.parentLogoItemId.flatMap { parent in item.parentLogoImageTag.map { "\(key(parent))/clearLogo/\($0)" } }
        if let logo { out["Image"] = [["type": "clearLogo", "url": logo, "alt": item.seriesName ?? item.name ?? ""]] }
        return out
    }

    private static func family(_ item: JellyfinItem, kind: String) -> Fields {
        guard let series = item.seriesId, kind == "episode" || kind == "season" else { return [:] }
        let poster = item.seriesPrimaryImageTag.map { "\(key(series))/thumb/\($0)" }
        var out: Fields = [:]
        let prefix = kind == "episode" ? "grandparent" : "parent"
        out[prefix + "RatingKey"] = series
        out[prefix + "Key"] = key(series)
        out[prefix + "Title"] = item.seriesName
        out[prefix + "Thumb"] = poster
        if kind == "episode" {
            out["grandparentArt"] = item.parentBackdropItemId.flatMap { parent in item.parentBackdropImageTags?.first.map { "\(key(parent))/art/\($0)" } }
            out["parentRatingKey"] = item.seasonId
            out["parentTitle"] = item.seasonName
            out["parentThumb"] = item.seasonId.map { "\(key($0))/thumb" }
        }
        return out
    }

    /// Jellyfin counts a start as a play; Plex counts only what was finished.
    private static func watched(_ item: JellyfinItem, kind: String) -> Fields {
        var out: Fields = [:]
        if let seasons = item.childCount, kind != "episode" { out["childCount"] = seasons }
        guard let data = item.userData else { return out }
        if data.played == true { out["viewCount"] = max(1, data.playCount ?? 1) }
        if let offset = JellyfinTime.milliseconds(data.playbackPositionTicks), offset > 0 { out["viewOffset"] = offset }
        if let last = JellyfinTime.epoch(data.lastPlayedDate) { out["lastViewedAt"] = last }
        if kind == "show" || kind == "season" {
            let episodes = (kind == "season" ? item.recursiveItemCount ?? item.childCount : item.recursiveItemCount) ?? 0
            out["leafCount"] = episodes
            out["viewedLeafCount"] = data.played == true ? episodes : max(0, episodes - (data.unplayedItemCount ?? episodes))
            if kind == "season" { out["childCount"] = nil }
        }
        return out
    }

    /// Someone who made or played in titles, as Plex's catalogue describes a person. Jellyfin keeps their birth as the premiere, their
    /// death as the end and their birthplace as where they were made.
    static func person(_ person: JellyfinItem) -> Fields {
        var out: Fields = ["title": person.name ?? "", "tagKey": person.id]
        if let life = person.overview, !life.isEmpty { out["summary"] = life }
        if let born = person.premiereDate { out["bornAt"] = String(born.prefix(10)) }
        if let died = person.endDate { out["diedAt"] = String(died.prefix(10)) }
        if let place = person.productionLocations?.first, !place.isEmpty { out["birthPlace"] = place }
        if let face = person.imageTags?["Primary"] { out["thumb"] = "\(key(person.id))/thumb/\(face)" }
        let sites = JellyfinSites(person.providerIds)
        let pages = [("imdb", "https://www.imdb.com/name/"), ("tmdb", "https://www.themoviedb.org/person/")]
        out["External"] = pages.compactMap { kind, page in sites[kind].map { ["type": kind, "url": page + $0] } }
        return out
    }

    /// Where a title's file is, in a listing that says no more of it.
    static func file(_ item: JellyfinItem) -> Fields {
        guard let path = item.path else { return [:] }
        return ["Media": [["id": 0, "Part": [["id": 0, "key": "", "file": path]]]]]
    }

    /// What a title's own page adds: who made it and its chapters.
    static func details(_ item: JellyfinItem) -> Fields {
        var out: Fields = [:]
        let people = item.people ?? []
        func person(_ person: JellyfinPerson, _ filter: String) -> Fields {
            var fields: Fields = ["tag": person.name ?? ""]
            if let id = person.id {
                fields["id"] = JellyfinNumber.of(id)
                fields["tagKey"] = id
                fields["filter"] = "\(filter)=\(id)"
                if let tag = person.primaryImageTag { fields["thumb"] = "\(key(id))/thumb/\(tag)" }
            }
            if let role = person.role, !role.isEmpty { fields["role"] = role }
            return fields
        }
        func crew(_ type: String, _ filter: String) -> [Fields]? {
            let found = people.filter { $0.type == type }.map { person($0, filter) }
            return found.isEmpty ? nil : found
        }
        let cast = people.filter { $0.type == "Actor" || $0.type == "GuestStar" }.map { person($0, "actor") }
        if !cast.isEmpty { out["Role"] = cast }
        out["Director"] = crew("Director", "director")
        out["Writer"] = crew("Writer", "writer")
        out["Label"] = (item.tags ?? item.tagItems?.compactMap(\.name))?.map { ["tag": $0] }
        let chapters = JellyfinWriting.chapters(of: item)
        if !chapters.isEmpty {
            let starts = chapters.map { JellyfinTime.milliseconds($0.startPositionTicks) ?? 0 }
            let end = JellyfinTime.milliseconds(item.runTimeTicks) ?? starts.last ?? 0
            out["Chapter"] = chapters.enumerated().map { place, chapter -> Fields in
                var fields: Fields = ["index": place + 1, "tag": chapter.name ?? "", "startTimeOffset": starts[place],
                                      "endTimeOffset": place + 1 < starts.count ? starts[place + 1] : end]
                fields["thumb"] = chapter.imageTag.map { "\(key(item.id))/chapter/\($0)/\(chapter.number)" }
                return fields
            }
        }
        return out
    }

    /// The chapters the file has. Emby makes some up for a file without any, one every five minutes, which say nothing about the title
    /// and would only cut its timeline to pieces.
    private static func chapters(of item: JellyfinItem) -> [(name: String?, startPositionTicks: Int64?, imageTag: String?, number: Int)] {
        let all = (item.chapters ?? []).enumerated().filter { $0.element.markerType ?? "Chapter" == "Chapter" }
            .map { (name: $0.element.name, startPositionTicks: $0.element.startPositionTicks, imageTag: $0.element.imageTag, number: $0.offset) }
        let isMadeUp = all.count > 1 && item.chapters?.first?.markerType != nil
            && all.enumerated().allSatisfy { $0.element.startPositionTicks == Int64($0.offset) * madeUpChapter }
        return isMadeUp ? [] : all
    }

    private static let madeUpChapter: Int64 = 5 * 60 * 10_000_000

    static func markers(_ segments: JellyfinSegments, duration: Int?) -> [Fields] {
        segments.items.compactMap { segment in
            guard let start = JellyfinTime.milliseconds(segment.startTicks), let end = JellyfinTime.milliseconds(segment.endTicks) else { return nil }
            switch segment.type {
            case "Intro": return ["type": "intro", "startTimeOffset": start, "endTimeOffset": end]
            case "Outro":
                let isLast = duration.map { end >= $0 - 5000 } ?? false
                return ["type": "credits", "startTimeOffset": start, "endTimeOffset": end, "final": isLast]
            case "Commercial": return ["type": "commercial", "startTimeOffset": start, "endTimeOffset": end]
            default: return nil
            }
        }
    }

    static func hub(_ identifier: String, _ title: String, kind: String, _ items: [Fields]) -> Fields {
        ["hubIdentifier": identifier, "title": title, "type": kind, "size": items.count, "more": false, "promoted": true, "Metadata": items]
    }
}

/// A Jellyfin file and its tracks in Plex's words.
extension JellyfinWriting {
    static func media(_ source: JellyfinMediaSource, of item: JellyfinItem, on server: ServerKind = .jellyfin) -> Fields {
        let id = source.id ?? item.id
        let streams = source.mediaStreams ?? []
        let video = streams.first { $0.type == "Video" }
        let audio = streams.first { $0.index == source.defaultAudioStreamIndex } ?? streams.first { $0.type == "Audio" }
        let container = containerName(source)
        let duration = JellyfinTime.milliseconds(source.runTimeTicks ?? item.runTimeTicks)
        var part: Fields = [
            "id": JellyfinNumber.of(id), "key": "/library/parts/\(item.id)/\(id)/file.\(container)", "container": container,
            "Stream": streams.compactMap { track($0, source: source, sourceID: id, itemID: item.id) },
        ]
        part["file"] = source.path
        part["size"] = source.size
        part["duration"] = duration
        part["Stills"] = stills(item.trickplay?[id], of: "\(item.id)/\(id)")
        if server == .emby {
            part["indexes"] = "sd"
            part["indexKey"] = "/library/stills/\(source.itemId ?? item.id)/index"
        }
        var out: Fields = ["id": JellyfinNumber.of(id), "container": container, "Part": [part]]
        out["duration"] = duration
        out["bitrate"] = source.bitrate.map { $0 / 1000 }
        out["videoCodec"] = video?.codec?.lowercased()
        out["audioCodec"] = audio.flatMap { audioCodec($0.codec) }
        out["audioChannels"] = audio?.channels
        out["width"] = video?.width
        out["height"] = video?.height
        out["videoResolution"] = resolution(width: video?.width, height: video?.height)
        out["videoProfile"] = video?.profile?.lowercased()
        return out
    }

    /// The smallest stills that fill a preview, or the largest there are.
    private static func stills(_ made: [String: JellyfinStills]?, of version: String) -> Fields? {
        guard let made = made?.values.sorted(by: { $0.width < $1.width }), let stills = made.first(where: { $0.width >= previewWidth }) ?? made.last else { return nil }
        return [
            "key": "/library/stills/\(version)/\(stills.width)", "width": stills.width, "height": stills.height, "columns": stills.tileWidth,
            "rows": stills.tileHeight, "count": stills.thumbnailCount, "interval": stills.interval,
        ]
    }

    private static let previewWidth = 320

    /// Jellyfin names an MP4 by every name its reader knows it by.
    static func containerName(_ source: JellyfinMediaSource) -> String {
        let names = (source.container ?? "").lowercased().split(separator: ",").map(String.init)
        if names.contains("mp4") { return "mp4" }
        return names.first ?? source.path?.split(separator: ".").last.map { $0.lowercased() } ?? "mkv"
    }

    static func resolution(width: Int?, height: Int?) -> String? {
        guard let width, let height else { return nil }
        switch (width, height) {
        case (3000..., _), (_, 1700...): return "4k"
        case (1900..., _), (_, 1000...): return "1080"
        case (1200..., _), (_, 700...): return "720"
        case (_, 560...): return "576"
        case (_, 400...): return "480"
        default: return "sd"
        }
    }

    private static func audioCodec(_ codec: String?) -> String? {
        switch codec?.lowercased() {
        case "dts": "dca"
        case let codec: codec
        }
    }

    private static func subtitleCodec(_ codec: String?) -> String? {
        switch codec?.lowercased() {
        case "subrip": "srt"
        case "pgssub": "hdmv_pgs_subtitle"
        case "dvdsub": "dvd_subtitle"
        case "dvbsub": "dvb_subtitle"
        case let codec: codec
        }
    }

    private static func track(_ stream: JellyfinStream, source: JellyfinMediaSource, sourceID: String, itemID: String) -> Fields? {
        let number = JellyfinNumber.track(stream.index, of: sourceID)
        var out: Fields = ["id": number, "index": stream.index, "default": stream.isDefault ?? false, "forced": stream.isForced ?? false]
        out["displayTitle"] = JellyfinTrackName.of(stream)
        out["title"] = stream.title
        out["bitrate"] = stream.bitRate.map { $0 / 1000 }
        out["languageCode"] = JellyfinTrackName.code(stream)
        out["language"] = JellyfinTrackName.language(stream)
        out["languageTag"] = JellyfinTrackName.tag(stream)
        switch stream.type {
        case "Video":
            out["streamType"] = 1
            out["codec"] = stream.codec?.lowercased()
            out["selected"] = true
            out["bitDepth"] = stream.bitDepth
            out["frameRate"] = stream.realFrameRate
            out["scanType"] = stream.isInterlaced.map { $0 ? "interlaced" : "progressive" }
            out.merge(brightness(stream)) { $1 }
        case "Audio":
            out["streamType"] = 2
            out["codec"] = audioCodec(stream.codec)
            out["channels"] = stream.channels
            out["selected"] = stream.index == source.defaultAudioStreamIndex
        case "Subtitle":
            out["streamType"] = 3
            out["codec"] = subtitleCodec(stream.codec)
            out["selected"] = stream.index == source.defaultSubtitleStreamIndex
            if stream.isExternal == true, stream.isTextSubtitleStream == true {
                let isStyled = ["ass", "ssa"].contains(stream.codec?.lowercased() ?? "")
                out["format"] = isStyled ? "ass" : "srt"
                out["key"] = JellyfinFiles.subtitle(stream.index, of: itemID, version: sourceID, isStyled: isStyled)
            }
        default: return nil
        }
        return out
    }

    private static func brightness(_ stream: JellyfinStream) -> Fields {
        let range = stream.videoRangeType ?? ""
        var out: Fields = [:]
        if range.contains("HDR10") || range == "DOVI" { out["colorTrc"] = "smpte2084" }
        if range.contains("HLG") { out["colorTrc"] = "arib-std-b67" }
        if range.hasPrefix("DOVI") {
            out["DOVIPresent"] = true
            out["DOVIProfile"] = stream.dvProfile
            out["DOVIBLCompatID"] = stream.dvBlSignalCompatibilityId
        }
        if range.contains("HDR10Plus") || stream.hdr10PlusPresentFlag == true { out["HDR10PlusPresent"] = true }
        return out
    }
}
