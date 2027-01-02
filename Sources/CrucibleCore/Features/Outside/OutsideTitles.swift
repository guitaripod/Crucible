import Foundation

/// A film or a show as Siri and the Shortcuts app list it.
package struct OutsideTitle: Equatable, Sendable, Identifiable {
    package let id: String
    package let name: String
    /// The year, which tells two films of one name apart.
    package let detail: String?

    package init(id: String, name: String, detail: String? = nil) {
        self.id = id
        self.name = name
        self.detail = detail
    }

    package init(_ item: PlexMetadata) {
        self.init(id: item.id, name: item.title, detail: item.year.map(String.init))
    }

    /// What a card of Home stands for: an episode or a season is its show, since nobody asks for one by name.
    private init?(standingFor item: PlexMetadata) {
        switch item.mediaType {
        case "movie", "show": self.init(item)
        case "episode":
            guard let id = item.grandparentRatingKey, let name = item.grandparentTitle else { return nil }
            self.init(id: id, name: name)
        case "season":
            guard let id = item.parentRatingKey, let name = item.parentTitle else { return nil }
            self.init(id: id, name: name)
        default: return nil
        }
    }

    /// The titles offered before anybody has typed: what is under way, what is next and what is new.
    package static func offered(by home: HomeBuckets) -> [OutsideTitle] {
        var seen = Set<String>()
        return (home.continueWatching + home.onDeck + home.recent).compactMap(OutsideTitle.init(standingFor:)).filter { seen.insert($0.id).inserted }
    }
}

/// The titles Siri is taught to hear, kept from the last time Home was read so that teaching them asks the server for nothing.
@MainActor
package final class OutsideTitles {
    package static let shared = OutsideTitles()
    /// Siri hears this many names; the system takes no more.
    package static let limit = 100

    /// Told when the names are others than before.
    package var onChange: (() -> Void)?
    private var latest: [OutsideTitle]?

    package init() {}

    package func homeChanged(_ home: HomeBuckets) {
        let titles = Array(OutsideTitle.offered(by: home).prefix(Self.limit))
        guard titles != latest else { return }
        latest = titles
        onChange?()
    }

    package func forget() {
        guard latest != nil else { return }
        latest = nil
        onChange?()
    }

    /// The titles to offer, read from the server when the app was started only to answer.
    package func offered() async throws -> [OutsideTitle] {
        if let latest { return latest }
        guard let library = OutsideLibrary.current() else { return [] }
        return Array(OutsideTitle.offered(by: try await library.home()).prefix(Self.limit))
    }
}
