import Foundation
import MidgarCore

/// What the people on this server watched most in the last seven days, the household's own Top 10. A show counts across its
/// episodes and a movie on its own; a title ranks first by how many people watched it, then by how much they watched, then by
/// how lately. Each place carries its move against the seven days before. The board only means something when more than one
/// person watched, so with a single viewer, or a server that shows this account only its own plays, it stays empty.
package enum ServerTopTen {
    package static let length = 10
    package static let minimumTitles = 3
    package static let minimumViewers = 2
    private static let day: TimeInterval = 86_400
    private static let pageSize = 200
    private static let maximumPages = 10

    /// How a title's place compares with the week before.
    package enum Movement: Sendable, Equatable {
        case new
        case same
        case up(Int)
        case down(Int)
    }

    /// One place on the board: a movie, or a show counted across its episodes.
    package struct Entry: Sendable, Equatable, Identifiable {
        package let id: String
        package var rank: Int
        package let viewers: Int
        package let plays: Int
        package let movement: Movement
        package var item: PlexMetadata?

        package init(id: String, rank: Int, viewers: Int, plays: Int, movement: Movement, item: PlexMetadata? = nil) {
            self.id = id
            self.rank = rank
            self.viewers = viewers
            self.plays = plays
            self.movement = movement
            self.item = item
        }
    }

    /// The board and how many people its week counts.
    package struct Board: Sendable, Equatable {
        package var entries: [Entry]
        package let viewers: Int

        package static let empty = Board(entries: [], viewers: 0)

        package init(entries: [Entry], viewers: Int) {
            self.entries = entries
            self.viewers = viewers
        }

        /// Whether Home shows it: enough titles, from more than one person.
        package var isShown: Bool {
            entries.count >= ServerTopTen.minimumTitles && viewers >= ServerTopTen.minimumViewers
        }
    }

    /// Ranks the plays of the seven days before `now` and compares them with the seven days before those. `excluded` names the
    /// libraries Home leaves out, which the board leaves out too.
    package static func rank(_ rows: [PlexHistoryEntry], now: Date, excluded: Set<Int> = []) -> Board {
        let end = now.timeIntervalSince1970
        let thisWeek = tally(rows, from: end - 7 * day, to: end, excluded: excluded)
        let lastWeek = tally(rows, from: end - 14 * day, to: end - 7 * day, excluded: excluded)
        let previous = Dictionary(uniqueKeysWithValues: ordered(lastWeek).prefix(length).enumerated().map { ($1.key, $0 + 1) })
        let entries = ordered(thisWeek).prefix(length).enumerated().map { index, title in
            let rank = index + 1
            return Entry(id: title.key, rank: rank, viewers: title.viewers.count, plays: title.plays, movement: movement(to: rank, from: previous[title.key]))
        }
        let viewers = Set(thisWeek.values.flatMap(\.viewers)).count
        return Board(entries: entries, viewers: viewers)
    }

    /// Reads the server's plays back fourteen days, ranks them, and puts each title's own metadata on its place, dropping a
    /// title the server no longer has. Plays come newest first, so the reading stops at the first page that reaches past the
    /// fortnight.
    package static func load(
        now: Date,
        excluded: Set<Int>,
        history: @Sendable (_ start: Int, _ size: Int) async throws -> [PlexHistoryEntry],
        items: @Sendable ([String]) async throws -> [PlexMetadata]
    ) async throws -> Board {
        let cutoff = Int(now.timeIntervalSince1970 - 14 * day)
        var rows: [PlexHistoryEntry] = []
        for page in 0..<maximumPages {
            let batch = try await history(page * pageSize, pageSize)
            rows += batch
            guard batch.count == pageSize, let oldest = batch.compactMap(\.viewedAt).min(), oldest > cutoff else { break }
        }
        var board = rank(rows, now: now, excluded: excluded)
        guard board.isShown else {
            MidgarLog.notice("Top 10: \(board.entries.count) titles, viewers \(board.viewers), plays read \(rows.count), not shown", category: .networking)
            return board
        }
        let found = Dictionary(try await items(board.entries.map(\.id)).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        board.entries = board.entries.compactMap { entry in
            guard let item = found[entry.id] else { return nil }
            var placed = entry
            placed.item = item
            return placed
        }
        for index in board.entries.indices { board.entries[index].rank = index + 1 }
        MidgarLog.notice("Top 10: \(board.entries.count) titles, viewers \(board.viewers), plays read \(rows.count)", category: .networking)
        return board
    }

    private struct Title {
        let key: String
        var viewers: Set<String> = []
        var plays = 0
        var lastViewedAt = 0
    }

    /// Plays between `start` (exclusive) and `end` (inclusive) by title: a show's episodes count for the show.
    private static func tally(_ rows: [PlexHistoryEntry], from start: TimeInterval, to end: TimeInterval, excluded: Set<Int>) -> [String: Title] {
        var titles: [String: Title] = [:]
        for row in rows {
            guard let viewedAt = row.viewedAt, TimeInterval(viewedAt) > start, TimeInterval(viewedAt) <= end,
                  let key = titleKey(of: row) else { continue }
            if let section = row.librarySectionID, excluded.contains(section) { continue }
            var title = titles[key] ?? Title(key: key)
            title.viewers.insert(row.accountID.map(String.init) ?? "")
            title.plays += 1
            title.lastViewedAt = max(title.lastViewedAt, viewedAt)
            titles[key] = title
        }
        return titles
    }

    /// The movie's own key, or the show's for an episode; nil for anything else a server keeps history of and for what another server
    /// played, since the board is the first one's.
    private static func titleKey(of row: PlexHistoryEntry) -> String? {
        guard ServerSeat.of(row.ratingKey ?? "") == .first else { return nil }
        switch row.type {
        case "movie": return row.ratingKey.flatMap { $0.isEmpty ? nil : $0 }
        case "episode": return row.grandparentRatingKey.flatMap { $0.isEmpty ? nil : $0 }
        default: return nil
        }
    }

    /// Most people first, then most plays, then the latest; the key settles a full tie so the board never shuffles.
    private static func ordered(_ titles: [String: Title]) -> [Title] {
        titles.values.sorted {
            if $0.viewers.count != $1.viewers.count { return $0.viewers.count > $1.viewers.count }
            if $0.plays != $1.plays { return $0.plays > $1.plays }
            if $0.lastViewedAt != $1.lastViewedAt { return $0.lastViewedAt > $1.lastViewedAt }
            return $0.key < $1.key
        }
    }

    private static func movement(to rank: Int, from previous: Int?) -> Movement {
        guard let previous else { return .new }
        if previous == rank { return .same }
        return previous > rank ? .up(previous - rank) : .down(rank - previous)
    }
}

/// Keeps the last board read for the viewer Home is showing, so Home appearing again within a quarter of an hour reads no
/// history. A board belongs to one server, one viewer on it (a Plex Home profile is read with its own token, and may be shown
/// only its own plays) and one choice of libraries left out.
@MainActor
package final class ServerTopTenStore {
    package static let shared = ServerTopTenStore()
    package static let freshness: TimeInterval = 15 * 60
    private var board = ServerTopTen.Board.empty
    private var viewer: String?
    private var excluded: Set<Int> = []
    private var loadedAt: Date?

    /// Who the board is read for: the server signed in to and the Home profile watching on it, nil while signed out.
    package static func currentViewer() -> String? {
        guard let connection = ServerBootstrap.connection() else { return nil }
        return connection.machineIdentifier + "/" + (HomeProfiles.active?.id ?? "")
    }

    /// The board held for `viewer` with `excluded` left out, or an empty one when the board held is someone else's.
    package func board(viewer: String, excluded: Set<Int>) -> ServerTopTen.Board {
        self.viewer == viewer && self.excluded == excluded ? board : .empty
    }

    /// Reads the board again unless the one held for `viewer` and `excluded` is fresh, or `force`. A failed read keeps the
    /// board held.
    package func refresh(api: APIClient, viewer: String, excluded: Set<Int>, force: Bool = false, now: Date = Date()) async -> ServerTopTen.Board {
        let matches = self.viewer == viewer && self.excluded == excluded
        if !force, matches, let loadedAt, now.timeIntervalSince(loadedAt) < Self.freshness { return board }
        do {
            let fresh = try await ServerTopTen.load(
                now: now,
                excluded: excluded,
                history: { start, size in
                    let response: PlexHistoryResponse = try await api.request(.history(start: start, size: size))
                    return response.MediaContainer.Metadata ?? []
                },
                items: { keys in try await api.requestContainer(.items(ratingKeys: keys)).Metadata ?? [] }
            )
            board = fresh
            self.viewer = viewer
            self.excluded = excluded
            loadedAt = now
        } catch {
            MidgarLog.error("Top 10 not read: \(error.localizedDescription)", category: .networking)
        }
        return self.board(viewer: viewer, excluded: excluded)
    }
}

/// The words around the Top 10, shared by every platform.
package enum TopTenCopy {
    /// The row's heading on Home, named after the server.
    package static func rowTitle(server: String?) -> String {
        guard let server, !server.isEmpty else { return settingsTitle }
        return String(localized: "Top 10 on \(server)", comment: "Home row of the ten titles the people on this Plex server watched most this week, e.g. Top 10 on Arch")
    }

    /// The row's name where Home's rows are arranged.
    package static var settingsTitle: String {
        String(localized: "Top 10 on Your Server", comment: "Name of the Home row of the ten titles the people on this Plex server watched most this week")
    }

    /// What the row holds, where Home's rows are arranged.
    package static var explanation: String {
        String(localized: "The ten movies and shows the people on your server watched most this week. It appears once more than one person has watched something.", comment: "Explains the Top 10 Home row in the settings that arrange Home")
    }

    /// "3 people · 12 plays": who watched the title this week and how much.
    package static func caption(_ entry: ServerTopTen.Entry) -> String {
        let people = String(localized: "\(entry.viewers) people", comment: "How many people on the server watched a title this week, under its Top 10 card")
        let plays = String(localized: "\(entry.plays) plays", comment: "How many times a title was played on the server this week, under its Top 10 card")
        return "\(people) · \(plays)"
    }

    /// The corner mark for a title's move: New, or an arrow and the places it moved; nothing when it held its place.
    package static func badge(_ movement: ServerTopTen.Movement) -> String? {
        switch movement {
        case .new: return String(localized: "topTen.badge.new", defaultValue: "New", comment: "Badge on a Top 10 card for a title that was not in the Top 10 the week before")
        case .same: return nil
        case .up(let places): return "↑\(places)"
        case .down(let places): return "↓\(places)"
        }
    }

    /// What VoiceOver says for a card: its place, the title, who watched and its move.
    package static func spoken(_ entry: ServerTopTen.Entry, title: String) -> String {
        let place = String(localized: "Number \(entry.rank), \(title)", comment: "VoiceOver label of a Top 10 card, e.g. Number 3, The Salt Road")
        let move: String
        switch entry.movement {
        case .new: move = String(localized: "New this week", comment: "VoiceOver: a Top 10 title that was not in the Top 10 the week before")
        case .same: move = String(localized: "Same place as last week", comment: "VoiceOver: a Top 10 title that holds the place it had the week before")
        case .up(let places): move = String(localized: "Up \(places) places", comment: "VoiceOver: a Top 10 title that rose this many places since the week before")
        case .down(let places): move = String(localized: "Down \(places) places", comment: "VoiceOver: a Top 10 title that fell this many places since the week before")
        }
        return [place, caption(entry), move].joined(separator: ". ")
    }
}
