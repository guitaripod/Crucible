import Foundation

/// A channel, an airing or a recording as Jellyfin lists it, with what only television has.
struct JellyfinAiring: Decodable, Sendable {
    let id: String
    let name: String?
    let channelId: String?
    let channelName: String?
    let number: String?
    let overview: String?
    let episodeTitle: String?
    let startDate: String?
    let endDate: String?
    let officialRating: String?
    let genres: [String]?
    let indexNumber: Int?
    let parentIndexNumber: Int?
    let imageTags: [String: String]?
    let isMovie: Bool?
    let isSeries: Bool?
    let isLive: Bool?
    let isPremiere: Bool?
}

struct JellyfinAirings: Decodable, Sendable {
    let items: [JellyfinAiring]
}

private struct JellyfinTelevision: Decodable {
    let isEnabled: Bool?
}

private struct JellyfinTimer: Decodable {
    let id: String
    let name: String?
    let channelName: String?
    let seriesTimerId: String?
    let status: String?
    let startDate: String?
    let endDate: String?
    let recordNewOnly: Bool?
    let recordAnyChannel: Bool?
    let recordAnyTime: Bool?
    let programInfo: JellyfinAiring?
}

private struct JellyfinTimers: Decodable {
    let items: [JellyfinTimer]
}

private struct JellyfinOpened: Decodable {
    let mediaSources: [JellyfinMediaSource]?
    let playSessionId: String?
}

/// Television on a Jellyfin server: its channels, their guide, watching one and recording. Jellyfin keeps one guide for all its tuners,
/// so to the app it has one.
extension JellyfinTranslator {
    static let guide = "tv.jellyfin.guide"
    private static let guideGathering: Duration = .milliseconds(20)
    /// Jellyfin decides itself where recordings go; the app needs a number to give back with the order.
    private static let recordingsPlace = 1

    func television(_ parts: [String], _ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        switch (question.method, parts.first, parts.count) {
        case ("GET", "livetv", 2):
            let isOn = await hasTelevision()
            return .container(["size": isOn ? 1 : 0, "Dvr": isOn ? [["key": "1", "uuid": Self.guide, "epgIdentifier": Self.guide]] : []])
        case ("POST", "livetv", 6) where parts[5] == "tune": return try await tune(parts[4])
        case ("GET", Self.guide, 2) where parts[1] == "grid": return try await grid(question.query["channelGridKey"] ?? "", on: question.query["date"] ?? "")
        case ("GET", Self.guide, _): return try await channels()
        default: return .unavailable
        }
    }

    /// Emby says it has television as soon as a tuner is set up, and lists no channel until its owner has Emby Premiere. It is asked
    /// only after the viewer turned its channels on.
    private func hasTelevision() async -> Bool {
        if server.kind == .emby, !LiveTVPreferences.showsEmbyChannels { return false }
        guard (try? await server.ask(JellyfinTelevision.self, "/LiveTv/Info"))?.isEnabled == true else { return false }
        guard server.kind == .emby else { return true }
        return (try? await server.ask(JellyfinAirings.self, "/LiveTv/Channels", ["userId": server.userID, "limit": "1"]))?.items.isEmpty == false
    }

    private func channels() async throws -> JellyfinAnswer {
        let channels = try await server.ask(JellyfinAirings.self, "/LiveTv/Channels", ["userId": server.userID, "addCurrentProgram": "false", "enableUserData": "false"]).items
        return .container(["size": channels.count, "Channel": channels.map { channel -> Fields in
            var fields: Fields = ["id": channel.id, "gridKey": channel.id, "title": channel.name ?? ""]
            fields["vcn"] = channel.number
            fields["thumb"] = Self.picture(of: channel)
            return fields
        }])
    }

    private func grid(_ channel: String, on date: String) async throws -> JellyfinAnswer {
        let airings = try await airings(on: channel, date: date)
        return .container(["size": airings.count, "Metadata": airings.map { Self.airing($0) }])
    }

    /// The guide asks for one channel and one day at a time, several at once. Jellyfin takes many channels in one question, so those
    /// asked together go together.
    private func airings(on channel: String, date: String) async throws -> [JellyfinAiring] {
        let gathering = guideGatherings[date] ?? Task {
            try await Task.sleep(for: Self.guideGathering)
            return try await self.airings(ofGathered: date)
        }
        guideGatherings[date] = gathering
        guideChannels[date, default: []].insert(channel)
        return try await gathering.value[channel] ?? []
    }

