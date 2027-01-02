import Foundation

/// Turns the sorts and filters Crucible asks a Plex library for into Jellyfin's.
enum JellyfinWords {
    /// What a listing of titles needs beside the basics Jellyfin always sends.
    static let listing = "SortName,OriginalTitle,Overview,Genres,Studios,Taglines,DateCreated,ChildCount,RecursiveItemCount,MediaSources,ProviderIds"
    /// A listing read whole for what it can be filtered and ordered by, where a file's tracks would be most of the answer.
    static let catalogue = "SortName,Genres,Studios,DateCreated,ChildCount,RecursiveItemCount,People"
    /// What tells whether two titles are the same one.
    static let belongings = "ProviderIds,OriginalTitle,Path"
    static let page = listing + ",People,Chapters,RemoteTrailers"

    static func type(ofPlex number: Int?, in kind: JellyfinWriting.Section.Kind) -> String {
        switch number {
        case 1: films
        case 2: "Series"
        case 3: "Season"
        case 4: "Episode"
        default: kind == .movie ? films : "Series"
        }
    }

    /// The kinds of title behind several of Plex's numbers ("2,3,4"), those a library of its kind can hold.
    static func types(ofPlex numbers: [String], in kind: JellyfinWriting.Section.Kind) -> String {
        guard numbers.count > 1 else { return type(ofPlex: numbers.first.flatMap { Int($0) }, in: kind) }
        return kind == .movie ? films : numbers.compactMap { Int($0) }.filter { $0 > 1 }.map { type(ofPlex: $0, in: kind) }.joined(separator: ",")
    }

    private static let films = "Movie,Video,MusicVideo"

    static func sort(_ plex: String?) -> [String: String] {
        guard let plex, !plex.isEmpty else { return ["sortBy": "SortName", "sortOrder": "Ascending"] }
        var fields: [String] = []
        var orders: [String] = []
        for part in plex.split(separator: ",") {
            let halves = part.split(separator: ":")
            let isDescending = halves.count > 1 && halves[1].hasPrefix("desc")
            guard let name = halves.first, let field = field(String(name)) else { continue }
            fields.append(field)
            orders.append(isDescending ? "Descending" : "Ascending")
        }
        guard !fields.isEmpty else { return sort(nil) }
        if !fields.contains("SortName"), !fields.contains("Random") {
            fields.append("SortName")
            orders.append("Ascending")
        }
        return ["sortBy": fields.joined(separator: ","), "sortOrder": orders.joined(separator: ",")]
    }

    private static func field(_ plex: String) -> String? {
        switch plex.split(separator: ".").last.map(String.init) ?? plex {
        case "titleSort", "title": "SortName"
        case "addedAt": plex.hasPrefix("episode.") ? "DateLastContentAdded" : "DateCreated"
        case "originallyAvailableAt": "PremiereDate"
        case "lastViewedAt", "viewedAt": "DatePlayed"
        case "viewCount": "PlayCount"
        case "rating": "CriticRating"
        case "audienceRating", "userRating": "CommunityRating"
        case "duration": "Runtime"
        case "year": "ProductionYear"
        case "contentRating": "OfficialRating"
        case "random": "Random"
        default: nil
        }
    }

    /// The filters a listing was asked with. `word` gives the word behind a number Crucible knows a genre by.
    static func filters(_ question: JellyfinQuestion, genre word: (String) -> String) -> [String: String] {
        var out: [String: String] = [:]
        var flags: [String] = []
        for (name, value) in question.query {
            switch name {
            case "genre": out["genres"] = value.split(separator: ",").map { word(String($0)) }.joined(separator: "|")
            case "actor", "director", "writer":
                out["personIds"] = value
                out["personTypes"] = name.capitalized
            case "year": out["years"] = value
            case "decade": out["years"] = decades(value)
            case "contentRating": out["officialRatings"] = value.split(separator: ",").joined(separator: "|")
            case "studio": out["studios"] = value
            case "label": out["tags"] = value
            case "unwatched" where value == "1": flags.append("IsUnplayed")
            case "inProgress" where value == "1": flags.append("IsResumable")
            case "resolution": out.merge(resolution(value)) { $1 }
            case "title": out["searchTerm"] = value
            case "id": out["ids"] = value
            default: break
            }
        }
        if !flags.isEmpty { out["filters"] = flags.joined(separator: ",") }
        return out
    }

