import Foundation

/// Something the viewer did in the app that no date on the server tells of.
enum StepDeed: Codable, Hashable, Sendable {
    case unwatched
    /// The stars given, from 0 to 10; nil took them away.
    case rated(Int?)
    case leftContinueWatching
}

/// What is known of two servers that are kept in step, so that only what is new has to be asked for. Titles are named as their own
/// servers name them, whichever of the two the app opens with.
struct StepBook: Codable, Equatable, Sendable {
    /// A title on one of the two servers.
    struct Name: Codable, Hashable, Sendable {
        let server: String
        let title: String
    }

    /// How a server was left: the last time something was watched there, and how the titles stood that moved lately, whether someone
    /// watched them or this device said so. A title that stands as it is known to stand is no news, however new its date is.
    struct Mark: Codable, Equatable, Sendable {
        private struct Stand: Codable, Equatable, Sendable {
            let views: Int
            let place: Int
            let at: Int

            init(_ title: HouseTitle) { (views, place, at) = (title.views, title.place, title.viewedAt ?? 0) }
        }

        /// How far back a title may still move without a new date: Jellyfin keeps the time a film was begun, not the one it ended.
        private static let window = 86_400
        private static let most = 2000

        private var time = 0
        private var stands: [String: Stand] = [:]
        /// Everything before this was carried over when the two servers were read whole.
        private var floor = 0

        /// Since when the server is asked what was watched.
        var since: Int { max(time - Self.window, floor) }

        /// Whether `title` stands as it is known to.
        func knows(_ title: HouseTitle) -> Bool {
            stands[ServerSeat.bare(title.id)].map { $0.views == title.views && $0.place == title.place } ?? false
        }

        /// Whether the viewer did something with `title` since.
        func isNews(_ title: HouseTitle) -> Bool {
            !knows(title) && (stands[ServerSeat.bare(title.id)] != nil || title.viewedAt.map { $0 >= since } == true)
        }

        mutating func note(_ titles: [HouseTitle]) {
            time = max(time, titles.compactMap(\.viewedAt).max() ?? 0)
            for title in titles where title.viewedAt.map({ $0 >= since }) == true || stands[ServerSeat.bare(title.id)] != nil {
                stands[ServerSeat.bare(title.id)] = Stand(title)
            }
            for (title, _) in stands.sorted(by: { $0.value.at > $1.value.at }).dropFirst(Self.most) { stands[title] = nil }
        }

        /// Both servers were read whole, and `newest` are the last titles to have moved.
        mutating func begin(at newest: [HouseTitle]) {
            floor = newest.compactMap(\.viewedAt).max() ?? 0
            note(newest)
        }
    }

    private struct Debt: Codable, Equatable, Sendable {
        let name: Name
        let deed: StepDeed
        let since: Date
    }

    private static let mostTwins = 40_000
    private static let mostDebts = 300
    /// How long a title may be missing on the other server before it is no longer waited for.
    private static let patience: TimeInterval = 21 * 86_400

    private var twins: [Name: [String]] = [:]
    private var debts: [Debt] = []
    private var absent: [Name: Date] = [:]
    var marks: [String: Mark] = [:]

    /// What the other server calls a film or a show.
    func twins(of name: Name) -> [String] { twins[name] ?? [] }

    mutating func join(_ name: Name, _ others: [String]) {
        if twins.count >= Self.mostTwins { twins.removeAll() }
        twins[name] = others
    }

    /// What the other server has not heard of yet, the oldest first.
    var owed: [(name: Name, deed: StepDeed)] { debts.map { ($0.name, $0.deed) } }

    /// A later word on a title takes the place of an earlier one of the same kind.
    mutating func owe(_ deed: StepDeed, for name: Name, now: Date = Date()) {
        debts.removeAll { $0.name == name && $0.deed.isSame(kindAs: deed) || now.timeIntervalSince($0.since) > Self.patience }
        debts.append(Debt(name: name, deed: deed, since: now))
        debts.removeFirst(max(0, debts.count - Self.mostDebts))
    }

    mutating func settle(_ deed: StepDeed, for name: Name) {
        debts.removeAll { $0.name == name && $0.deed == deed }
    }

    /// The titles of `server` that the other one does not have yet.
    func waiting(on server: String) -> [String] { absent.keys.filter { $0.server == server }.map(\.title).sorted() }

    /// The other server has none of `missing` of the titles `asked` about: a film may be on one disk before the other server has looked.
    mutating func wait(for missing: Set<Name>, of asked: Set<Name>, now: Date = Date()) {
        for name in asked where !missing.contains(name) { absent[name] = nil }
        for name in missing where absent[name] == nil { absent[name] = now }
        absent = absent.filter { now.timeIntervalSince($0.value) < Self.patience }
        for (name, _) in absent.sorted(by: { $0.value < $1.value }).dropLast(Self.mostDebts) { absent[name] = nil }
    }
}

private extension StepDeed {
    func isSame(kindAs other: StepDeed) -> Bool {
        switch (self, other) {
        case (.unwatched, .unwatched), (.rated, .rated), (.leftContinueWatching, .leftContinueWatching): true
        default: false
        }
    }
}

/// Keeps the books on the device, one for each two servers that are in step. Only the ones used last are kept: a book that is gone is
/// written anew when its servers are read whole.
struct StepShelf: Sendable {
    private static let most = 8

    var directory = AppPlatform.persistentDirectory.appendingPathComponent("InStep", isDirectory: true)

    func book(_ name: String) -> StepBook? {
        (try? Data(contentsOf: file(name))).flatMap { try? JSONDecoder().decode(StepBook.self, from: $0) }
    }

    func keep(_ book: StepBook, as name: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(book).write(to: file(name), options: .atomic)
        let books = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        guard books.count > Self.most else { return }
        func used(_ file: URL) -> Date { (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        for file in books.sorted(by: { used($0) > used($1) }).dropFirst(Self.most) { try? FileManager.default.removeItem(at: file) }
    }

    /// Throws every book away but those of `names`.
    func clear(except names: Set<String> = []) {
        let kept = Set(names.map { file($0).lastPathComponent })
        for file in (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [] where !kept.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    private func file(_ name: String) -> URL {
        directory.appendingPathComponent(name.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.suffix(120) + ".json")
    }
}
