import Foundation

/// What the widget on the Home Screen shows: the titles to go on with, as the app last knew them. The widget asks no server
/// for anything; the app writes this file and the pictures beside it, and `WidgetShelfStore` keeps both.
package struct WidgetShelf: Codable, Equatable, Sendable {
    package struct Title: Codable, Equatable, Sendable, Identifiable {
        package let id: String
        /// What a tap opens.
        package let link: URL
        /// The row of Home the title is from: "Continue Watching", "Up Next", "New Episode".
        package let eyebrow: String
        /// The show for an episode, the title otherwise.
        package let name: String
        /// "S2 · E4 · Low Tide" for an episode, the year for a film.
        package let detail: String?
        /// "42 min left", or how long it is when nobody has started it.
        package let time: String?
        /// How far the viewer is, from 0 to 1.
        package let progress: Double?
        /// The name of its picture in the store.
        package let picture: String?

        package init(id: String, link: URL, eyebrow: String, name: String, detail: String?, time: String?, progress: Double?, picture: String?) {
            self.id = id
            self.link = link
            self.eyebrow = eyebrow
            self.name = name
            self.detail = detail
            self.time = time
            self.progress = progress
            self.picture = picture
        }
    }

    /// What there is to draw at a moment.
    package enum Content: Equatable, Sendable {
        case titles([Title])
        /// The app has not left anything yet, or somebody signed out.
        case unopened
        /// Signed in, with nothing under way and nothing next.
        case nothing
        /// The widget is part of Crucible Pro, and neither Pro nor a Pro Week runs.
        case locked
    }

    package static let schemaVersion = 1

    package let schema: Int
    package let server: String
    package let titles: [Title]
    package let isLocked: Bool
    /// The end of the Pro Week that shows these titles, in seconds since 1970; nil with Pro, which has no end. The widget
    /// reads it itself, so an ended week locks the widget though the app is not opened again.
    package let availableUntil: Int?

    package init(server: String, titles: [Title], isLocked: Bool = false, availableUntil: Date? = nil) {
        schema = Self.schemaVersion
        self.server = server
        self.titles = titles
        self.isLocked = isLocked
        self.availableUntil = availableUntil.map { Int($0.timeIntervalSince1970.rounded(.down)) }
    }

    package static func locked(server: String) -> WidgetShelf {
        WidgetShelf(server: server, titles: [], isLocked: true)
    }

    package var end: Date? { availableUntil.map { Date(timeIntervalSince1970: TimeInterval($0)) } }

    package static func content(of shelf: WidgetShelf?, at now: Date) -> Content {
        guard let shelf else { return .unopened }
        if shelf.isLocked { return .locked }
        if let end = shelf.end, now >= end { return .locked }
        return shelf.titles.isEmpty ? .nothing : .titles(shelf.titles)
    }
}

extension WidgetShelf {
    /// The name the system knows the widget by.
    package static let widgetKind = "ContinueWatching"
}
