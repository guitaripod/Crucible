import CrucibleCore
import Foundation

/// Replays the viewer's history on a real server: for each title they picked, where would the library's order have had it, going
/// only by what was known that evening? Run it with the server's address in `PLEX_URL` and a token in `PLEX_TOKEN`:
/// `CRUCIBLE_CORE_ONLY=1 CRUCIBLE_BENCH=1 swift run -c release CrucibleBench foryou`. It only reads, and names no titles.
enum ForYouBacktest {
    private static let day: TimeInterval = 86_400
    private static let firstScreen = 24
    private static let latest = 150
    /// Picks before this many are left out: there is no history yet to go by.
    private static let warmUp = 5

    private enum Order: String, CaseIterable {
        case title = "Title", added = "Date Added", rating = "Rating", usual = "For You, unlearned", forYou = "For You"
    }

    static func run() async {
        let environment = ProcessInfo.processInfo.environment
        guard let url = environment["PLEX_URL"].flatMap(URL.init(string:)), let token = environment["PLEX_TOKEN"] else {
            print("error: PLEX_URL and PLEX_TOKEN are needed")
            exit(2)
        }
        let api = APIClient(baseURL: url, token: token)
        do {
            for section in try await LibrarySection.load(api: api) { try await replay(section, api: api) }
        } catch {
            print("error: \(error.localizedDescription)")
            exit(1)
        }
    }

    private static func replay(_ section: LibrarySection, api: APIClient) async throws {
        let listed = try await api.requestContainer(.sectionCatalogue(sectionId: section.id, size: 100_000)).Metadata ?? []
        let history: PlexHistoryResponse = try await api.request(.sectionHistory(sectionId: section.id, size: 5000))
        let titles = listed.compactMap { ForYouTitle($0, kind: section.kind) }
        let known = Set(titles.map(\.id))
        let plays = RecentlyWatched.ownerScoped(history.MediaContainer.Metadata ?? []).compactMap { ForYouPlay($0, kind: section.kind) }
            .filter { known.contains($0.id) }.sorted { $0.at < $1.at }
        var days = Set<String>()
        let picks = plays.indices.filter { days.insert("\(plays[$0].id)|\(Int(plays[$0].at / day))").inserted }.dropFirst(warmUp).suffix(latest)
        guard !picks.isEmpty else { return print("\nLibrary \(section.id): \(titles.count) titles, too few plays") }

        let ranks = await withTaskGroup(of: [Int].self) { group in
            for pick in picks { group.addTask { places(of: pick, in: plays, titles) } }
            return await group.reduce(into: [[Int]]()) { $0.append($1) }
        }
        print("\nLibrary \(section.id): \(titles.count) titles, \(ranks.count) picks")
        for (number, order) in Order.allCases.enumerated() {
            let places = ranks.map { $0[number] }
            let hits = Double(places.filter { $0 < firstScreen }.count) / Double(places.count) * 100
            let name = order.rawValue.padding(toLength: 20, withPad: " ", startingAt: 0)
            print("  \(name) on the first screen \(Int(hits.rounded()))%, usual place \(places.sorted()[places.count / 2] + 1)")
        }
    }

    /// Where each order had the title of `pick` that evening.
    private static func places(of pick: Int, in plays: [ForYouPlay], _ titles: [ForYouTitle]) -> [Int] {
        let play = plays[pick], before = Array(plays[..<pick])
        let watched = Dictionary(grouping: before, by: \.id)
        let library = titles.filter { $0.id == play.id || ($0.addedAt ?? 0) <= play.at }.map { title -> ForYouTitle in
            var then = title
            let own = watched[title.id] ?? []
            then.plays = own.count
            then.lastPlayedAt = own.last?.at
            then.stars = own.isEmpty ? nil : title.stars
            then.progress = title.episodes.map { $0 > 0 ? min(Double(own.count) / Double($0), 1) : 0 } ?? 0
            return then
        }
        let usual: ForYouVector = library.contains { $0.episodes != nil } ? .usualShows : .usualFilms
        func rating(_ title: ForYouTitle) -> Double { title.ratings.isEmpty ? 0 : title.ratings.reduce(0, +) / Double(title.ratings.count) }
        return Order.allCases.map { order in
            let ids: [String] = switch order {
            case .title: library.sorted { ($0.name, $0.id) < ($1.name, $1.id) }.map(\.id)
            case .added: library.sorted { ($0.addedAt ?? 0, $0.id) > ($1.addedAt ?? 0, $1.id) }.map(\.id)
            case .rating: library.sorted { (rating($0), $0.id) > (rating($1), $1.id) }.map(\.id)
            case .usual: ForYouRanker(titles: library, plays: before, weights: usual).order(at: play.at)
            case .forYou: ForYouRanker(titles: library, plays: before).order(at: play.at)
            }
            return ids.firstIndex(of: play.id) ?? library.count
        }
    }
}
