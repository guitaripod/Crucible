import Foundation
import MidgarCore

/// The viewer's own library as a source of channels: its shows, decades and genres, each always on, without a tuner, a
/// playlist or any work on the server.
package struct LibraryChannelSource: LiveChannelSource {
    package let id: LiveSourceID
    package let records = false
    package var title: String { LibraryChannelCopy.sourceTitle }
    let api: APIClient
    private let server: String
    private let shelf: LibraryChannelShelf

    package init(api: APIClient, machineIdentifier: String, shelf: LibraryChannelShelf = .shared) {
        self.api = api
        self.shelf = shelf
        server = machineIdentifier
        id = LiveSourceID(kind: .library, key: machineIdentifier)
    }

    package func channels() async throws -> [LiveChannel] {
        let given = try await shelf.channels(api: api)
        return LibraryChannelChoices.on(server: server).applied(to: given).map { channel(for: $0) }
    }

    package func programs(for channels: [LiveChannel], in window: DateInterval) async throws -> [String: [LiveProgram]] {
        await shelf.programs(for: channels, in: window, api: api)
    }

    package func channel(for channel: LibraryChannel) -> LiveChannel {
        LiveChannel(id: Self.channelID(channel, server: server), source: id, title: channel.title, groups: [channel.group], stream: .library(channel))
    }

    /// The channel's id in the guide, which favourites and recents are kept by, apart for each server.
    package static func channelID(_ channel: LibraryChannel, server: String) -> String {
        "library.\(server.prefix(8)).\(channel.id)"
    }
}

extension LibraryChannel {
    /// The category the guide files the channel under.
    var group: String {
        switch reel {
        case .films, .decade, .filmGenre: LibraryGridKind.movie.defaultTitle
        case .showGenre, .show, .collection: LibraryGridKind.show.defaultTitle
        }
    }
}