    private func airings(ofGathered date: String) async throws -> [String: [JellyfinAiring]] {
        let channels = guideChannels.removeValue(forKey: date) ?? []
        guideGatherings[date] = nil
        let airings = try await server.ask(JellyfinAirings.self, "/LiveTv/Programs", [
            "channelIds": channels.sorted().joined(separator: ","), "userId": server.userID, "minEndDate": date + "T00:00:00Z", "maxStartDate": date + "T23:59:59Z",
            "fields": "Overview,Genres", "enableUserData": "false", "enableTotalRecordCount": "false", "sortBy": "StartDate",
        ]).items
        return Dictionary(grouping: airings) { $0.channelId ?? "" }
    }

    private static func airing(_ airing: JellyfinAiring, on channel: String? = nil) -> Fields {
        let isEpisode = airing.isMovie != true && airing.isSeries == true
        var media: Fields = ["onAir": airing.isLive == true, "premiere": airing.isPremiere == true]
        media["beginsAt"] = JellyfinTime.epoch(airing.startDate)
        media["endsAt"] = JellyfinTime.epoch(airing.endDate)
        media["channelTitle"] = channel ?? airing.channelName
        var fields: Fields = ["guid": airing.id, "ratingKey": airing.id, "type": isEpisode ? "episode" : "movie", "title": airing.name ?? "", "Media": [media]]
        if isEpisode {
            fields["grandparentTitle"] = airing.name
            fields["title"] = airing.episodeTitle ?? airing.name
            fields["hasGenericTitle"] = airing.episodeTitle == nil && airing.indexNumber == nil
            fields["parentIndex"] = airing.parentIndexNumber
            fields["index"] = airing.indexNumber
        }
        fields["summary"] = airing.overview
        fields["contentRating"] = airing.officialRating
        fields["Genre"] = airing.genres?.map { ["tag": $0] }
        fields["thumb"] = picture(of: airing)
        return fields
    }

    private static func picture(of airing: JellyfinAiring) -> String? {
        airing.imageTags?["Primary"].map { "/library/metadata/\(airing.id)/thumb/\($0)" }
    }

    /// Has the server open the channel. What plays it as it comes reads the broadcast itself, which costs the server nothing; otherwise
    /// the server converts it.
    private func tune(_ channel: String) async throws -> JellyfinAnswer {
        let data: Data
        do {
            data = try await server.send("POST", "/Items/\(channel)/PlaybackInfo", body: ["UserId": server.userID, "AutoOpenLiveStream": true])
        } catch JellyfinServer.Failure.status(500) {
            throw JellyfinServer.Failure.status(503)
        }
        let opened = try JSONDecoder().decode(JellyfinOpened.self, from: data)
        guard let source = opened.mediaSources?.first, let id = source.id, let stream = source.liveStreamId else { throw JellyfinServer.Failure.status(503) }
        tunedAs[stream] = opened.playSessionId
        let place = "\(channel)/\(id)/\(stream)"
        var media: Fields = ["uuid": stream]
        if Self.playsAsItComes(source.mediaStreams ?? []) { media["Part"] = [["key": "/livetv/files/\(place)"]] }
        return .container(["size": 1, "Metadata": [["key": "/livetv/sessions/\(place)", "session": stream, "Media": [media]]]])
    }

    private static func playsAsItComes(_ streams: [JellyfinStream]) -> Bool {
        guard !AppPlatform.isLinux else { return true }
        let (videos, sounds) = (streams.filter { $0.type == "Video" }, streams.filter { $0.type == "Audio" })
        return !(videos + sounds).isEmpty && videos.allSatisfy { ["h264", "hevc"].contains($0.codec) && $0.isInterlaced != true }
            && sounds.prefix(1).allSatisfy { ["aac", "ac3", "eac3", "mp3"].contains($0.codec) }
    }

    /// The viewer left the channel, which frees the tuner.
    func leave(liveStream id: String) async throws {
        try? await server.send("DELETE", "/Videos/ActiveEncodings", ["deviceId": server.deviceID, "playSessionId": id])
        var asked = ["liveStreamId": id]
        asked["playSessionId"] = tunedAs.removeValue(forKey: id)
        try await server.send("POST", "/LiveStreams/Close", asked)
    }

    /// Whether a playing session is a channel's rather than a title's conversion.
    static func isLiveStream(_ session: String) -> Bool { session.contains("_") }

    // MARK: Recording

    func recordings(_ parts: [String], _ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        switch (question.method, parts.dropFirst().first, parts.last ?? "") {
        case ("GET", "subscriptions", "template"): return try await choices(for: question.query["guid"] ?? "")
        case ("GET", "subscriptions", "scheduled"): return try await scheduled()
        case ("GET", "subscriptions", _): return try await rules()
        case ("POST", "subscriptions", _): try await record(question)
        case ("DELETE", "subscriptions", let rule): try await server.send("DELETE", "/LiveTv/SeriesTimers/\(rule)")
        case ("DELETE", "grabbers", let recording): try await server.send("DELETE", "/LiveTv/Timers/\(recording)")
        default: return .unavailable
        }
        return .done
    }

