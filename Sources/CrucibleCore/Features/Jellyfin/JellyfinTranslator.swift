import Foundation

/// Answers what Crucible asks of a Plex server from a Jellyfin or an Emby server, so every screen, rule and cache works on all three.
///
/// A question comes in Plex's words (`JellyfinQuestion`), goes to Jellyfin as one or a few requests at once, and its answer is
/// written back in Plex's words (`JellyfinWriting`). Pictures, subtitles and video never pass through here: the answer names where on
/// the Jellyfin server they are. What Jellyfin has no word for is `unavailable`, which the screens treat as a server without it. Emby is
/// asked in Jellyfin's words too (`EmbyDialect`), and only where it keeps something in another shape is it treated apart here.
package actor JellyfinTranslator {
    typealias Fields = JellyfinWriting.Fields
    typealias Section = JellyfinWriting.Section

    private static let sectionsLifetime: TimeInterval = 60
    private static let memoryLimit = 20_000
    private static let hubSize = 20

    let server: JellyfinServer
    private var sections: (read: Date, list: [Section])?
    private var words: [Int: String] = [:]
    private var sectionOfTitle: [String: Section] = [:]
    private var seriesOfSeason: [String: String] = [:]
    private var playing: [String: String] = [:]
    /// By the number of the title, which is its file's too unless the title has several.
    private var chosenTracks: [Int: (audio: Int?, subtitle: Int?)] = [:]
    private var fileOfPart: [Int: (item: String, file: String)] = [:]
    /// The matches last offered for a title, by what they are called.
    var offered: [String: JellyfinMatch] = [:]
    /// The channels whose guide is about to be asked for, by day, and who asks.
    var guideChannels: [String: Set<String>] = [:]
    var guideGatherings: [String: Task<[String: [JellyfinAiring]], any Error>] = [:]
    /// The server's own name for the playing of each channel that is open, which Emby wants back when it is left.
    var tunedAs: [String: String] = [:]
    private let stars: KeptStars?

    package init(server: JellyfinServer) {
        self.server = server
        stars = server.kind == .emby ? KeptStars(server: server) : nil
    }

    package func answer(_ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        let parts = question.parts
        switch parts.first {
        case nil, "identity": return try await identity()
        case "library": return try await library(Array(parts.dropFirst()), question)
        case "hubs": return try await hubs(Array(parts.dropFirst()), question)
        case "playlists": return try await playlists(Array(parts.dropFirst()), question)
        case ":": return try await note(parts.last ?? "", question)
        case "status": return try await status(parts, question)
        case "photo": return picture(question)
        case "video": return try await video(parts, question)
        case "livetv", Self.guide: return try await television(parts, question)
        case "media": return try await recordings(parts, question)
        case "quickConnect" where question.method == "POST":
            _ = try await server.send("POST", "/QuickConnect/Authorize", ["code": question.query["code"] ?? "", "userId": server.userID])
            return .done
        case "together": return try await together(parts.last ?? "", question)
        case "actions": return try await act(parts.last ?? "", on: question.query["ratingKey"] ?? "")
        default: return .unavailable
        }
    }

    private func identity() async throws -> JellyfinAnswer {
        let info = try await server.ask(JellyfinSystem.self, "/System/Info/Public")
        return .container(["size": 0, "machineIdentifier": info.id ?? "", "version": info.version ?? "", "friendlyName": info.serverName ?? server.kind.name, "platform": server.kind.name])
    }

    // MARK: Libraries

    private func allSections() async throws -> [Section] {
        if let sections, Date().timeIntervalSince(sections.read) < Self.sectionsLifetime { return sections.list }
        let views = try await server.ask(JellyfinPage.self, "/UserViews", ["userId": server.userID]).items
        let list = views.compactMap { view -> Section? in
            let kind: Section.Kind
            switch view.collectionType {
            case "movies", "homevideos", "musicvideos", nil: kind = .movie
            case "tvshows": kind = .show
            default: return nil
            }
            return Section(id: view.id, number: JellyfinNumber.of(view.id), title: view.name ?? "", kind: kind)
        }
        sections = (Date(), list)
        return list
    }

    private func section(_ number: String) async throws -> Section? {
        try await allSections().first { String($0.number) == number }
    }

    private func library(_ parts: [String], _ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        switch (parts.first, parts.count) {
        case ("sections", 1):
            let list = try await allSections().map { section -> Fields in
                ["key": String(section.number), "type": section.kind.rawValue, "title": section.title,
                 "agent": section.kind == .movie ? "tv.plex.agents.movie" : "tv.plex.agents.series"]
            }
            return .container(["size": list.count, "Directory": list])
        case ("sections", 3) where parts[1] == "watchlist": return try await favorites(question)
        case ("sections", 2...):
            guard let section = try await section(parts[1]) else { return .unavailable }
            return try await self.section(section, parts.count > 2 ? parts[2] : nil, question)
        case ("metadata", 2) where question.method == "DELETE":
            try await delete(parts[1])
            return .done
        case ("metadata", 4) where parts[2] == "media" && question.method == "DELETE":
            guard let file = Int(parts[3]).flatMap({ fileOfPart[$0] }) else { return .unavailable }
            try await delete(version: file.file)
            return .done
        case ("metadata", 2): return try await titles(parts[1].split(separator: ",").map(String.init), question)
        case ("metadata", 3...) where parts[2] == "children": return try await children(of: parts[1], question)
        case ("metadata", 3...) where parts[2] == "allLeaves": return try await leaves(of: parts[1])
        case ("metadata", 3) where parts[2] == "subtitles": return try await subtitles(for: parts[1], question)
        case ("metadata", 3): return try await manage(parts[1], parts[2], question)
        case ("metadata", 4...):
            return JellyfinFiles.picture(question.path, width: nil, height: nil).map(JellyfinAnswer.file) ?? .unavailable
        case ("collections", 1) where question.method == "POST": return try await collection(question)
        case ("collections", 3) where question.method == "PUT":
            try await server.send("POST", "/Collections/\(parts[1])/Items", ["ids": JellyfinWords.titles(inAddress: question.query["uri"]).joined(separator: ",")])
            return .done
        case ("collections", 3...): return try await listing(["parentId": parts[1]], question, sort: [:])
        case ("people", 2): return try await person(parts[1])
        case ("onDeck", 1): return container(try await onDeck(size: question.int("X-Plex-Container-Size") ?? Self.hubSize))
        case ("recentlyAdded", 1): return try await recentlyAdded(question)
        case ("parts", 2) where question.method == "PUT":
            guard let number = Int(parts[1]) else { return .unavailable }
            chosenTracks[fileOfPart[number].map { JellyfinNumber.of($0.item) } ?? number] = (question.int("audioStreamID").flatMap(JellyfinNumber.trackIndex), question.int("subtitleStreamID").flatMap(JellyfinNumber.trackIndex))
            return .done
        case ("parts", 4), ("streams", 4): return JellyfinFiles.file(question.path).map(JellyfinAnswer.file) ?? .unavailable
        default: return .unavailable
        }
    }

    private func collection(_ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        struct Made: Decodable { let id: String }
        let name = question.query["title"] ?? ""
        let made = try JSONDecoder().decode(Made.self, from: try await server.send("POST", "/Collections", [
            "name": name, "ids": JellyfinWords.titles(inAddress: question.query["uri"]).joined(separator: ","),
        ]))
        return container([["ratingKey": made.id, "type": "collection", "title": name]])
    }

    private func section(_ section: Section, _ what: String?, _ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        switch what {
        case nil:
            return .container(["size": 1, "Directory": [["key": String(section.number), "type": section.kind.rawValue, "title": section.title]]])
        case "all": return question.method == "GET" ? try await sectionListing(section, question) : try await edit(question)
        case "genre", "decade", "contentRating", "resolution", "label":
            return try await facet(what ?? "", of: section)
        case "firstCharacter": return try await letters(of: section)
        case "collections":
            return try await listing(["includeItemTypes": "BoxSet", "recursive": "true"], question, sort: JellyfinWords.sort(nil), section: section)
        case "folder":
            return try await folder(question.query["parent"] ?? section.id, in: section)
        case "refresh":
            try await refresh(section.id, thoroughly: question.flag("force"))
            return .done
        default: return .unavailable
        }
    }

    /// What lies in a folder of a library: folders to go on into, which Plex lists as a place and not as a title, and titles.
    private func folder(_ id: String, in section: Section) async throws -> JellyfinAnswer {
        let items = try await server.ask(JellyfinPage.self, "/Items", [
            "userId": server.userID, "parentId": id, "fields": JellyfinWords.listing, "sortBy": "IsFolder,SortName", "sortOrder": "Descending,Ascending",
        ]).items
        let (folders, titles) = (items.filter(\.isPlace), items.filter { !$0.isPlace })
        return container(folders.map { ["key": "/library/sections/\(section.number)/folder?parent=\($0.id)", "title": $0.name ?? ""] } + written(titles, in: section), in: section)
    }

    private func sectionListing(_ section: Section, _ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        if let show = question.query["show.id"] { return try await leaves(of: show, fields: question.flag("includeGuids") ? JellyfinWords.belongings : JellyfinWords.listing) }
        var asked = JellyfinWords.filters(question) { [words] in Int($0).flatMap { words[$0] } ?? $0 }
        if question.query["genre"] != nil, asked["genres"] == question.query["genre"] {
            _ = try await facet("genre", of: section)
            asked = JellyfinWords.filters(question) { [words] in Int($0).flatMap { words[$0] } ?? $0 }
        }
        if asked["ids"] == nil {
            asked["parentId"] = section.id
            asked["recursive"] = "true"
            asked["includeItemTypes"] = JellyfinWords.types(ofPlex: question.list("type"), in: section.kind)
        }
        let sort = asked["searchTerm"] == nil && asked["ids"] == nil ? JellyfinWords.sort(question.query["sort"]) : [:]
        let isCatalogue = question.query["excludeElements"]?.contains("Media") == true
        let short = question.flag("includeGuids") ? JellyfinWords.belongings : JellyfinWords.catalogue
        return try await listing(asked, question, sort: sort, section: section, fields: isCatalogue ? short : JellyfinWords.listing)
    }

    private typealias Extras = @Sendable (JellyfinItem) -> Fields

    /// What a short listing says beside what every listing does.
    private static let extras: [String: Extras] = [JellyfinWords.catalogue: JellyfinWriting.details, JellyfinWords.belongings: JellyfinWriting.file]

    /// A page of titles in the order and the piece asked for.
    private func listing(
        _ asked: [String: String], _ question: JellyfinQuestion, sort: [String: String], section: Section? = nil, fields: String = JellyfinWords.listing,
        adding extras: Extras? = nil
    ) async throws -> JellyfinAnswer {
        let start = question.int("X-Plex-Container-Start") ?? 0
        var query = asked.merging(sort) { $1 }
        query["userId"] = server.userID
        query["fields"] = fields
        query["startIndex"] = String(start)
        query["limit"] = question.int("X-Plex-Container-Size").map(String.init)
        query["imageTypeLimit"] = "1"
        let page = try await server.ask(JellyfinPage.self, "/Items", query)
        return container(page.items, in: section, offset: start, total: page.totalRecordCount, adding: extras ?? Self.extras[fields])
    }

    private func container(_ items: [JellyfinItem], in section: Section? = nil, offset: Int = 0, total: Int? = nil, adding extras: Extras? = nil) -> JellyfinAnswer {
        container(written(items, in: section, adding: extras), in: section, offset: offset, total: total)
    }

    private func container(_ items: [Fields], in section: Section? = nil, offset: Int = 0, total: Int? = nil) -> JellyfinAnswer {
        var fields: Fields = ["size": items.count, "totalSize": total ?? items.count, "offset": offset, "Metadata": items]
        if let section {
            fields["librarySectionID"] = section.number
            fields["librarySectionTitle"] = section.title
            fields["title1"] = section.title
            fields["viewGroup"] = section.kind.rawValue
        }
        return .container(fields)
    }

    private func written(_ items: [JellyfinItem], in section: Section? = nil, adding extras: Extras? = nil) -> [Fields] {
        items.map { item in
            remember(item, in: section)
            let fields = write(item, in: section ?? sectionOfTitle[item.id] ?? item.seriesId.flatMap { sectionOfTitle[$0] })
            return extras.map { fields.merging($0(item)) { $1 } } ?? fields
        }
    }

    private func write(_ item: JellyfinItem, in section: Section? = nil) -> Fields {
        var fields = JellyfinWriting.item(item, in: section, of: server.kind)
        if let given = stars?[item.id] { fields["userRating"] = Double(given) }
        return fields
    }

    /// Keeps what a later question names only by number or by half: a genre's word, a file's title, a season's show and a title's library.
    private func remember(_ item: JellyfinItem, in section: Section?) {
        if words.count > Self.memoryLimit { words.removeAll() }
        if sectionOfTitle.count > Self.memoryLimit { sectionOfTitle.removeAll() }
        if fileOfPart.count > Self.memoryLimit { fileOfPart.removeAll() }
        if seriesOfSeason.count > Self.memoryLimit { seriesOfSeason.removeAll() }
        for genre in item.genres ?? [] { words[JellyfinNumber.word(genre)] = genre }
        if let section {
            sectionOfTitle[item.id] = section
            if let series = item.seriesId { sectionOfTitle[series] = section }
        }
        if let season = item.seasonId, let series = item.seriesId { seriesOfSeason[season] = series }
        if item.type == "Season", let series = item.seriesId { seriesOfSeason[item.id] = series }
        for source in item.mediaSources ?? [] {
            fileOfPart[JellyfinNumber.of(source.id ?? item.id)] = (item.id, source.itemId ?? source.id ?? item.id)
        }
    }

    private func facet(_ name: String, of section: Section) async throws -> JellyfinAnswer {
        let type = JellyfinWords.types(ofPlex: name == "label" ? ["1", "2", "3", "4"] : [], in: section.kind)
        let facets = name == "resolution" ? JellyfinFacets() : try await server.facets(name, of: section.id, types: type)
        let entries: [(key: String, title: String)]
        switch name {
        case "genre":
            entries = (facets.genres ?? []).sorted().map { genre in
                words[JellyfinNumber.word(genre)] = genre
                return (String(JellyfinNumber.word(genre)), genre)
            }
        case "decade":
            entries = Set((facets.years ?? []).filter { $0 > 1800 }.map { $0 / 10 * 10 }).sorted(by: >).map { (String($0), "\($0)s") }
        case "contentRating": entries = (facets.officialRatings ?? []).filter { !$0.isEmpty }.sorted().map { ($0, $0) }
        case "label": entries = (facets.tags ?? []).sorted().map { ($0, $0) }
        default: entries = [("4k", "4K"), ("1080", "1080p"), ("720", "720p"), ("sd", "SD")]
        }
        return .container(["size": entries.count, "title1": section.title, "Directory": entries.map { ["key": $0.key, "title": $0.title, "type": name] }])
    }

    /// How many titles stand under each letter. Jellyfin counts the titles before a letter without listing them, so a letter's own are
    /// the difference to the next one's.
    private func letters(of section: Section) async throws -> JellyfinAnswer {
        let alphabet = (65...90).compactMap { UnicodeScalar($0).map(String.init) }
        let asked = ["userId": server.userID, "parentId": section.id, "recursive": "true", "limit": "0",
                     "includeItemTypes": JellyfinWords.type(ofPlex: nil, in: section.kind)]
        let server = server
        let before = try await withThrowingTaskGroup(of: (Int, Int).self) { group in
            for (place, letter) in alphabet.enumerated() {
                group.addTask { (place, try await server.ask(JellyfinPage.self, "/Items", asked.merging(["nameLessThan": letter]) { $1 }).totalRecordCount ?? 0) }
            }
            group.addTask { (alphabet.count, try await server.ask(JellyfinPage.self, "/Items", asked).totalRecordCount ?? 0) }
            return try await group.reduce(into: [Int: Int]()) { $0[$1.0] = $1.1 }
        }
        var counts: [(String, Int)] = [("#", before[0] ?? 0)]
        for (place, letter) in alphabet.enumerated() { counts.append((letter, (before[place + 1] ?? 0) - (before[place] ?? 0))) }
        let directories = counts.filter { $0.1 > 0 }.map { ["key": $0.0, "title": $0.0, "size": $0.1] as Fields }
        return .container(["size": directories.count, "title1": section.title, "Directory": directories])
    }

    // MARK: Titles

    private func titles(_ ids: [String], _ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        guard ids.count == 1, let id = ids.first else {
            return try await listing(["ids": ids.joined(separator: ",")], question, sort: [:], fields: question.flag("includeGuids") ? JellyfinWords.belongings : JellyfinWords.listing)
        }
        let server = server
        let user = ["userId": server.userID]
        async let itemRead = server.ask(JellyfinItem.self, "/Items/\(id)", user)
        async let segmentsRead = question.flag("includeMarkers") && server.kind == .jellyfin ? try? server.ask(JellyfinSegments.self, "/MediaSegments/\(id)") : nil
        async let similarRead = question.flag("includeRelated")
            ? try? server.ask(JellyfinPage.self, "/Items/\(id)/Similar", user.merging(["limit": "10", "fields": JellyfinWords.listing]) { $1 }) : nil
        async let extrasRead = question.flag("includeExtras") ? try? server.ask([JellyfinItem].self, "/Items/\(id)/SpecialFeatures", user) : nil
        async let trailersRead = question.flag("includeExtras") ? try? server.ask([JellyfinItem].self, "/Items/\(id)/LocalTrailers", user) : nil
        let item = try await itemRead
        let section = try await home(of: item)
        remember(item, in: section)
        var fields = write(item, in: section).merging(JellyfinWriting.details(item)) { $1 }
        let segments = await segmentsRead ?? (question.flag("includeMarkers") ? JellyfinSegments(chapters: item.chapters ?? [], end: item.runTimeTicks) : nil)
        if let segments, !segments.items.isEmpty {
            fields["Marker"] = JellyfinWriting.markers(segments, duration: JellyfinTime.milliseconds(item.runTimeTicks))
        }
        if let similar = await similarRead?.items, !similar.isEmpty {
            fields["Related"] = ["Hub": [JellyfinWriting.hub("\(JellyfinWriting.kind(of: item)).similar", "More Like This", kind: JellyfinWriting.kind(of: item), written(similar))]]
        }
        let extras = (await trailersRead ?? []) + (await extrasRead ?? [])
        if !extras.isEmpty {
            fields["Extras"] = ["size": extras.count, "Metadata": extras.map { extra in
                write(extra).merging(["type": "clip", "subtype": Self.subtype(extra.extraType)]) { $1 }
            }]
        }
        applyChoice(of: id, to: &fields)
        return container([fields], in: section)
    }

    private static func subtype(_ extra: String?) -> String {
        switch extra {
        case "Trailer": "trailer"
        case "BehindTheScenes": "behindTheScenes"
        case "DeletedScene": "deletedScene"
        case "Interview": "interview"
        case "Scene": "scene"
        case "Short": "short"
        default: "featurette"
        }
    }

    /// The tracks picked for this title here; Jellyfin keeps no choice of its own for a file.
    private func applyChoice(of id: String, to fields: inout Fields) {
        guard let choice = chosenTracks[JellyfinNumber.of(id)], var media = fields["Media"] as? [Fields] else { return }
        for place in media.indices {
            guard var parts = media[place]["Part"] as? [Fields], var part = parts.first, var streams = part["Stream"] as? [Fields] else { continue }
            for index in streams.indices {
                let track = streams[index]["index"] as? Int
                switch streams[index]["streamType"] as? Int {
                case 2: if let audio = choice.audio { streams[index]["selected"] = track == audio }
                case 3: streams[index]["selected"] = track == choice.subtitle
                default: break
                }
            }
            part["Stream"] = streams
            parts[0] = part
            media[place]["Part"] = parts
        }
        fields["Media"] = media
    }

    private func person(_ id: String) async throws -> JellyfinAnswer {
        container([JellyfinWriting.person(try await server.ask(JellyfinItem.self, "/Items/\(id)", ["userId": server.userID]))])
    }

    /// The library a title is in: known from a listing, the only one of its kind, or asked of the server by what the title lies under.
    private func home(of item: JellyfinItem) async throws -> Section? {
        if let known = sectionOfTitle[item.id] ?? item.seriesId.flatMap({ sectionOfTitle[$0] }) { return known }
        let list = try await allSections()
        let ofKind = list.filter { $0.kind == (["Series", "Season", "Episode"].contains(item.type) ? .show : .movie) }
        if ofKind.count == 1 { return ofKind[0] }
        let above = try? await server.ask([JellyfinItem].self, "/Items/\(item.id)/Ancestors", ["userId": server.userID])
        return above.flatMap { above in list.first { section in above.contains { $0.id == section.id } } }
    }

    private func children(of id: String, _ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        let asked = ["userId": server.userID, "fields": JellyfinWords.listing]
        if let series = seriesOfSeason[id] {
            return container(try await server.ask(JellyfinPage.self, "/Shows/\(series)/Episodes", asked.merging(["seasonId": id]) { $1 }).items)
        }
        if let seasons = try? await server.ask(JellyfinPage.self, "/Shows/\(id)/Seasons", asked), !seasons.items.isEmpty {
            return container(seasons.items)
        }
        let item = try await server.ask(JellyfinItem.self, "/Items/\(id)", ["userId": server.userID])
        guard item.type == "Season", let series = item.seriesId else {
            return try await listing(["parentId": id], question, sort: JellyfinWords.sort(nil))
        }
        return container(try await server.ask(JellyfinPage.self, "/Shows/\(series)/Episodes", asked.merging(["seasonId": id]) { $1 }).items)
    }

    private func leaves(of show: String, fields: String = JellyfinWords.listing) async throws -> JellyfinAnswer {
        let asked = ["userId": server.userID, "fields": fields]
        if let series = seriesOfSeason[show] {
            return container(try await server.ask(JellyfinPage.self, "/Shows/\(series)/Episodes", asked.merging(["seasonId": show]) { $1 }).items, adding: Self.extras[fields])
        }
        return container(try await server.ask(JellyfinPage.self, "/Shows/\(show)/Episodes", asked).items, adding: Self.extras[fields])
    }

    // MARK: Home

    private func hubs(_ parts: [String], _ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        let found: [Fields]
        switch (parts.first, parts.count) {
        case (nil, 0): found = try await homeHubs(size: question.int("count") ?? Self.hubSize)
        case ("sections", 2):
            guard let section = try await section(parts[1]) else { return .unavailable }
            found = try await hubs(of: section)
        case ("search", 1): found = try await search(question.query["query"] ?? "")
        default: return .unavailable
        }
        return .container(["size": found.count, "Hub": found.filter { ($0["size"] as? Int ?? 0) > 0 }])
    }

    private func homeHubs(size: Int) async throws -> [Fields] {
        let sections = try await allSections()
        async let newRead = latest(in: sections, size: size)
        let deck = try await onDeck(size: size)
        let new = try await newRead
        return [JellyfinWriting.hub("home.continue", "Continue Watching", kind: "mixed", deck)] + sections.map { section in
            let kind = section.kind.rawValue
            return JellyfinWriting.hub("home.\(kind).recentlyadded.\(section.number)", section.title, kind: kind, written(new[section.id] ?? [], in: section))
        }
    }

    private func hubs(of section: Section) async throws -> [Fields] {
        async let newRead = latest(in: [section], size: Self.hubSize)
        let going = try await server.ask(JellyfinPage.self, "/UserItems/Resume", [
            "userId": server.userID, "parentId": section.id, "fields": JellyfinWords.listing, "limit": String(Self.hubSize), "mediaTypes": "Video",
        ]).items
        let new = try await newRead
        let kind = section.kind.rawValue
        return [
            JellyfinWriting.hub("\(kind).inprogress.\(section.number)", "Continue Watching", kind: kind, written(going, in: section)),
            JellyfinWriting.hub("\(kind).recentlyadded.\(section.number)", "Recently Added", kind: kind, written(new[section.id] ?? [], in: section)),
        ]
    }

    /// What came last to each of `sections`, all asked at once.
    private nonisolated func latest(in sections: [Section], size: Int) async throws -> [String: [JellyfinItem]] {
        let server = server
        return try await withThrowingTaskGroup(of: (String, [JellyfinItem]).self) { group in
            for section in sections {
                group.addTask {
                    (section.id, try await server.ask([JellyfinItem].self, "/Items/Latest", [
                        "userId": server.userID, "parentId": section.id, "fields": JellyfinWords.listing, "limit": String(size), "groupItems": "true",
                    ]))
                }
            }
            return try await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
    }

    /// What to go on with: titles left halfway and the next episode of every show begun, the last watched first. Each library is asked on
    /// its own, since Jellyfin's answer does not say which one a title is in. Emby gives the next episodes together with the rest.
    private func onDeck(size: Int) async throws -> [Fields] {
        let server = server
        let asked = ["userId": server.userID, "fields": JellyfinWords.listing, "limit": String(size)]
        let sections = try await allSections()
        let found = try await withThrowingTaskGroup(of: (Section, [JellyfinItem]).self) { group in
            for section in sections {
                let here = asked.merging(["parentId": section.id]) { $1 }
                group.addTask { (section, try await server.ask(JellyfinPage.self, "/UserItems/Resume", here.merging(["mediaTypes": "Video"]) { $1 }).items) }
                guard section.kind == .show, server.kind == .jellyfin else { continue }
                group.addTask { (section, try await server.ask(JellyfinPage.self, "/Shows/NextUp", here.merging(["enableResumable": "false"]) { $1 }).items) }
            }
            return try await group.reduce(into: [(Section, [JellyfinItem], isNext: Bool)]()) { found, here in
                found += [(here.0, here.1.filter(\.isBegun), false), (here.0, here.1.filter { !$0.isBegun }, true)]
            }
        }
        let halfway = Set(found.filter { !$0.isNext }.flatMap { $0.1 }.compactMap(\.seriesId))
        let begun = try await lastWatched(found.filter(\.isNext).flatMap { $0.1 }.compactMap(\.seriesId).filter { !halfway.contains($0) })
        return found.flatMap { section, items, isNext in
            written(items.filter { !isNext || !halfway.contains($0.seriesId ?? "") }, in: section)
        }
        .map { fields -> Fields in
            guard fields["lastViewedAt"] == nil, let show = fields["grandparentRatingKey"] as? String, let last = begun[show] else { return fields }
            return fields.merging(["lastViewedAt": last]) { $1 }
        }
        .sorted { ($0["lastViewedAt"] as? Int ?? 0) > ($1["lastViewedAt"] as? Int ?? 0) }
        .prefix(size)
        .map { $0 }
    }

    /// When each show was last watched, for an episode not begun yet to take its place by.
    private func lastWatched(_ shows: [String]) async throws -> [String: Int] {
        guard !shows.isEmpty else { return [:] }
        let server = server
        return try await withThrowingTaskGroup(of: (String, Int?).self) { group in
            for show in Set(shows) {
                group.addTask {
                    let page = try await server.ask(JellyfinPage.self, "/Items", [
                        "userId": server.userID, "parentId": show, "recursive": "true", "includeItemTypes": "Episode", "filters": "IsPlayed",
                        "sortBy": "DatePlayed", "sortOrder": "Descending", "limit": "1", "enableImages": "false",
                    ])
                    return (show, JellyfinTime.epoch(page.items.first?.userData?.lastPlayedDate))
                }
            }
            return try await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
    }

    private func recentlyAdded(_ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        try await listing(["recursive": "true", "includeItemTypes": "Movie,Season"], question, sort: JellyfinWords.sort("addedAt:desc"))
    }

    private func search(_ text: String) async throws -> [Fields] {
        let server = server
        let asked = ["userId": server.userID, "searchTerm": text, "recursive": "true", "limit": "20", "fields": JellyfinWords.listing]
        async let movies = server.ask(JellyfinPage.self, "/Items", asked.merging(["includeItemTypes": "Movie,Video"]) { $1 })
        async let shows = server.ask(JellyfinPage.self, "/Items", asked.merging(["includeItemTypes": "Series"]) { $1 })
        async let episodes = server.ask(JellyfinPage.self, "/Items", asked.merging(["includeItemTypes": "Episode"]) { $1 })
        return [
            JellyfinWriting.hub("movie", "Movies", kind: "movie", written(try await movies.items)),
            JellyfinWriting.hub("show", "Shows", kind: "show", written(try await shows.items)),
            JellyfinWriting.hub("episode", "Episodes", kind: "episode", written(try await episodes.items)),
        ]
    }

    // MARK: Playlists

    private func playlists(_ parts: [String], _ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        switch (question.method, parts.count) {
        case ("GET", 0):
            let told = try? await descriptions()
            return try await listing(["includeItemTypes": "Playlist", "recursive": "true"], question, sort: JellyfinWords.sort(nil)) { playlist in
                told?[playlist.id].map { ["summary": $0] } ?? [:]
            }
        case ("POST", 0):
            struct Made: Decodable { let id: String }
            let made = try JSONDecoder().decode(Made.self, from: try await server.send("POST", "/Playlists", body: [
                "Name": question.query["title"] ?? "", "Ids": JellyfinWords.titles(inAddress: question.query["uri"]), "UserId": server.userID, "MediaType": "Video", "IsPublic": false,
            ]))
            return try await titles([made.id], question)
        case ("DELETE", 1):
            try await server.send("DELETE", "/Items/\(parts[0])")
            try? await describe(parts[0], as: nil)
            return .done
        case ("PUT", 1):
            try await describe(parts[0], as: question.query["summary"] ?? "")
            return .done
        case ("GET", 2): return container(try await entries(of: parts[0]))
        case ("PUT", 2):
            try await server.send("POST", "/Playlists/\(parts[0])/Items", ["ids": JellyfinWords.titles(inAddress: question.query["uri"]).joined(separator: ","), "userId": server.userID])
            return .done
        case ("DELETE", 3):
            guard let entry = try await entry(parts[2], of: parts[0]) else { return .unavailable }
            try await server.send("DELETE", "/Playlists/\(parts[0])/Items", ["entryIds": entry])
            return .done
        case ("PUT", 4):
            let list = try await entries(of: parts[0]).compactMap(\.playlistItemId)
            guard let entry = list.first(where: { String(JellyfinNumber.of($0)) == parts[2] }) else { return .unavailable }
            let others = list.filter { $0 != entry }
            let place = question.query["after"].flatMap { after in others.firstIndex { String(JellyfinNumber.of($0)) == after } }.map { $0 + 1 } ?? 0
            try await server.send("POST", "/Playlists/\(parts[0])/Items/\(entry)/Move/\(place)")
            return .done
        default: return .unavailable
        }
    }

    private func entries(of playlist: String) async throws -> [JellyfinItem] {
        try await server.ask(JellyfinPage.self, "/Playlists/\(playlist)/Items", ["userId": server.userID, "fields": JellyfinWords.listing]).items
    }

    private func entry(_ number: String, of playlist: String) async throws -> String? {
        try await entries(of: playlist).compactMap(\.playlistItemId).first { String(JellyfinNumber.of($0)) == number }
    }

    // MARK: Watching

    private func note(_ what: String, _ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        let user = ["userId": server.userID]
        let key = (question.query["key"] ?? question.query["ratingKey"] ?? "").split(separator: "/").last.map(String.init) ?? ""
        switch what {
        case "scrobble": try await server.send("POST", "/UserPlayedItems/\(key)", user)
        case "unscrobble": try await server.send("DELETE", "/UserPlayedItems/\(key)", user)
        case "rate":
            let given = max(0, question.int("rating") ?? 0)
            if let stars { stars[key] = given } else { try await server.keep(["rating": Double(given)], of: key) }
        case "progress": try await server.keep(["playbackPositionTicks": JellyfinTime.ticks(milliseconds: question.int("time") ?? 0)], of: key)
        case "settle": try await settle(key, question)
        case "timeline": try await report(key, question)
        default: return .unavailable
        }
        return .done
    }

    /// Writes what the viewer did with a title on another server as if it had happened here, in one go.
    private func settle(_ id: String, _ question: JellyfinQuestion) async throws {
        var kept: [String: Any] = [:]
        if let views = question.int("views") { kept.merge(["played": true, "playCount": views]) { $1 } }
        if let time = question.int("time") { kept["playbackPositionTicks"] = JellyfinTime.ticks(milliseconds: time) }
        if let at = question.int("viewedAt") { kept["lastPlayedDate"] = Date(timeIntervalSince1970: TimeInterval(at)).ISO8601Format() }
        if let given = question.int("rating") {
            if let stars { stars[id] = given } else { kept["rating"] = Double(given) }
        }
        if !kept.isEmpty { try await server.keep(kept, of: id) }
    }

    /// What this device plays now.
    var titlesPlaying: Set<String> { Set(playing.keys) }

    /// Tells the server that what plays here can be started, paused, moved and stopped from its page and its other apps.
    func takeOrders() async {
        _ = try? await server.send("POST", "/Sessions/Capabilities/Full", body: [
            "PlayableMediaTypes": ["Video"], "SupportedCommands": [String](), "SupportsMediaControl": true, "SupportsPersistentIdentifier": true,
        ])
    }

    /// Where a title is, told to Jellyfin as the start, the middle or the end of one playing session.
    private func report(_ id: String, _ question: JellyfinQuestion) async throws {
        let state = question.query["state"] ?? "playing"
        let session = playing[id] ?? UUID().uuidString
        var body: [String: Any] = [
            "ItemId": id, "PlaySessionId": session, "PositionTicks": JellyfinTime.ticks(milliseconds: question.int("time") ?? 0),
            "IsPaused": state == "paused", "CanSeek": true, "PlayMethod": "DirectStream",
        ]
        if let choice = chosenTracks[JellyfinNumber.of(id)] {
            body["AudioStreamIndex"] = choice.audio
            body["SubtitleStreamIndex"] = choice.subtitle ?? JellyfinNumber.noTrack
        }
        switch (state, playing[id]) {
        case ("stopped", _):
            playing[id] = nil
            try await server.send("POST", "/Sessions/Playing/Stopped", body: body)
        case (_, nil):
            playing[id] = session
            try await server.send("POST", "/Sessions/Playing", body: body)
        default: try await server.send("POST", "/Sessions/Playing/Progress", body: body)
        }
    }

    private func act(_ action: String, on id: String) async throws -> JellyfinAnswer {
        let user = ["userId": server.userID]
        switch action {
        case "removeFromContinueWatching" where server.kind == .emby: try await server.send("POST", "/UserItems/\(id)/HideFromResume", user.merging(["hide": "true"]) { $1 })
        case "removeFromContinueWatching": try await server.keep(["playbackPositionTicks": 0], of: id)
        case "addToWatchlist": try await server.send("POST", "/UserFavoriteItems/\(id)", user)
        case "removeFromWatchlist": try await server.send("DELETE", "/UserFavoriteItems/\(id)", user)
        default: return .unavailable
        }
        return .done
    }

    /// Jellyfin has favourites where Plex has a watchlist: one list of films and shows kept on the account.
    private func favorites(_ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        try await listing(["recursive": "true", "includeItemTypes": "Movie,Series", "filters": "IsFavorite"], question, sort: JellyfinWords.sort(question.query["sort"]))
    }

    private func status(_ parts: [String], _ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        switch parts {
        case ["status", "sessions", "history", "all"]: return try await history(question)
        case ["status", "sessions"]:
            let sessions = try await server.ask([JellyfinSession].self, "/Sessions", ["activeWithinSeconds": "960"])
            return container(sessions.compactMap { session -> Fields? in
                guard let item = session.nowPlayingItem else { return nil }
                var fields = write(item)
                fields["viewOffset"] = JellyfinTime.milliseconds(session.playState?.positionTicks)
                fields["User"] = ["title": session.userName ?? ""]
                fields["Player"] = ["title": session.deviceName ?? "", "product": session.client ?? "", "state": session.playState?.isPaused == true ? "paused" : "playing"]
                fields["Session"] = ["id": session.supportsRemoteControl == true ? session.id ?? "" : ""]
                return fields
            })
        case ["status", "sessions", "terminate"]:
            try await stop(question.query["sessionId"] ?? "", saying: question.query["reason"] ?? "")
            return .done
        default: return .unavailable
        }
    }

    /// Jellyfin remembers the last time a title was watched and not each time, so a title is in its history once.
    private func history(_ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        let start = question.int("X-Plex-Container-Start") ?? 0
        var asked = ["userId": server.userID, "recursive": "true", "includeItemTypes": "Movie,Episode", "filters": "IsPlayed", "fields": "SortName",
                     "startIndex": String(start), "limit": String(question.int("X-Plex-Container-Size") ?? 50), "sortBy": "DatePlayed",
                     "sortOrder": question.query["sort"] == "viewedAt:asc" ? "Ascending" : "Descending"]
        var home: Section?
        if let number = question.query["librarySectionID"] {
            home = try await section(number)
            asked["parentId"] = home?.id
        }
        let page = try await server.ask(JellyfinPage.self, "/Items", asked)
        let rows = written(page.items, in: home).map { $0.merging(["viewedAt": $0["lastViewedAt"] ?? 0, "accountID": 1, "deviceID": 1]) { $1 } }
        return container(rows, offset: start, total: page.totalRecordCount)
    }

    // MARK: Files

    private func picture(_ question: JellyfinQuestion) -> JellyfinAnswer {
        let asked = question.query["url"] ?? ""
        let path = asked.hasPrefix("/") ? asked : URL(string: asked)?.path ?? asked
        return JellyfinFiles.picture(path, width: question.int("width"), height: question.int("height")).map(JellyfinAnswer.file) ?? .unavailable
    }

    private func video(_ parts: [String], _ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        guard parts.count >= 5, parts[2] == "transcode" else { return .unavailable }
        switch parts[4] {
        case "decision":
            return .container(["size": 1, "generalDecisionCode": 1001, "generalDecisionText": "Direct play not available; Conversion OK.", "transcodeDecisionCode": 1001])
        case "ping":
            try await server.send("POST", "/Sessions/Playing/Ping", ["playSessionId": question.query["session"] ?? ""])
            return .done
        case "stop" where Self.isLiveStream(question.query["session"] ?? ""):
            try await leave(liveStream: question.query["session"] ?? "")
            return .done
        case "stop":
            try await server.send("DELETE", "/Videos/ActiveEncodings", ["deviceId": server.deviceID, "playSessionId": question.query["session"] ?? ""])
            return .done
        default: return .unavailable
        }
    }
}
