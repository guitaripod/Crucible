import Foundation

/// What the phone's sidebar lists, in order: the places of the tab bar, then the server's libraries, the pages of You
/// and, once paired, Crucible Server, each of those three under a heading that folds.
package struct SidebarOutline: Equatable, Sendable {
    package enum Destination: Hashable, Sendable {
        case home, search, downloads, liveTV
        case allLibraries
        case library(String)
        case you(YouShortcut)
        case settings
        case server, research

        /// The destination's name, the tab's or sidebar entry's own where it has one: `library.3`, `you.watchlist`.
        package var identifier: String {
            switch self {
            case .home: "home"
            case .search: "search"
            case .downloads: "downloads"
            case .liveTV: "livetv"
            case .allLibraries: "library"
            case .library(let id): "library.\(id)"
            case .you(let shortcut): shortcut.identifier
            case .settings: "you.settings"
            case .server: "crucibleServer"
            case .research: "crucibleServer.sports"
            }
        }
    }

    package struct Row: Hashable, Sendable {
        package var destination: Destination
        package var title: String
        package var symbol: String
        package var badge: String?
    }

    package struct Section: Hashable, Sendable {
        package enum Kind: String, Sendable {
            case places, library, you, server
        }

        package var kind: Kind
        /// The heading that folds the section, or nil for the places at the top, which always show.
        package var title: String?
        package var rows: [Row]
    }

    /// What decides the outline, read when the sidebar opens.
    package struct State: Equatable, Sendable {
        package var libraries: [LibrarySection]
        package var showsLiveTV: Bool
        /// The paired Crucible Server's name, or nil when this device has none.
        package var serverName: String?
        package var activeDownloads: Int
        package var newOnWatchlist: Int

        package init(libraries: [LibrarySection] = [], showsLiveTV: Bool = false, serverName: String? = nil, activeDownloads: Int = 0, newOnWatchlist: Int = 0) {
            self.libraries = libraries
            self.showsLiveTV = showsLiveTV
            self.serverName = serverName
            self.activeDownloads = activeDownloads
            self.newOnWatchlist = newOnWatchlist
        }
    }

    package var sections: [Section]

    package init(_ state: State) {
        var places = [
            Row(destination: .home, title: String(localized: "Home"), symbol: "house"),
            Row(destination: .search, title: String(localized: "Search"), symbol: "magnifyingglass"),
            Row(destination: .downloads, title: String(localized: "Downloads"), symbol: "arrow.down.circle",
                badge: state.activeDownloads > 0 ? "\(state.activeDownloads)" : nil),
        ]
        if state.showsLiveTV {
            places.append(Row(destination: .liveTV, title: LiveTVCopy.title, symbol: "antenna.radiowaves.left.and.right", badge: LiveTVCopy.beta))
        }
        if state.libraries.isEmpty {
            places.insert(Row(destination: .allLibraries, title: String(localized: "Library"), symbol: "rectangle.stack"), at: 1)
        }
        var sections = [Section(kind: .places, title: nil, rows: places)]

        if !state.libraries.isEmpty {
            sections.append(Section(kind: .library, title: String(localized: "Library"), rows: state.libraries.map { library in
                Row(destination: .library(library.id), title: library.title, symbol: library.kind == .movie ? "film" : "tv")
            }))
        }

        let shortcuts = YouShortcut.allCases.map { shortcut in
            Row(destination: .you(shortcut), title: shortcut.title, symbol: shortcut.symbol,
                badge: shortcut == .watchlist && state.newOnWatchlist > 0 ? WatchlistReleaseCopy.newCount(state.newOnWatchlist) : nil)
        }
        sections.append(Section(kind: .you, title: String(localized: "You"),
                                rows: shortcuts + [Row(destination: .settings, title: String(localized: "Settings"), symbol: "gearshape")]))

        if let serverName = state.serverName {
            sections.append(Section(kind: .server, title: CompanionCopy.title, rows: [
                Row(destination: .server, title: serverName.isEmpty ? CompanionCopy.title : serverName, symbol: "server.rack"),
                Row(destination: .research, title: SportsCopy.title, symbol: "sportscourt"),
            ]))
        }
        self.sections = sections
    }

    package func row(_ identifier: String) -> Row? {
        sections.lazy.flatMap(\.rows).first { $0.destination.identifier == identifier }
    }
}

package enum HomeSidebarCopy {
    package static var title: String { String(localized: "Sidebar", comment: "Name of the button on Home that opens the phone's sidebar, and of the sidebar itself to VoiceOver") }
}
