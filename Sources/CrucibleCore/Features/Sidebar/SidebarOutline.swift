import Foundation

/// What the phone's sidebar lists, in order: what Home leads with, to carry on with at once, then the places of the tab
/// bar, the rest of Continue Watching as posters, the server's libraries, the Plex server's card, the pages of You and
/// Crucible Server, each of those under a heading that folds.
/// The libraries and the pages of You are shortcuts that come with Pro; without it their rows show a lock.
package struct SidebarOutline: Equatable, Sendable {
    package enum Destination: Hashable, Sendable {
        /// Plays the title Home leads with, named by its id.
        case resume(String)
        /// Plays a title of Continue Watching, named by its id.
        case play(String)
        case home, discover, search, downloads, liveTV
        /// The Seerr request queue, while Seerr is connected.
        case requests
        case allLibraries
        case library(String)
        case you(YouShortcut)
        case settings
        /// The Plex Media Server's dashboard for its owner, or what plays on it for anyone else.
        case plexServer
        /// The paired server's page.
        case server
        /// Setting Crucible Server up, offered while this device has none.
        case serverSetup
        case research

        /// The destination's name, the tab's or sidebar entry's own where it has one: `library.3`, `you.watchlist`.
        package var identifier: String {
            switch self {
            case .resume: "resume"
            case .play(let id): "continue.\(id)"
            case .home: "home"
            case .discover: "discover"
            case .search: "search"
            case .downloads: "downloads"
            case .liveTV: "livetv"
            case .requests: "seerr.requests"
            case .allLibraries: "library"
            case .library(let id): "library.\(id)"
            case .you(let shortcut): shortcut.identifier
            case .settings: "you.settings"
            case .plexServer: "plexServer"
            case .server: "crucibleServer"
            case .serverSetup: "crucibleServer.setup"
            case .research: "crucibleServer.sports"
            }
        }

        /// Whether the row is one of the shortcuts Pro adds to the sidebar: a library opened directly, or a page of You.
        /// Everything the tab bar reaches, Settings and Crucible Server stay open to everyone.
        package var isShortcut: Bool {
            switch self {
            case .library, .you: true
            default: false
            }
        }
    }

    /// The title Home leads with, as the sidebar's first row shows it: a still, what a tap does and how much is left.
    package struct Lead: Hashable, Sendable {
        package var id: String
        /// "Resume" for a started title, "Play" for one that is next.
        package var action: String
        package var title: String
        /// "S2 · E4 · 33 min left" for an episode, "2021 · 1 h 12 m left" for a film.
        package var detail: String?
        /// How far in a started title is, from 0 to 1; nil for one not started.
        package var progress: Double?
        package var artPath: String?
        package var spokenLabel: String

        package init(id: String, action: String, title: String, detail: String? = nil, progress: Double? = nil, artPath: String? = nil, spokenLabel: String? = nil) {
            self.id = id
            self.action = action
            self.title = title
            self.detail = detail
            self.progress = progress
            self.artPath = artPath
            self.spokenLabel = spokenLabel ?? "\(action) \(title)"
        }

        /// The lead for `item` as Home's hero describes it.
        package init(item: PlexMetadata, hero: HomeHeroModel) {
            let place = item.mediaType == "episode"
                ? HomeFormat.episodeLine(season: item.parentIndex, episode: item.index, tail: nil)
                : item.year.map(String.init)
            self.init(id: hero.id, action: hero.actionTitle, title: hero.title, detail: HomeFormat.joined([place, hero.trailingText]),
                      progress: hero.progress, artPath: hero.backdropPath, spokenLabel: hero.spokenLabel)
        }
    }

    /// A title of Continue Watching as the sidebar's shelf shows it: its poster, its name and a line short enough for a
    /// quarter of the panel, the episode or a film's year.
    package struct Poster: Hashable, Sendable {
        package var id: String
        package var title: String
        package var subtitle: String?
        package var path: String?
        package var isSeries: Bool

        package init(id: String, title: String, subtitle: String? = nil, path: String? = nil, isSeries: Bool = false) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.path = path
            self.isSeries = isSeries
        }

        /// `item` as Home's poster draws it, with the short line.
        package init(item: PlexMetadata) {
            let card = HomeCardModel(item: item, bucket: .continueWatching, layout: .poster)
            let subtitle = item.mediaType == "episode"
                ? HomeFormat.episodeLine(season: item.parentIndex, episode: item.index, tail: nil)
                : item.year.map(String.init)
            self.init(id: card.id, title: card.title, subtitle: subtitle, path: card.imagePath, isSeries: card.usesSeriesPlaceholder)
        }
    }

    /// Crucible Server as the sidebar's card shows it: an invitation to set it up, or the paired server at a glance.
    package enum Server: Hashable, Sendable {
        case invitation
        case paired(ServerCard)
    }

    /// The colours that mark a row as the service it stands for, as Plex's gold marks a library.
    package enum Brand: String, Hashable, Sendable {
        case plex, youtube, live, downloads, trakt, seerr
    }

    package struct Row: Hashable, Sendable {
        package var destination: Destination
        package var title: String
        package var symbol: String
        package var badge: String?
        /// The row's own picture in place of its symbol, as a library's art: the symbol, in `brand`'s colour, stands in
        /// until it arrives.
        package var artPath: String? = nil
        /// The colour of the row's symbol, for a destination that stands for a service.
        package var brand: Brand? = nil
        /// The line under a poster's title: the episode, or a film's year.
        package var subtitle: String? = nil
        /// Something runs there now, as a download under way.
        package var isLive = false
        /// The row is a Pro shortcut this viewer does not have: it shows a lock, and a tap offers Pro instead of going.
        package var isLocked = false
    }

    package struct Section: Hashable, Sendable {
        package enum Kind: String, Sendable {
            case resume, places, continuing, library, plexServer, you, server
        }

        package var kind: Kind
        /// The heading that folds the section, or nil for the lead and the places at the top, which always show.
        package var title: String?
        package var rows: [Row]
    }

    /// What decides the outline, read while the sidebar is at rest.
    package struct State: Equatable, Sendable {
        /// What Home leads with, or nil while it has nothing to play.
        package var lead: Lead?
        /// The rest of Continue Watching, as Home's posters show it.
        package var continuing: [Poster]
        package var libraries: [LibrarySection]
        package var showsLiveTV: Bool
        /// Whether Seerr is connected, which adds its request queue to the places.
        package var showsRequests: Bool
        /// The Plex server's card, or nil before the app is on one.
        package var plexServer: PlexServerCard?
        /// Crucible Server's card, or nil where it is not offered at all, as in the demo.
        package var server: Server?
        package var activeDownloads: Int
        package var newOnWatchlist: Int
        /// Whether the Pro features work now, the shortcuts among them: Pro, the Pro Week or the demo.
        package var hasShortcuts: Bool
        /// Whether a paired server's Library Research has a row: not in the demo, whose stand-in has none to open.
        package var offersResearch: Bool

        package init(lead: Lead? = nil, continuing: [Poster] = [], libraries: [LibrarySection] = [], showsLiveTV: Bool = false, showsRequests: Bool = false, plexServer: PlexServerCard? = nil, server: Server? = nil, activeDownloads: Int = 0, newOnWatchlist: Int = 0, hasShortcuts: Bool = true,
                     offersResearch: Bool = true) {
            self.lead = lead
            self.continuing = continuing
            self.libraries = libraries
            self.showsLiveTV = showsLiveTV
            self.showsRequests = showsRequests
            self.plexServer = plexServer
            self.server = server
            self.activeDownloads = activeDownloads
            self.newOnWatchlist = newOnWatchlist
            self.hasShortcuts = hasShortcuts
            self.offersResearch = offersResearch
        }
    }

    package var lead: Lead?
    package var plexServer: PlexServerCard?
    package var server: Server?
    package var sections: [Section]

    /// How many posters of Continue Watching the sidebar stands side by side.
    package static let postersAcross = 4

    package init(_ state: State) {
        lead = state.lead
        plexServer = state.plexServer
        server = state.server
        var places = [
            Row(destination: .home, title: String(localized: "Home"), symbol: "house"),
            Row(destination: .discover, title: String(localized: "Discover"), symbol: "binoculars.fill", brand: .trakt),
            Row(destination: .search, title: String(localized: "Search"), symbol: "magnifyingglass"),
            Row(destination: .downloads, title: String(localized: "Downloads"), symbol: "arrow.down.circle",
                badge: state.activeDownloads > 0 ? "\(state.activeDownloads)" : nil, brand: .downloads, isLive: state.activeDownloads > 0),
        ]
        if state.showsRequests {
            places.append(Row(destination: .requests, title: SeerrCopy.requests, symbol: "tray.full", brand: .seerr))
        }
        if state.showsLiveTV {
            places.append(Row(destination: .liveTV, title: LiveTVCopy.title, symbol: "antenna.radiowaves.left.and.right", badge: LiveTVCopy.beta, brand: .live))
        }
        if state.libraries.isEmpty {
            places.insert(Row(destination: .allLibraries, title: String(localized: "Library"), symbol: "rectangle.stack"), at: 1)
        }
        var sections = [Section(kind: .places, title: nil, rows: places)]
        if let lead = state.lead {
            sections.insert(Section(kind: .resume, title: nil, rows: [Row(destination: .resume(lead.id), title: lead.title, symbol: "play.fill")]), at: 0)
        }
        let posters = state.continuing.filter { $0.id != state.lead?.id }.prefix(Self.postersAcross).map { poster in
            Row(destination: .play(poster.id), title: poster.title, symbol: poster.isSeries ? "tv" : "film", artPath: poster.path, subtitle: poster.subtitle)
        }
        if !posters.isEmpty {
            sections.append(Section(kind: .continuing, title: String(localized: "Continue Watching"), rows: Array(posters)))
        }

        if !state.libraries.isEmpty {
            sections.append(Section(kind: .library, title: String(localized: "Library"), rows: state.libraries.map { library in
                Row(destination: .library(library.id), title: library.title, symbol: library.kind == .movie ? "film" : "tv",
                    artPath: library.artPath, brand: .plex)
            }))
        }

        if let plex = state.plexServer {
            sections.append(Section(kind: .plexServer, title: PlexServerCopy.section, rows: [
                Row(destination: .plexServer, title: plex.title, symbol: "server.rack", badge: plex.badge, brand: .plex),
            ]))
        }

        let shortcuts = YouShortcut.allCases.map { shortcut in
            Row(destination: .you(shortcut), title: shortcut.title, symbol: shortcut.symbol,
                badge: shortcut == .watchlist && state.newOnWatchlist > 0 ? WatchlistReleaseCopy.newCount(state.newOnWatchlist) : nil)
        }
        sections.append(Section(kind: .you, title: String(localized: "You"),
                                rows: shortcuts + [Row(destination: .settings, title: String(localized: "Settings"), symbol: "gearshape")]))

        switch state.server {
        case .invitation:
            sections.append(Section(kind: .server, title: CompanionCopy.title, rows: [
                Row(destination: .serverSetup, title: ServerCardCopy.setUp, symbol: "server.rack"),
            ]))
        case .paired(let card):
            let overview = Row(destination: .server, title: card.name.isEmpty ? CompanionCopy.title : card.name, symbol: "server.rack")
            let research = Row(destination: .research, title: SportsCopy.title, symbol: "sportscourt")
            sections.append(Section(kind: .server, title: CompanionCopy.title, rows: state.offersResearch ? [overview, research] : [overview]))
        case nil:
            break
        }

        if !state.hasShortcuts {
            for section in sections.indices {
                for row in sections[section].rows.indices where sections[section].rows[row].destination.isShortcut {
                    sections[section].rows[row].isLocked = true
                }
            }
        }
        self.sections = sections
    }

    package func row(_ identifier: String) -> Row? {
        sections.lazy.flatMap(\.rows).first { $0.destination.identifier == identifier }
    }

    /// Every row by where it goes.
    package var rows: [Destination: Row] {
        Dictionary(sections.flatMap(\.rows).map { ($0.destination, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// The rows that stay where they are from `earlier` to this outline but show something else now: another badge, a
    /// lock that came or went, the lead further in, the server answering differently. A list that keeps a row's cell
    /// draws these again.
    package func redrawn(since earlier: SidebarOutline) -> [Destination] {
        let before = earlier.rows
        return sections.flatMap(\.rows).compactMap { row in
            guard let old = before[row.destination] else { return nil }
            if old != row { return row.destination }
            switch row.destination {
            case .resume: return lead != earlier.lead ? row.destination : nil
            case .server, .serverSetup: return server != earlier.server ? row.destination : nil
            case .plexServer: return plexServer != earlier.plexServer ? row.destination : nil
            default: return nil
            }
        }
    }
}