/// What the channels made from a library are read from, kept in memory while the app runs: each library's titles in one
/// request, a show's episodes only once its channel is looked at, and what the guide says about the titles on screen in one
/// request for the whole screen. Ten minutes on a guide cost the server a handful of small answers.
package actor LibraryChannelShelf {
    package static let shared = LibraryChannelShelf()

    private static let lifetime: TimeInterval = 6 * 3600
    /// A refresh asked for sooner than this after the last reading keeps what there is.
    private static let freshness: TimeInterval = 60
    private static let page = 2000
    private static let detailPage = 80
    private static let detailLimit = 4000
    /// How many shows take turns on a channel of several in one week.
    static let showsInTurn = 6
    private static let concurrency = 4

    private struct Library {
        var libraries: [(section: LibrarySection, titles: [LibraryChannelTitle])]
        var titles: [String: LibraryChannelTitle]
        /// The libraries the viewer hides, which are not read.
        let hidden: [String]
        let at: Date
    }

    struct Episode: Sendable {
        let reel: LibraryChannelSchedule.Reel
        let title: String
        let season: Int?
        let episode: Int?
    }

    private struct Detail {
        let summary: String?
        let contentRating: String?
        let subject: CoverSubject
    }

    private struct Kept<Value> {
        let value: Value
        let at: Date
    }

    private var libraries: [String: Library] = [:]
    private var reading: [String: Task<Library, Error>] = [:]
    private var episodes: [String: Kept<[Episode]>] = [:]
    private var episodesByKey: [String: Episode] = [:]
    private var readingEpisodes: [String: Task<[Episode], Error>] = [:]
    private var collections: [String: Kept<[String]>] = [:]
    private var details: [String: Detail] = [:]
    private let now: @Sendable () -> Date
    private let covers: CoverBook

    package init(covers: CoverBook = .shared, now: @escaping @Sendable () -> Date = { Date() }) {
        self.covers = covers
        self.now = now
    }

    /// The channels the library gives by itself.
    package func channels(api: APIClient) async throws -> [LibraryChannel] {
        LibraryChannelPicker.channels(libraries: Self.shown(try await library(api: api)))
    }

    /// The libraries the viewer has not hidden: what they keep out of Home never turns up on a channel either.
    private static func shown(_ library: Library) -> [(section: LibrarySection, titles: [LibraryChannelTitle])] {
        library.libraries.filter { isShown($0.section.id) }
    }

    /// Reads the library again the next time it is needed, unless it was read just now.
    package func refresh(api: APIClient) {
        guard let kept = libraries[api.token], now().timeIntervalSince(kept.at) > Self.freshness else { return }
        libraries[api.token] = nil
        episodes = episodes.filter { !$0.key.hasPrefix(api.token) }
        episodesByKey = episodesByKey.filter { !$0.key.hasPrefix(api.token) }
        collections = collections.filter { !$0.key.hasPrefix(api.token) }
        details = details.filter { !$0.key.hasPrefix(api.token) }
    }

    /// What `channels` show in `window`, by channel id, each airing with what the guide says about it.
    package func programs(for channels: [LiveChannel], in window: DateInterval, api: APIClient) async -> [String: [LiveProgram]] {
        var airings: [(channel: LiveChannel, airings: [LibraryChannelSchedule.Airing])] = []
        await withTaskGroup(of: (Int, [LibraryChannelSchedule.Airing]).self) { group in
            var waiting = channels.enumerated().makeIterator()
            func start() {
                guard let (index, channel) = waiting.next(), let own = channel.libraryChannel else { return }
                group.addTask { (index, (try? await self.airings(on: own, in: window, api: api)) ?? []) }
            }
            for _ in 0..<Self.concurrency { start() }
            var found: [Int: [LibraryChannelSchedule.Airing]] = [:]
            while let (index, list) = await group.next() {
                found[index] = list
                start()
            }
            airings = channels.enumerated().map { ($0.element, found[$0.offset] ?? []) }
        }
        guard let library = try? await library(api: api) else { return [:] }
        await readDetails(of: airings.flatMap(\.airings), library: library, api: api)
        return Dictionary(airings.compactMap { entry in
            entry.channel.libraryChannel.map { own in
                (entry.channel.id, entry.airings.map { program($0, on: own, channelID: entry.channel.id, library: library, token: api.token) })
            }
        }, uniquingKeysWith: { first, _ in first })
    }

    /// What is on `channel` at `date`, for the player to join.
    package func program(on channel: LibraryChannel, channelID: String, at date: Date, api: APIClient) async throws -> LiveProgram? {
        let moment = DateInterval(start: date, duration: 0.001)
        guard let airing = try await airings(on: channel, in: moment, api: api).first else { return nil }
        let library = try await library(api: api)
        return program(airing, on: channel, channelID: channelID, library: library, token: api.token)
    }

    private func airings(on channel: LibraryChannel, in window: DateInterval, api: APIClient) async throws -> [LibraryChannelSchedule.Airing] {
        let first = LibraryChannelSchedule.week(of: window.start.timeIntervalSince1970)
        let last = max(first, LibraryChannelSchedule.week(of: window.end.timeIntervalSince1970))
        var result: [LibraryChannelSchedule.Airing] = []
        for week in first...last {
            let (reels, order) = try await reels(of: channel, week: week, api: api)
            let airings = LibraryChannelSchedule.airings(channel: channel.id, reels: reels, order: order, in: window)
            result += airings.filter { LibraryChannelSchedule.week(of: ($0.start + $0.end) / 2) == week }
        }
        return result
    }

    private func reels(of channel: LibraryChannel, week: Int, api: APIClient) async throws -> ([LibraryChannelSchedule.Reel], LibraryChannelSchedule.Order) {
        let library = try await library(api: api)
        let shown = Self.shown(library)
        func timed(_ films: [LibraryChannelTitle]) -> [LibraryChannelSchedule.Reel] {
            films.map { LibraryChannelSchedule.Reel(id: $0.ratingKey, length: $0.length) }
        }
        switch channel.reel {
        case .films(let section):
            return (timed(LibraryChannelPicker.playable(shown.first { $0.section.id == section }?.titles ?? [])), .shuffled)
        case .decade(let year):
            return (timed(LibraryChannelPicker.matchedFilms(shown).filter { $0.year.map { $0 / 10 * 10 } == year }), .shuffled)
        case .filmGenre(let genre):
            return (timed(LibraryChannelPicker.matchedFilms(shown).filter { $0.genres.contains(genre) }), .shuffled)
        case .showGenre(let genre):
            let shows = shown.flatMap { $0.section.kind == .show ? $0.titles : [] }.filter { $0.episodes > 0 && $0.genres.contains(genre) }
            return (try await reels(ofShows: shows, channel: channel, week: week, api: api), .pairs)
        case .show(let key):
            return (try await episodes(of: key, library: library, api: api).map(\.reel), .inOrder)
        case .collection(let key):
            let titles = try await collection(key, api: api).compactMap { library.titles[$0] }
            let shows = titles.filter { $0.kind == .show && $0.episodes > 0 }
            guard shows.isEmpty else { return (try await reels(ofShows: shows, channel: channel, week: week, api: api), .pairs) }
            return (timed(LibraryChannelPicker.playable(titles)), .shuffled)
        }
    }

    /// The episodes of the shows that take turns on a channel this week: a few of them, so a channel of forty shows does not
    /// read forty.
    private func reels(ofShows shows: [LibraryChannelTitle], channel: LibraryChannel, week: Int, api: APIClient) async throws -> [LibraryChannelSchedule.Reel] {
        let library = try await library(api: api)
        let chosen = LibraryChannelSchedule.pick(shows.map(\.ratingKey), count: Self.showsInTurn, seed: "\(channel.id)|\(week)")
        return await withTaskGroup(of: [LibraryChannelSchedule.Reel].self) { group in
            for key in chosen { group.addTask { ((try? await self.episodes(of: key, library: library, api: api)) ?? []).map(\.reel) } }
            var reels: [LibraryChannelSchedule.Reel] = []
            for await show in group { reels += show }
            return reels
        }
    }

    // MARK: Reading

    private func library(api: APIClient) async throws -> Library {
        let key = api.token
        if let kept = libraries[key], now().timeIntervalSince(kept.at) < Self.lifetime, !kept.hidden.contains(where: Self.isShown) { return kept }
        let task = reading[key] ?? Task { [at = now()] in try await Self.read(api: api, at: at) }
        reading[key] = task
        defer { reading[key] = nil }
        let read = try await task.value
        libraries[key] = read
        return read
    }

    private static func read(api: APIClient, at: Date) async throws -> Library {
        let all = try await LibrarySection.load(api: api)
        let sections = all.filter { isShown($0.id) }
        let libraries = try await withThrowingTaskGroup(of: (Int, [LibraryChannelTitle]).self) { group in
            for (index, section) in sections.enumerated() {
                group.addTask { (index, try await titles(of: section, api: api)) }
            }
            var found: [Int: [LibraryChannelTitle]] = [:]
            for try await (index, titles) in group { found[index] = titles }
            return sections.enumerated().map { ($0.element, found[$0.offset] ?? []) }
        }
        let titles = Dictionary(libraries.flatMap(\.1).map { ($0.ratingKey, $0) }, uniquingKeysWith: { first, _ in first })
        MidgarLog.notice("Library channels read \(titles.count) titles from \(sections.count) libraries", category: .liveTV)
        return Library(libraries: libraries.map { (section: $0.0, titles: $0.1) }, titles: titles, hidden: all.map(\.id).filter { !isShown($0) }, at: at)
    }

    private static func isShown(_ section: String) -> Bool { LibraryVisibility.isIncluded(Int(section) ?? -1) }

    private static func titles(of section: LibrarySection, api: APIClient) async throws -> [LibraryChannelTitle] {
        var titles: [LibraryChannelTitle] = []
        var read = 0
        while true {
            let container = try await api.requestContainer(.sectionCatalogue(sectionId: section.id, start: read, size: page))
            let rows = container.Metadata ?? []
            read += rows.count
            titles += rows.compactMap { LibraryChannelTitle($0, section: section.id, kind: section.kind) }
            if rows.isEmpty || read >= container.totalSize ?? 0 { return titles }
        }
    }

    private func episodes(of show: String, library: Library, api: APIClient) async throws -> [Episode] {
        let key = "\(api.token)|\(show)"
        if let kept = episodes[key], now().timeIntervalSince(kept.at) < Self.lifetime { return kept.value }
        guard let section = library.titles[show]?.section else { return [] }
        let task = readingEpisodes[key] ?? Task {
            let rows = try await api.requestContainer(.showReels(sectionId: section, showKey: show)).Metadata ?? []
            return rows.filter { ($0.parentIndex ?? 1) > 0 }
                .sorted { ($0.parentIndex ?? 1, $0.index ?? 0) < ($1.parentIndex ?? 1, $1.index ?? 0) }
                .compactMap { row in
                    row.ratingKey.map {
                        Episode(reel: LibraryChannelSchedule.Reel(id: $0, length: Double(row.duration ?? 0) / 1000, show: show), title: row.title,
                                season: row.parentIndex, episode: row.index)
                    }
                }
        }
        readingEpisodes[key] = task
        defer { readingEpisodes[key] = nil }
        let read = try await task.value
        episodes[key] = Kept(value: read, at: now())
        for episode in read { episodesByKey["\(api.token)|\(episode.reel.id)"] = episode }
        return read
    }

    private func collection(_ key: String, api: APIClient) async throws -> [String] {
        let name = "\(api.token)|\(key)"
        if let kept = collections[name], now().timeIntervalSince(kept.at) < Self.lifetime { return kept.value }
        let keys = (try await api.requestContainer(.collectionItems(ratingKey: key, size: Self.page)).Metadata ?? []).compactMap(\.ratingKey)
        collections[name] = Kept(value: keys, at: now())
        return keys
    }

    /// Reads what the guide says about the titles in `airings` that it does not know yet, a page of them at a time.
    private func readDetails(of airings: [LibraryChannelSchedule.Airing], library: Library, api: APIClient) async {
        if details.count > Self.detailLimit { details.removeAll() }
        var unknown: [String: [String]] = [:]
        var seen = Set<String>()
        for airing in airings where details["\(api.token)|\(airing.reel.id)"] == nil && seen.insert(airing.reel.id).inserted {
            guard let section = library.titles[airing.reel.show ?? airing.reel.id]?.section else { continue }
            unknown["\(section)|\(airing.reel.show == nil ? 1 : 4)", default: []].append(airing.reel.id)
        }
        let requests = unknown.flatMap { group, keys in
            let parts = group.split(separator: "|")
            return stride(from: 0, to: keys.count, by: Self.detailPage).map { start in
                PlexEndpoint.airingTitles(sectionId: String(parts[0]), type: Int(parts[1]) ?? 1, ratingKeys: Array(keys[start..<min(start + Self.detailPage, keys.count)]))
            }
        }
        await withTaskGroup(of: [PlexMetadata].self) { group in
            for request in requests { group.addTask { (try? await api.requestContainer(request).Metadata) ?? [] } }
            for await rows in group {
                for row in rows {
                    guard let key = row.ratingKey else { continue }
                    details["\(api.token)|\(key)"] = Detail(summary: row.summary, contentRating: row.contentRating, subject: row.coverSubject)
                }
            }
        }
    }

    /// What the guide says about an airing. A show's own channel names its episodes, every other one the film or the show, and
    /// neither says what the viewer covers in Spoilers & Scores.
    private func program(_ airing: LibraryChannelSchedule.Airing, on channel: LibraryChannel, channelID: String, library: Library, token: String) -> LiveProgram {
        let reel = airing.reel
        let detail = details["\(token)|\(reel.id)"]
        let title = library.titles[reel.show ?? reel.id]
        let episode = reel.show == nil ? nil : episodesByKey["\(token)|\(reel.id)"]
        let subject = detail?.subject ?? CoverSubject(plexKey: reel.id, showKey: reel.show, isWatched: false)
        let episodeTitle = episode.map { covers.covers(.episodeTitles, of: subject) ? CoverCopy.episode($0.episode) : $0.title }
        let isOwnChannel = if case .show = channel.reel { true } else { false }
        return LiveProgram(
            id: "\(channelID)|\(Int(airing.start))", channelID: channelID, title: (isOwnChannel ? episodeTitle : nil) ?? title?.title ?? "",
            episodeTitle: isOwnChannel ? nil : episodeTitle ?? (reel.show == nil ? title?.year.map(String.init) : nil),
            summary: covers.covers(subject.synopsisTopic, of: subject) ? nil : detail?.summary,
            start: Date(timeIntervalSince1970: airing.start), end: Date(timeIntervalSince1970: airing.end), season: episode?.season, episode: episode?.episode,
            genres: title?.genres ?? [], contentRating: detail?.contentRating ?? title?.contentRating,
            libraryTitle: LiveLibraryTitle(ratingKey: reel.id, showRatingKey: reel.show, length: reel.length)
        )
    }
}