    private func choices(for airing: String) async throws -> JellyfinAnswer {
        let program = try await server.ask(JellyfinAiring.self, "/LiveTv/Programs/\(airing)", ["userId": server.userID])
        let isSeries = program.isMovie != true && program.isSeries == true
        let defaults = try await server.ask(JellyfinTimer.self, "/LiveTv/Timers/Defaults", ["programId": airing])
        let once: Fields = ["type": isSeries ? 4 : 1, "title": program.name ?? "", "parameters": "program=\(airing)", "selected": true, "targetLibrarySectionID": Self.recordingsPlace]
        let always: Fields = ["type": 2, "title": program.name ?? "", "parameters": "program=\(airing)", "targetLibrarySectionID": Self.recordingsPlace, "Setting": Self.settings(defaults)]
        return .container(["SubscriptionTemplate": [["MediaSubscription": isSeries ? [once, always] : [once]]]])
    }

    private static func settings(_ timer: JellyfinTimer) -> [Fields] {
        [
            ["id": "RecordNewOnly", "label": LiveTVCopy.newEpisodesOnly, "type": "bool", "value": timer.recordNewOnly == true],
            ["id": "RecordAnyChannel", "label": LiveTVCopy.onAnyChannel, "type": "bool", "value": timer.recordAnyChannel == true],
            ["id": "RecordAnyTime", "label": LiveTVCopy.atAnyTime, "type": "bool", "value": timer.recordAnyTime == true],
        ]
    }

    /// Jellyfin wants its own suggestion for the airing back, with what the viewer changed in it.
    private func record(_ question: JellyfinQuestion) async throws {
        let suggestion = try await server.send("GET", "/LiveTv/Timers/Defaults", ["programId": question.query["program"] ?? ""])
        guard var timer = try JSONSerialization.jsonObject(with: suggestion) as? [String: Any] else { throw JellyfinServer.Failure.status(404) }
        for (name, value) in question.query where name.hasPrefix("prefs[") {
            timer[name.dropFirst(6).dropLast().prefix(1).lowercased() + name.dropFirst(7).dropLast()] = value == "true" || value == "1"
        }
        try await server.send("POST", question.int("type") == 2 ? "/LiveTv/SeriesTimers" : "/LiveTv/Timers", body: timer)
    }

    private func scheduled() async throws -> JellyfinAnswer {
        let timers = try await server.ask(JellyfinTimers.self, "/LiveTv/Timers").items
        let now = Int(Date().timeIntervalSince1970)
        return .container(["size": timers.count, "MediaGrabOperation": timers.compactMap { timer -> Fields? in
            guard timer.status != "Cancelled" else { return nil }
            let airing = timer.programInfo ?? JellyfinAiring(timer: timer)
            var fields: Fields = ["id": timer.id, "status": Self.status(timer.status), "Metadata": Self.airing(airing, on: timer.channelName)]
            fields["mediaSubscriptionID"] = timer.seriesTimerId
            if timer.status == "InProgress", let start = JellyfinTime.epoch(timer.startDate), let end = JellyfinTime.epoch(timer.endDate), end > start {
                fields["percent"] = Double(min(max(now - start, 0), end - start)) * 100 / Double(end - start)
            }
            return fields
        }])
    }

    private static func status(_ jellyfin: String?) -> String {
        switch jellyfin {
        case "New", "ConflictedOk": "scheduled"
        case "InProgress": "inprogress"
        case "Completed": "complete"
        case "Error", "ConflictedNotOk": "error"
        default: "other"
        }
    }

    private func rules() async throws -> JellyfinAnswer {
        let timers = try await server.ask(JellyfinTimers.self, "/LiveTv/SeriesTimers").items
        return .container(["size": timers.count, "MediaSubscription": timers.map { timer -> Fields in
            ["key": timer.id, "type": 2, "title": timer.name ?? "", "Setting": Self.settings(timer)]
        }])
    }
}

private extension JellyfinAiring {
    /// What a timer itself says of the airing, for one whose airing left the guide.
    init(timer: JellyfinTimer) {
        self.init(
            id: timer.id, name: timer.name, channelId: nil, channelName: timer.channelName, number: nil, overview: nil, episodeTitle: nil, startDate: timer.startDate,
            endDate: timer.endDate, officialRating: nil, genres: nil, indexNumber: nil, parentIndexNumber: nil, imageTags: nil, isMovie: nil, isSeries: nil, isLive: nil, isPremiere: nil
        )
    }
}
