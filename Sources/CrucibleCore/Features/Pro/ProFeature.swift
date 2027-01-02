import Foundation

/// What Crucible Pro unlocks, in the order the paywall lists it. Playing, browsing, search, trailers, Trakt and requests are never
/// in this list: they are free for good (Midgar D96).
package enum ProFeature: String, CaseIterable, Sendable {
    case originalFiles
    case severalServers
    case libraryChannels
    case whatToWatch
    case previouslyOn
    case sceneSearch
    case unlimitedDownloads
    case fullStatistics
    case traktCommunity
    case yearInReviewPoster
    case topShelf
    case widget
    case watchTogether
    case manageRequests
    case sportsResearch
    case shortcuts

    package var title: String {
        switch self {
        case .whatToWatch: return WatchCopy.title
        case .previouslyOn: return CompanionCopy.previouslyOn
        case .sceneSearch: return String(localized: "Search by Scene", comment: "Pro feature: type what happens in a film or episode and search names it")
        case .unlimitedDownloads: return String(localized: "Unlimited downloads")
        case .fullStatistics: return String(localized: "Full Statistics")
        case .traktCommunity: return String(localized: "Trakt Community", comment: "Pro feature: comments, reviews and reactions from Trakt on every title")
        case .yearInReviewPoster: return String(localized: "Year in Review poster")
        case .topShelf: return String(localized: "Top Shelf")
        case .widget: return String(localized: "Home Screen Widget", comment: "Pro feature: Continue Watching as a widget on the Home Screen, the Lock Screen and the desktop")
        case .manageRequests: return String(localized: "Manage Requests", comment: "Pro feature: approve and decline Seerr requests")
        case .sportsResearch: return SportsCopy.title
        case .shortcuts: return String(localized: "Sidebar Shortcuts", comment: "Pro feature: the sidebar's direct rows to each library and to the pages of You")
        case .libraryChannels: return LibraryChannelCopy.setting
        case .severalServers: return String(localized: "Several Servers in One Home", comment: "Pro feature: Plex, Jellyfin and Emby servers shown as one library")
        case .watchTogether: return TogetherCopy.title
        case .originalFiles: return String(localized: "Original Files", comment: "Pro feature and setting: files the system player cannot play are opened on this device instead of being converted by the server")
        }
    }

    package var summary: String {
        switch self {
        case .whatToWatch: return String(localized: "Say what you feel like and get picks from your own library, with a reason for each.", comment: "Pro feature summary for What to Watch")
        case .previouslyOn: return String(localized: "A recap of your last episodes, written before you press play.", comment: "Pro feature summary for Previously On")
        case .sceneSearch: return String(localized: "Type what you remember, a scene, a line or a face, and search finds the film or the episode.", comment: "Pro feature summary for Search by Scene")
        case .unlimitedDownloads: return String(localized: "Download whole seasons, queue as many titles as you like and keep the next episodes ready.")
        case .fullStatistics: return String(localized: "Every range, the library filter, patterns, binges and taste, built from your own watch history and, with Trakt connected, everything you watch elsewhere.", comment: "Pro feature summary for Full Statistics")
        case .traktCommunity: return String(localized: "Every review and comment on a title with its replies, what people loved and didn't, who's watching right now, and the members behind them to follow.", comment: "Pro feature summary for Trakt Community")
        case .yearInReviewPoster: return String(localized: "Preview and share your year as a Story or Square poster.")
        case .topShelf: return String(localized: "Continue Watching and Up Next on the Apple TV Home screen.")
        case .widget: return String(localized: "What you are watching on your Home Screen and Lock Screen. One tap and it plays.", comment: "Pro feature summary for the Home Screen Widget")
        case .manageRequests: return String(localized: "Approve, decline and retry everyone's Seerr requests from the couch.", comment: "Pro feature summary for managing Seerr requests")
        case .shortcuts: return String(localized: "Swipe Home aside and go straight to any library, your watchlist, your history, your statistics or your playlists.", comment: "Pro feature summary for Sidebar Shortcuts")
        case .libraryChannels: return String(localized: "Your shows, decades and genres in the TV guide, each always on. Switch on and something you own is playing.", comment: "Pro feature summary for Channels from Your Library")
        case .severalServers: return String(localized: "Plex, Jellyfin and Emby side by side: one Home, one search, and what you watched is the same on all of them.", comment: "Pro feature summary for Several Servers in One Home")
        case .watchTogether: return String(localized: "Start a film for everyone, each at home on their own device, and a pause is a pause for all. Joining is free.", comment: "Pro feature summary for Watch Together")
        case .originalFiles: return String(localized: "MKV, DTS, TrueHD and Blu-ray subtitles open right here with the picture untouched. Your server sends the file and converts nothing.", comment: "Pro feature summary for Original Files")
        case .sportsResearch: return String(localized: "Your own model looks up the videos Plex has no agent for, sports, adult or anything else, and gives each a real title, date, people and poster.", comment: "Pro feature summary for Library Research")
        }
    }

    package var symbol: String {
        switch self {
        case .whatToWatch: return "wand.and.stars"
        case .previouslyOn: return "text.quote"
        case .sceneSearch: return "sparkle.magnifyingglass"
        case .unlimitedDownloads: return "arrow.down.circle"
        case .fullStatistics: return "chart.bar.xaxis"
        case .traktCommunity: return "bubble.left.and.text.bubble.right"
        case .yearInReviewPoster: return "sparkles.rectangle.stack"
        case .topShelf: return "tv"
        case .widget: return "widget.small"
        case .manageRequests: return "tray.full"
        case .sportsResearch: return "sportscourt"
        case .shortcuts: return "sidebar.leading"
        case .libraryChannels: return "sparkles.tv"
        case .severalServers: return "server.rack"
        case .watchTogether: return TogetherCopy.symbol
        case .originalFiles: return "film.stack"
        }
    }

    /// The features worth showing on the current platform: downloads exist only on the iPhone and Top Shelf only on Apple TV.
    /// Managing requests shows only to someone who approves requests on a connected Seerr, or who reached for it.
    /// What to Watch, Previously On and Search by Scene show where Crucible has its hosted AI, which a source build and the demo do not.
    /// Sports Research shows to someone paired with a Crucible Server, which it runs on. Trakt Community shows while Trakt is connected.
    /// Sidebar Shortcuts show where Crucible has its own sidebar over Home, which the app that has one says. Watch Together shows to someone
    /// with a server that keeps groups. Original Files show in an app that carries the engine, unless every server is an Emby server, whose films it opens for everybody, and the widget
    /// where there is a Home Screen to put it on.
    package static func listed(isTV: Bool = AppPlatform.isTV, includingRequests: Bool = false, includingHosted: Bool = HostedBrain.isAvailable, includingServer: Bool = CompanionStore.load() != nil, includingTrakt: Bool = TraktAccount.isLinked, includingShortcuts: Bool = false, includingGroups: Bool = Together.isOffered, includingEngine: Bool = OriginalFiles.isOffered, includingWidget: Bool = AppPlatform.hasWidgets) -> [ProFeature] {
        allCases.filter { feature in
            switch feature {
            case .whatToWatch, .previouslyOn, .sceneSearch: return includingHosted
            case .unlimitedDownloads: return !isTV
            case .topShelf: return isTV
            case .widget: return includingWidget
            case .fullStatistics, .yearInReviewPoster, .severalServers, .libraryChannels: return true
            case .manageRequests: return includingRequests
            case .sportsResearch: return includingServer
            case .traktCommunity: return includingTrakt
            case .shortcuts: return includingShortcuts && !isTV
            case .watchTogether: return includingGroups
            case .originalFiles: return includingEngine
            }
        }
    }
}