    private static func decades(_ value: String) -> String {
        value.split(separator: ",").compactMap { Int($0.prefix(4)) }.flatMap { Array($0..<$0 + 10) }.map(String.init).joined(separator: ",")
    }

    private static func resolution(_ value: String) -> [String: String] {
        switch value.lowercased() {
        case "4k": ["is4K": "true"]
        case "1080": ["minWidth": "1900", "maxWidth": "2999"]
        case "720": ["minWidth": "1200", "maxWidth": "1899"]
        default: ["maxWidth": "1199"]
        }
    }

    /// The titles named by a Plex `server://…/library/metadata/1,2` address.
    static func titles(inAddress address: String?) -> [String] {
        guard let last = address?.components(separatedBy: "/library/metadata/").last, last != address else { return [] }
        return last.split(separator: "/").first.map { $0.split(separator: ",").map(String.init) } ?? []
    }
}

/// The pictures and files Crucible names by a Plex path, as addresses on the Jellyfin server.
package enum JellyfinFiles {
    /// The picture at `path` (`/library/metadata/<id>/<thumb|art|clearLogo>/<tag>`, or a chapter's at `…/chapter/<tag>/<number>`), no
    /// larger than it will be shown.
    package static func picture(_ path: String, width: Int?, height: Int?) -> String? {
        let parts = path.split(separator: "?").first.map { $0.split(separator: "/").map(String.init) } ?? []
        guard parts.count >= 4, parts[0] == "library" else { return nil }
        let id: String
        let kind: String
        switch (parts[1], parts[3]) {
        case ("metadata", "thumb"): (id, kind) = (parts[2], "Primary")
        case ("metadata", "art"): (id, kind) = (parts[2], "Backdrop/0")
        case ("metadata", "clearLogo"): (id, kind) = (parts[2], "Logo")
        case ("metadata", "chapter") where parts.count == 6: (id, kind) = (parts[2], "Chapter/\(parts[5])")
        default: return nil
        }
        var query: [String] = []
        if parts.count > 4 { query.append("tag=\(parts[4])") }
        let isLogo = kind == "Logo"
        if let width { query.append("\(isLogo ? "maxWidth" : "fillWidth")=\(width)") }
        if let height { query.append("\(isLogo ? "maxHeight" : "fillHeight")=\(height)") }
        query.append("quality=90")
        return "/Items/\(id)/Images/\(kind)?" + query.joined(separator: "&")
    }

    /// The file of a part (`/library/parts/<title>/<version>/<name>.<container>`) or one of its subtitles
    /// (`/library/streams/<title>/<version>/<track>`, with `.ass` where it is styled) as it lies on the server, or a broadcast as it comes in
    /// (`/livetv/files/<channel>/<source>/<stream>`), or a sheet of a version's stills (`/library/stills/<title>/<version>/<width>/<sheet>`),
    /// or all of them in one file, as Emby has them (`/library/stills/<version>/index`).
    static func file(_ key: String) -> String? {
        let parts = key.split(separator: "?").first.map { $0.split(separator: "/").map(String.init) } ?? []
        if parts.count == 4, parts[1] == "stills", parts[3] == "index" { return "/Videos/\(parts[2])/index.bif?width=320" }
        guard parts.count >= 5, parts[0] == "library" || parts[0] == "livetv" else { return nil }
        switch parts[1] {
        case "stills" where parts.count == 6: return "/Videos/\(parts[2])/Trickplay/\(parts[4])/\(parts[5]).jpg?mediaSourceId=\(parts[3])"
        case _ where parts.count != 5: return nil
        case "files": return "/Videos/\(parts[2])/stream.ts?static=true&mediaSourceId=\(parts[3])&liveStreamId=\(parts[4])"
        case "parts": return "/Videos/\(parts[2])/stream.\(parts[4].split(separator: ".").last ?? "mkv")?static=true&mediaSourceId=\(parts[3])"
        case "streams":
            let track = parts[4].split(separator: ".")
            return "/Videos/\(parts[2])/\(parts[3])/Subtitles/\(track[0])/Stream.\(track.count == 2 ? track[1] : "srt")?copyTimestamps=true"
        default: return nil
        }
    }

    private static let toBeCut = ["audioCodec": "aac", "maxAudioChannels": "2", "transcodingMaxAudioChannels": "2", "breakOnNonKeyFrames": "false"]

    /// The key of a subtitle, track `index` of a version of a title.
    static func subtitle(_ index: Int, of title: String, version: String, isStyled: Bool) -> String {
        "/library/streams/\(title)/\(version)/\(index)" + (isStyled ? styled : "")
    }

    /// What ends the key of a subtitle that keeps its look.
    static let styled = ".ass"

    /// The key of `subtitle`, a track of the file at `part`.
    static func key(of subtitle: PlexStream, in part: String) -> String? {
        let parts = part.split(separator: "/").map(String.init)
        guard parts.count == 5, parts[1] == "parts", let index = subtitle.id.flatMap(JellyfinNumber.trackIndex) else { return nil }
        return self.subtitle(index, of: parts[2], version: parts[3], isStyled: subtitle.isStyled)
    }

    /// The version of its title that the file at `key` is.
    private static func version(of key: String) -> String? {
        let parts = key.split(separator: "/").map(String.init)
        return parts.count == 5 && parts[1] == "parts" ? parts[3] : nil
    }

    /// The kinds of H.264 and HEVC a device of Apple's decodes. Left to itself the server passes on what calls itself H.264, and the ten bits
    /// of many an anime leave the picture black.
    private static let decoded = ["h264": ["high", "main", "baseline", "constrainedbaseline"], "hevc": ["main", "main10"]]

    /// Whether the server passes on the picture of `media` as it is to a device of Apple's.
    static func passesOn(_ media: PlexMedia) -> Bool {
        guard let kinds = media.videoCodec.flatMap({ decoded[$0.lowercased()] }) else { return false }
        return media.videoProfile.map { kinds.contains($0.lowercased().replacingOccurrences(of: " ", with: "")) } ?? true
    }

    /// The converted stream of a title. Its playlist runs the title's whole length whatever the start, unless it is to begin there, which
    /// only Jellyfin can do.
    static func stream(_ order: StreamOrder, from server: ServerKind = .jellyfin) -> String {
        let parts = order.path.split(separator: "/").map(String.init)
        let isLive = parts.count == 5 && parts[0] == "livetv"
        let id = (isLive ? parts[2] : parts.last) ?? ""
        var fields = [
            "mediaSourceId": isLive ? parts[3] : order.file.flatMap(version) ?? id, "deviceId": order.device.identifier, "playSessionId": order.session, "videoCodec": "h264,hevc", "audioCodec": "aac,ac3,eac3",
            "segmentContainer": "mp4", "minSegments": "1", "breakOnNonKeyFrames": "true", "transcodingMaxAudioChannels": "6",
        ]
        if isLive {
            fields["liveStreamId"] = parts[4]
            fields["deInterlace"] = "true"
        }
        if let kilobits = order.maxBitrate { fields["videoBitRate"] = String(kilobits * 1000) }
        fields["audioStreamIndex"] = order.audioStream.flatMap(JellyfinNumber.trackIndex).map(String.init)
        if order.subtitles != SubtitleDelivery.none.transcodeParameter, let subtitle = order.subtitleStream.flatMap(JellyfinNumber.trackIndex) {
            fields["subtitleStreamIndex"] = String(subtitle)
            fields["subtitleMethod"] = order.subtitles == "burn" ? "Encode" : "Hls"
            if order.subtitles != "burn", server == .emby { fields.merge(["manifestSubtitles": "vtt", "subtitleStreamIndexes": String(subtitle)]) { $1 } }
        }
        if order.reader != .everyKind { fields.merge(decoded.map { ("\($0)-profile", $1.joined(separator: ",")) }) { $1 } }
        if order.reader != .cutter, server == .emby { fields["segmentContainer"] = "ts" }
        if order.reader == .player, server == .emby {
            fields["videoCodec"] = "h264"
            if !isLive { fields["allowVideoStreamCopy"] = "false" }
        }
        if order.reader == .cutter { fields.merge(toBeCut) { $1 } }
        let begin = order.beginsAtStart && server == .jellyfin ? order.start.map { Int(StreamPosition.transcodeStart($0)) } ?? 0 : 0
        if begin > 0 { fields["startTimeTicks"] = String(JellyfinTime.ticks(milliseconds: begin * 1000)) }
        return "/Videos/\(id)/\(begin > 0 ? "live" : "master").m3u8?" + fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "&")
    }
}
