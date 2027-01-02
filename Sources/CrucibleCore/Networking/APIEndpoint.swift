import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

package enum PlexEndpoint: Sendable {
    case requestPin(strong: Bool)
    case checkPin(pinId: Int)
    case resources

    case identity
    /// The server's root, which says what operating system it runs on.
    case serverRoot
    case sections
    case sectionItems(sectionId: String, sort: String? = nil, genre: String? = nil, start: Int = 0, size: Int = 50, unwatched: Bool = false, inProgress: Bool = false, actor: String? = nil, filters: [String: String] = [:])
    /// The titles of a library with what the For You order reads of them and little else. `filters` narrows them as it narrows
    /// `sectionItems`.
    case sectionCatalogue(sectionId: String, filters: [URLQueryItem] = [], start: Int = 0, size: Int = 2000)
    /// The titles of a library with what the viewer did with them and what the sites that know them call them, and little else.
    case belongings(sectionId: String, type: Int?, filters: [URLQueryItem] = [], start: Int = 0, size: Int = 1000)
    /// The same of these titles, whichever library they are in.
    case belongingsOf(ratingKeys: [String])
    /// These titles of a library as `sectionItems` lists them, in no order of theirs.
    case sectionTitles(sectionId: String, ratingKeys: [String])
    /// Every episode of a show with no more than a channel needs to lay its programme out: names, numbers and lengths.
    case showReels(sectionId: String, showKey: String)
    /// What a guide says about the titles that air, a whole screen of them in one answer: `type` is 1 for films, 4 for episodes.
    case airingTitles(sectionId: String, type: Int, ratingKeys: [String])
    case sectionGenres(sectionId: String)
    case sectionFacet(sectionId: String, facet: String)
    case sectionFirstCharacter(sectionId: String)
    case sectionFolder(sectionId: String)
    case sectionCollections(sectionId: String, start: Int = 0, size: Int = 200)
    case collectionItems(ratingKey: String, start: Int = 0, size: Int = 200)
    case createCollection(title: String, sectionId: String, type: Int, uri: String)
    case addToCollection(ratingKey: String, uri: String)
    case folderPath(String)
    case metadata(ratingKey: String)
    /// Several items at once, without the extras, markers and related hubs `metadata` asks for.
    case items(ratingKeys: [String])
    case children(ratingKey: String)
    case hubs(count: Int = 20)
    case sectionHubs(sectionId: String)
    case onDeck
    case removeFromContinueWatching(ratingKey: String)
    case recentlyAdded(start: Int = 0, size: Int = 50)
    case search(query: String)
    case serverSessions
    case watchlist(start: Int = 0, size: Int = 100)
    case catalogMetadata(key: String)
    case catalogChildren(key: String, start: Int = 0)
    /// A person's profile in Plex's catalogue, by the `tagKey` a cast or crew entry carries.
    case catalogPerson(key: String)
    /// A person's whole filmography in Plex's catalogue, grouped by the department of each credit.
    case catalogPersonCredits(key: String)
    /// The titles Plex's catalogue leads a person's page with.
    case catalogPersonKnownFor(key: String)
    case addToWatchlist(guid: String)
    case removeFromWatchlist(guid: String)
    case searchSubtitles(ratingKey: String, language: String, hearingImpaired: Bool, forced: Bool)
    case downloadSubtitle(ratingKey: String, query: [URLQueryItem])

    case playlists
    case playlistItems(ratingKey: String, start: Int = 0, size: Int = 200)
    case createPlaylist(title: String, uri: String)
    case addToPlaylist(ratingKey: String, uri: String)
    case removeFromPlaylist(ratingKey: String, playlistItemID: Int)
    case movePlaylistItem(ratingKey: String, playlistItemID: Int, after: Int?)
    case describePlaylist(ratingKey: String, summary: String)
    case deletePlaylist(ratingKey: String)

    case scrobble(ratingKey: String)
    case unscrobble(ratingKey: String)
    case rate(ratingKey: String, rating: Int)
    /// What the viewer did with a title elsewhere, told at once with the day it happened, which a Plex server has no question for.
    case settle(ratingKey: String, views: Int?, viewedAt: Int?, place: Int?, rating: Int?)
    case timeline(ratingKey: String, state: String, timeMs: Int, durationMs: Int)
    case progress(ratingKey: String, timeMs: Int)
    case history(start: Int = 0, size: Int = 50, sort: String? = "viewedAt:desc")
    case sectionHistory(sectionId: String, size: Int = 100)

    /// The sound and the subtitle a part plays with, which is where the transcoder takes them from; 0 is no subtitle.
    case selectStreams(partID: Int, audio: Int?, subtitle: Int)
    case stopTranscode(session: String)
    case pingTranscode(session: String)

    case scanSection(sectionId: String, force: Bool)
    case analyzeSection(sectionId: String)
    case emptyTrash(sectionId: String)
    case refreshItem(ratingKey: String)
    case analyzeItem(ratingKey: String)
    case matches(ratingKey: String, title: String?, year: Int?)
    case match(ratingKey: String, guid: String, name: String, year: Int?)
    case unmatch(ratingKey: String)
    case editFields(sectionId: String, ratingKey: String, type: Int, values: [String: String])
    /// The whole list of labels the item keeps, in the order it is sent; Plex replaces the ones there.
    case setLabels(sectionId: String, ratingKey: String, type: Int, labels: [String])
    case artwork(ratingKey: String, kind: ArtworkKind)
    case selectArtwork(ratingKey: String, kind: ArtworkKind, url: String)
    case deleteItem(ratingKey: String)
    /// Folds `others` into `ratingKey` as further versions of one title.
    case mergeItems(ratingKey: String, others: [String])
    /// Parts a title's versions into a title each.
    case splitItem(ratingKey: String)
    /// Deletes one version's files of a title that has more than one.
    case deleteMedia(ratingKey: String, mediaId: Int)
    case terminateSession(sessionId: String, reason: String)
    case activities
    case cancelActivity(uuid: String)
    case updaterStatus
    case updaterCheck
    case updaterApply
    case resourceStatistics
    case deleteHistoryEntry(historyId: String)
    case itemPreferences(ratingKey: String)
    case setItemPreferences(ratingKey: String, values: [String: String])
    case eventSource
    case homeUsers
    case switchHomeUser(uuid: String, pin: String?)
    case account
    /// Plex's free live channels and their guide, on its live TV service.
    case liveTVProvider
    case liveTVChannels
    case liveTVGrid(channelGridKey: String, date: String)
    /// The tuners the server records with, and their guide through the server's own EPG provider.
    case dvrs
    case dvrChannels(provider: String)
    case dvrGrid(provider: String, channelGridKey: String, date: String)
    case tuneChannel(dvrKey: String, channel: String)
    case recordingRules
    case scheduledRecordings
    case recordingTemplate(guid: String)
    case createRecording(query: [URLQueryItem])
    case deleteRecordingRule(key: String)
    case cancelRecording(operationID: String)

    var isPlexTV: Bool {
        switch self {
        case .requestPin, .checkPin, .resources, .watchlist, .catalogMetadata, .catalogChildren, .catalogPerson, .catalogPersonCredits, .catalogPersonKnownFor, .addToWatchlist, .removeFromWatchlist, .homeUsers, .switchHomeUser, .account,
             .liveTVProvider, .liveTVChannels, .liveTVGrid: return true
        default: return false
        }
    }

    static var plexTVBaseURL: URL { PlexTVHost.clients }

    /// What a guide has no use for in a title's row, which is most of the row.
    private static let reelElements = "Media,Image,UltraBlurColors,Guid,Writer,Country,Rating,Field,Label,Role,Director"
    private static let reelFields = "summary,tagline,art,thumb,guid,slug,theme,key,chapterSource,primaryExtraKey,grandparentArt,grandparentGuid,grandparentKey,"
        + "grandparentSlug,grandparentTheme,grandparentThumb,parentGuid,parentKey,parentThumb,parentTitle,addedAt,updatedAt,originallyAvailableAt"

    /// What says nothing of whether two titles are the same one or what its viewer did with it.
    private static let belongingElements = "Image,UltraBlurColors,Writer,Country,Rating,Field,Label,Role,Director,Genre,Collection"
    private static let belongingFields = "summary,tagline,art,thumb,slug,theme,chapterSource,primaryExtraKey,grandparentArt,grandparentKey,"
        + "grandparentSlug,grandparentTheme,grandparentThumb,parentKey,parentThumb,parentTitle,addedAt,updatedAt"
    private static let onlyBelongings = [
        URLQueryItem(name: "includeGuids", value: "1"),
        URLQueryItem(name: "excludeElements", value: belongingElements),
        URLQueryItem(name: "excludeFields", value: belongingFields),
    ]

    /// The most children Plex's catalogue lists in one page; it takes the page only as headers and pages of 20 otherwise.
    static let catalogPageSize = 300

    /// The most titles a person's Known For row asks Plex's catalogue for.
    static let knownForPageSize = 20

    /// A catalogue id as one path segment: anything but its letters and digits is escaped, so a key can never climb the path.
    static func pathSegment(_ key: String) -> String {
        key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key
    }

    /// The plex.tv host an account-level endpoint lives on.
    var plexTVHost: URL {
        switch self {
        case .watchlist, .addToWatchlist, .removeFromWatchlist, .catalogMetadata, .catalogPerson, .catalogPersonCredits, .catalogPersonKnownFor:
            return PlexTVHost.discover
        case .catalogChildren: return PlexTVHost.metadata
        case .account: return PlexTVHost.account
        case .liveTVProvider, .liveTVChannels, .liveTVGrid: return PlexTVHost.liveTV
        default: return Self.plexTVBaseURL
        }
    }

    package var timeout: TimeInterval {
        switch self {
        case .scrobble, .unscrobble, .rate, .timeline, .progress, .selectStreams, .stopTranscode, .pingTranscode, .addToPlaylist, .removeFromPlaylist, .movePlaylistItem, .describePlaylist,
             .deletePlaylist, .settle,
             .removeFromContinueWatching:
            return 10
        case .searchSubtitles, .downloadSubtitle, .matches, .tuneChannel, .belongings:
            return 60
        case .dvrGrid, .liveTVGrid, .liveTVChannels, .dvrChannels:
            return 30
        case .eventSource:
            return ServerEventStream.idleTimeout
        default:
            return 15
        }
    }

    var method: String {
        switch self {
        case .analyzeSection, .emptyTrash, .refreshItem, .analyzeItem, .match, .unmatch, .editFields, .selectArtwork,
             .updaterCheck, .updaterApply, .setItemPreferences, .setLabels, .mergeItems, .splitItem, .selectStreams:
            return "PUT"
        case .deleteItem, .deleteMedia, .cancelActivity, .deleteHistoryEntry, .deleteRecordingRule, .cancelRecording:
            return "DELETE"
        case .requestPin, .switchHomeUser:
            return "POST"
        case .stopTranscode, .removeFromPlaylist, .deletePlaylist:
            return "DELETE"
        case .rate, .addToPlaylist, .movePlaylistItem, .describePlaylist, .downloadSubtitle, .addToWatchlist, .removeFromWatchlist, .removeFromContinueWatching, .addToCollection, .settle:
            return "PUT"
        case .createPlaylist, .createCollection, .tuneChannel, .createRecording:
            return "POST"
        default:
            return "GET"
        }
    }

    package var path: String {
        switch self {
        case .requestPin:
            return "/api/v2/pins"
        case .checkPin(let pinId):
            return "/api/v2/pins/\(pinId)"
        case .resources:
            return "/api/v2/resources"
        case .identity:
            return "/identity"
        case .serverRoot:
            return "/"
        case .sections:
            return "/library/sections"
        case .sectionFolder(let sectionId):
            return "/library/sections/\(sectionId)/folder"
        case .folderPath(let path):
            return path
        case .sectionItems(let sectionId, _, _, _, _, _, _, _, _):
            return "/library/sections/\(sectionId)/all"
        case .sectionCatalogue(let sectionId, _, _, _), .belongings(let sectionId, _, _, _, _), .sectionTitles(let sectionId, _), .showReels(let sectionId, _), .airingTitles(let sectionId, _, _):
            return "/library/sections/\(sectionId)/all"
        case .sectionFirstCharacter(let sectionId):
            return "/library/sections/\(sectionId)/firstCharacter"
        case .sectionGenres(let sectionId):
            return "/library/sections/\(sectionId)/genre"
        case .sectionFacet(let sectionId, let facet):
            return "/library/sections/\(sectionId)/\(facet)"
        case .metadata(let ratingKey):
            return "/library/metadata/\(ratingKey)"
        case .items(let ratingKeys), .belongingsOf(let ratingKeys):
            return "/library/metadata/\(ratingKeys.joined(separator: ","))"
        case .children(let ratingKey):
            return "/library/metadata/\(ratingKey)/children"
        case .hubs:
            return "/hubs"
        case .sectionHubs(let sectionId):
            return "/hubs/sections/\(sectionId)"
        case .onDeck:
            return "/library/onDeck"
        case .removeFromContinueWatching:
            return "/actions/removeFromContinueWatching"
        case .recentlyAdded:
            return "/library/recentlyAdded"
        case .search:
            return "/hubs/search"
        case .serverSessions:
            return "/status/sessions"
        case .watchlist:
            return "/library/sections/watchlist/all"
        case .catalogMetadata(let key):
            return "/library/metadata/\(key)"
        case .catalogChildren(let key, _):
            return "/library/metadata/\(key)/children"
        case .catalogPerson(let key):
            return "/library/people/\(Self.pathSegment(key))"
        case .catalogPersonCredits(let key):
            return "/library/people/\(Self.pathSegment(key))/credits"
        case .catalogPersonKnownFor(let key):
            return "/library/people/\(Self.pathSegment(key))/person_known_for"
        case .addToWatchlist:
            return "/actions/addToWatchlist"
        case .removeFromWatchlist:
            return "/actions/removeFromWatchlist"
        case .searchSubtitles(let ratingKey, _, _, _), .downloadSubtitle(let ratingKey, _):
            return "/library/metadata/\(ratingKey)/subtitles"
        case .sectionCollections(let sectionId, _, _):
            return "/library/sections/\(sectionId)/collections"
        case .collectionItems(let ratingKey, _, _):
            return "/library/collections/\(ratingKey)/children"
        case .createCollection:
            return "/library/collections"
        case .addToCollection(let ratingKey, _):
            return "/library/collections/\(ratingKey)/items"
        case .playlists, .createPlaylist:
            return "/playlists"
        case .playlistItems(let ratingKey, _, _), .addToPlaylist(let ratingKey, _):
            return "/playlists/\(ratingKey)/items"
        case .removeFromPlaylist(let ratingKey, let playlistItemID):
            return "/playlists/\(ratingKey)/items/\(playlistItemID)"
        case .movePlaylistItem(let ratingKey, let playlistItemID, _):
            return "/playlists/\(ratingKey)/items/\(playlistItemID)/move"
        case .deletePlaylist(let ratingKey), .describePlaylist(let ratingKey, _):
            return "/playlists/\(ratingKey)"
        case .scrobble:
            return "/:/scrobble"
        case .unscrobble:
            return "/:/unscrobble"
        case .rate:
            return "/:/rate"
        case .settle:
            return "/:/settle"
        case .timeline:
            return "/:/timeline"
        case .progress:
            return "/:/progress"
        case .history, .sectionHistory:
            return "/status/sessions/history/all"
        case .selectStreams(let partID, _, _):
            return "/library/parts/\(partID)"
        case .stopTranscode:
            return "/video/:/transcode/universal/stop"
        case .pingTranscode:
            return "/video/:/transcode/universal/ping"
        case .scanSection(let sectionId, _):
            return "/library/sections/\(sectionId)/refresh"
        case .analyzeSection(let sectionId):
            return "/library/sections/\(sectionId)/analyze"
        case .emptyTrash(let sectionId):
            return "/library/sections/\(sectionId)/emptyTrash"
        case .refreshItem(let ratingKey):
            return "/library/metadata/\(ratingKey)/refresh"
        case .analyzeItem(let ratingKey):
            return "/library/metadata/\(ratingKey)/analyze"
        case .matches(let ratingKey, _, _):
            return "/library/metadata/\(ratingKey)/matches"
        case .match(let ratingKey, _, _, _):
            return "/library/metadata/\(ratingKey)/match"
        case .unmatch(let ratingKey):
            return "/library/metadata/\(ratingKey)/unmatch"
        case .editFields(let sectionId, _, _, _), .setLabels(let sectionId, _, _, _):
            return "/library/sections/\(sectionId)/all"
        case .artwork(let ratingKey, let kind):
            return "/library/metadata/\(ratingKey)/\(kind.listPath)"
        case .selectArtwork(let ratingKey, let kind, _):
            return "/library/metadata/\(ratingKey)/\(kind.selectPath)"
        case .deleteItem(let ratingKey):
            return "/library/metadata/\(ratingKey)"
        case .mergeItems(let ratingKey, _):
            return "/library/metadata/\(ratingKey)/merge"
        case .splitItem(let ratingKey):
            return "/library/metadata/\(ratingKey)/split"
        case .deleteMedia(let ratingKey, let mediaId):
            return "/library/metadata/\(ratingKey)/media/\(mediaId)"
        case .terminateSession:
            return "/status/sessions/terminate"
        case .activities:
            return "/activities"
        case .cancelActivity(let uuid):
            return "/activities/\(uuid)"
        case .updaterStatus:
            return "/updater/status"
        case .updaterCheck:
            return "/updater/check"
        case .updaterApply:
            return "/updater/apply"
        case .resourceStatistics:
            return "/statistics/resources"
        case .deleteHistoryEntry(let historyId):
            return "/status/sessions/history/\(historyId)"
        case .itemPreferences(let ratingKey):
            return "/library/metadata/\(ratingKey)"
        case .setItemPreferences(let ratingKey, _):
            return "/library/metadata/\(ratingKey)/prefs"
        case .eventSource:
            return "/:/eventsource/notifications"
        case .homeUsers:
            return "/api/v2/home/users"
        case .switchHomeUser(let uuid, _):
            return "/api/v2/home/users/\(uuid)/switch"
        case .account:
            return "/api/v2/user"
        case .liveTVProvider:
            return "/"
        case .liveTVChannels:
            return "/lineups/plex/channels"
        case .liveTVGrid:
            return "/grid"
        case .dvrs:
            return "/livetv/dvrs"
        case .dvrChannels(let provider):
            return "/\(provider)/lineups/dvr/channels"
        case .dvrGrid(let provider, _, _):
            return "/\(provider)/grid"
        case .tuneChannel(let dvrKey, let channel):
            return "/livetv/dvrs/\(dvrKey)/channels/\(channel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? channel)/tune"
        case .recordingRules, .createRecording:
            return "/media/subscriptions"
        case .scheduledRecordings:
            return "/media/subscriptions/scheduled"
        case .recordingTemplate:
            return "/media/subscriptions/template"
        case .deleteRecordingRule(let key):
            return "/media/subscriptions/\(key)"
        case .cancelRecording(let operationID):
            return "/media/grabbers/operations/\(operationID)"
        }
    }

    /// The timeline time the server accepts: a stream can run a moment past the duration the library records, and the
    /// server refuses every report beyond it, the one that finishes the item included.
    static func timelineTime(_ timeMs: Int, durationMs: Int) -> Int {
        durationMs > 0 ? min(timeMs, durationMs) : timeMs
    }

    package var queryItems: [URLQueryItem]? {
        switch self {
        case .catalogPersonKnownFor:
            return [URLQueryItem(name: "includeMeta", value: "1")]
        case .metadata:
            return [
                URLQueryItem(name: "includeGuids", value: "1"),
                URLQueryItem(name: "includeMarkers", value: "1"),
                URLQueryItem(name: "includeChapters", value: "1"),
                URLQueryItem(name: "includeRelated", value: "1"),
                URLQueryItem(name: "includeRelatedCount", value: "10"),
                URLQueryItem(name: "includeExtras", value: "1"),
            ]
        case .resources:
            return [
                URLQueryItem(name: "includeHttps", value: "1"),
                URLQueryItem(name: "includeRelay", value: "1"),
            ]
        case .sectionItems(_, let sort, let genre, let start, let size, let unwatched, let inProgress, let actor, let filters):
            var items = [
                URLQueryItem(name: "X-Plex-Container-Start", value: "\(start)"),
                URLQueryItem(name: "X-Plex-Container-Size", value: "\(size)"),
            ]
            if let sort { items.append(URLQueryItem(name: "sort", value: sort)) }
            if let genre { items.append(URLQueryItem(name: "genre", value: genre)) }
            if unwatched { items.append(URLQueryItem(name: "unwatched", value: "1")) }
            if inProgress { items.append(URLQueryItem(name: "inProgress", value: "1")) }
            if let actor { items.append(URLQueryItem(name: "actor", value: actor)) }
            for (name, value) in filters.sorted(by: { $0.key < $1.key }) { items.append(URLQueryItem(name: name, value: value)) }
            return items
        case .sectionCatalogue(_, let filters, let start, let size):
            return filters + [
                URLQueryItem(name: "excludeElements", value: "Media,Image,UltraBlurColors,Guid,Writer,Country,Rating,Field,Label"),
                URLQueryItem(name: "excludeFields", value: "summary,tagline,art,thumb,guid,slug,theme,key,chapterSource,primaryExtraKey"),
                URLQueryItem(name: "X-Plex-Container-Start", value: "\(start)"),
                URLQueryItem(name: "X-Plex-Container-Size", value: "\(size)"),
            ]
        case .belongings(_, let type, let filters, let start, let size):
            return (type.map { [URLQueryItem(name: "type", value: "\($0)")] } ?? []) + filters + Self.onlyBelongings + [
                URLQueryItem(name: "X-Plex-Container-Start", value: "\(start)"),
                URLQueryItem(name: "X-Plex-Container-Size", value: "\(size)"),
            ]
        case .belongingsOf:
            return Self.onlyBelongings
        case .sectionTitles(_, let ratingKeys):
            return [
                URLQueryItem(name: "id", value: ratingKeys.joined(separator: ",")),
                URLQueryItem(name: "X-Plex-Container-Start", value: "0"),
                URLQueryItem(name: "X-Plex-Container-Size", value: "\(ratingKeys.count)"),
            ]
        case .showReels(_, let showKey):
            return [
                URLQueryItem(name: "type", value: "4"),
                URLQueryItem(name: "show.id", value: showKey),
                URLQueryItem(name: "excludeElements", value: Self.reelElements),
                URLQueryItem(name: "excludeFields", value: Self.reelFields),
                URLQueryItem(name: "X-Plex-Container-Start", value: "0"),
                URLQueryItem(name: "X-Plex-Container-Size", value: "5000"),
            ]
        case .airingTitles(_, let type, let ratingKeys):
            return [
                URLQueryItem(name: "type", value: "\(type)"),
                URLQueryItem(name: "id", value: ratingKeys.joined(separator: ",")),
                URLQueryItem(name: "excludeElements", value: Self.reelElements),
                URLQueryItem(name: "excludeFields", value: "tagline,art,guid,slug,theme,chapterSource"),
                URLQueryItem(name: "X-Plex-Container-Start", value: "0"),
                URLQueryItem(name: "X-Plex-Container-Size", value: "\(ratingKeys.count)"),
            ]
        case .sectionCollections(_, let start, let size), .collectionItems(_, let start, let size), .playlistItems(_, let start, let size):
            return [
                URLQueryItem(name: "X-Plex-Container-Start", value: "\(start)"),
                URLQueryItem(name: "X-Plex-Container-Size", value: "\(size)"),
            ]
        case .searchSubtitles(_, let language, let hearingImpaired, let forced):
            return [
                URLQueryItem(name: "language", value: language),
                URLQueryItem(name: "hearingImpaired", value: hearingImpaired ? "1" : "0"),
                URLQueryItem(name: "forced", value: forced ? "1" : "0"),
            ]
        case .downloadSubtitle(_, let query):
            return query
        case .watchlist(let start, let size):
            return [
                URLQueryItem(name: "X-Plex-Container-Start", value: "\(start)"),
                URLQueryItem(name: "X-Plex-Container-Size", value: "\(size)"),
            ]
        case .addToWatchlist(let guid), .removeFromWatchlist(let guid):
            return [URLQueryItem(name: "ratingKey", value: WatchlistService.discoverKey(fromGuid: guid) ?? guid)]
        case .removeFromContinueWatching(let ratingKey):
            return [URLQueryItem(name: "ratingKey", value: ratingKey)]
        case .playlists:
            return [URLQueryItem(name: "playlistType", value: "video")]
        case .createPlaylist(let title, let uri):
            return [
                URLQueryItem(name: "type", value: "video"),
                URLQueryItem(name: "title", value: title),
                URLQueryItem(name: "smart", value: "0"),
                URLQueryItem(name: "uri", value: uri),
            ]
        case .createCollection(let title, let sectionId, let type, let uri):
            return [
                URLQueryItem(name: "type", value: "\(type)"),
                URLQueryItem(name: "title", value: title),
                URLQueryItem(name: "smart", value: "0"),
                URLQueryItem(name: "sectionId", value: sectionId),
                URLQueryItem(name: "uri", value: uri),
            ]
        case .describePlaylist(_, let summary):
            return [URLQueryItem(name: "summary", value: summary)]
        case .addToPlaylist(_, let uri), .addToCollection(_, let uri):
            return [URLQueryItem(name: "uri", value: uri)]
        case .movePlaylistItem(_, _, let after):
            return after.map { [URLQueryItem(name: "after", value: "\($0)")] }
        case .hubs(let count):
            return [URLQueryItem(name: "count", value: "\(count)")]
        case .recentlyAdded(let start, let size):
            return [
                URLQueryItem(name: "X-Plex-Container-Start", value: "\(start)"),
                URLQueryItem(name: "X-Plex-Container-Size", value: "\(size)"),
            ]
        case .search(let query):
            return [
                URLQueryItem(name: "query", value: query),
                URLQueryItem(name: "includeCollections", value: "0"),
                URLQueryItem(name: "includeExternalMedia", value: "0"),
                URLQueryItem(name: "includeGuids", value: "1"),
            ]
        case .scrobble(let ratingKey):
            return [
                URLQueryItem(name: "identifier", value: "com.plexapp.plugins.library"),
                URLQueryItem(name: "key", value: ratingKey),
            ]
        case .unscrobble(let ratingKey):
            return [
                URLQueryItem(name: "identifier", value: "com.plexapp.plugins.library"),
                URLQueryItem(name: "key", value: ratingKey),
            ]
        case .rate(let ratingKey, let rating):
            return [
                URLQueryItem(name: "identifier", value: "com.plexapp.plugins.library"),
                URLQueryItem(name: "key", value: ratingKey),
                URLQueryItem(name: "rating", value: "\(rating)"),
            ]
        case .settle(let ratingKey, let views, let viewedAt, let place, let rating):
            let told = [("views", views), ("viewedAt", viewedAt), ("time", place), ("rating", rating)]
            return [URLQueryItem(name: "key", value: ratingKey)] + told.compactMap { name, value in value.map { URLQueryItem(name: name, value: "\($0)") } }
        case .timeline(let ratingKey, let state, let timeMs, let durationMs):
            return [
                URLQueryItem(name: "ratingKey", value: ratingKey),
                URLQueryItem(name: "key", value: "/library/metadata/\(ratingKey)"),
                URLQueryItem(name: "state", value: state),
                URLQueryItem(name: "time", value: "\(Self.timelineTime(timeMs, durationMs: durationMs))"),
                URLQueryItem(name: "duration", value: "\(durationMs)"),
            ]
        case .progress(let ratingKey, let timeMs):
            return [
                URLQueryItem(name: "identifier", value: "com.plexapp.plugins.library"),
                URLQueryItem(name: "key", value: ratingKey),
                URLQueryItem(name: "state", value: "stopped"),
                URLQueryItem(name: "time", value: "\(timeMs)"),
            ]
        case .history(let start, let size, let sort):
            var items = [
                URLQueryItem(name: "X-Plex-Container-Start", value: "\(start)"),
                URLQueryItem(name: "X-Plex-Container-Size", value: "\(size)"),
            ]
            if let sort { items.append(URLQueryItem(name: "sort", value: sort)) }
            return items
        case .sectionHistory(let sectionId, let size):
            return [
                URLQueryItem(name: "librarySectionID", value: sectionId),
                URLQueryItem(name: "sort", value: "viewedAt:desc"),
                URLQueryItem(name: "X-Plex-Container-Start", value: "0"),
                URLQueryItem(name: "X-Plex-Container-Size", value: "\(size)"),
            ]
        case .selectStreams(_, let audio, let subtitle):
            return [URLQueryItem(name: "allParts", value: "1"), URLQueryItem(name: "subtitleStreamID", value: "\(subtitle)")]
                + (audio.map { [URLQueryItem(name: "audioStreamID", value: "\($0)")] } ?? [])
        case .stopTranscode(let session):
            return [URLQueryItem(name: "session", value: session)]
        case .scanSection(_, let force):
            return force ? [URLQueryItem(name: "force", value: "1")] : nil
        case .matches(_, let title, let year):
            var items = [URLQueryItem(name: "manual", value: "1")]
            if let title, !title.isEmpty { items.append(URLQueryItem(name: "title", value: title)) }
            if let year { items.append(URLQueryItem(name: "year", value: "\(year)")) }
            return items
        case .match(_, let guid, let name, let year):
            var items = [URLQueryItem(name: "guid", value: guid), URLQueryItem(name: "name", value: name)]
            if let year { items.append(URLQueryItem(name: "year", value: "\(year)")) }
            return items
        case .editFields(_, let ratingKey, let type, let values):
            return [URLQueryItem(name: "type", value: "\(type)"), URLQueryItem(name: "id", value: ratingKey)]
                + values.sorted { $0.key < $1.key }.flatMap { field, value in
                    [URLQueryItem(name: "\(field).value", value: value), URLQueryItem(name: "\(field).locked", value: "1")]
                }
        case .selectArtwork(_, _, let url):
            return [URLQueryItem(name: "url", value: url)]
        case .mergeItems(_, let others):
            return [URLQueryItem(name: "ids", value: others.joined(separator: ","))]
        case .setLabels(_, let ratingKey, let type, let labels):
            return [URLQueryItem(name: "type", value: "\(type)"), URLQueryItem(name: "id", value: ratingKey)]
                + labels.enumerated().flatMap { index, label in
                    [URLQueryItem(name: "label[\(index)].tag.tag", value: label)]
                }
                + [URLQueryItem(name: "label.locked", value: "1")]
        case .terminateSession(let sessionId, let reason):
            return [URLQueryItem(name: "sessionId", value: sessionId), URLQueryItem(name: "reason", value: reason)]
        case .updaterCheck:
            return [URLQueryItem(name: "download", value: "0")]
        case .updaterApply:
            return [URLQueryItem(name: "tonight", value: "0"), URLQueryItem(name: "skip", value: "0")]
        case .resourceStatistics:
            return [URLQueryItem(name: "timespan", value: "6")]
        case .itemPreferences:
            return [URLQueryItem(name: "includePreferences", value: "1")]
        case .eventSource:
            return [URLQueryItem(name: "filters", value: ServerEventStream.filters)]
        case .setItemPreferences(_, let values):
            return values.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        case .pingTranscode(let session):
            return [URLQueryItem(name: "session", value: session)]
        case .liveTVGrid(let key, let date), .dvrGrid(_, let key, let date):
            return [URLQueryItem(name: "channelGridKey", value: key), URLQueryItem(name: "date", value: date)]
        case .recordingRules:
            return [URLQueryItem(name: "includeGrabs", value: "1"), URLQueryItem(name: "includeStorage", value: "1")]
        case .recordingTemplate(let guid):
            return [URLQueryItem(name: "guid", value: guid)]
        case .createRecording(let query):
            return query
        default:
            return nil
        }
    }

    package func urlRequest(baseURL: URL, token: String?) throws -> URLRequest {
        let base = isPlexTV ? plexTVHost : baseURL
        let baseString = base.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var components = URLComponents(string: baseString + path) else {
            throw APIError.invalidURL
        }
        if let queryItems {
            components.queryItems = queryItems
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = components.url else {
            throw APIError.invalidURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout

        for (key, value) in PlexHeaders.allHeaders(token: token) {
            request.setValue(value, forHTTPHeaderField: key)
        }

        if case .requestPin(let strong) = self {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Self.pinFormBody(strong: strong).data(using: .utf8)
        }
        if case .catalogChildren(_, let start) = self {
            request.setValue(String(start), forHTTPHeaderField: "X-Plex-Container-Start")
            request.setValue(String(Self.catalogPageSize), forHTTPHeaderField: "X-Plex-Container-Size")
        }
        if case .catalogPersonKnownFor = self {
            request.setValue("0", forHTTPHeaderField: "X-Plex-Container-Start")
            request.setValue(String(Self.knownForPageSize), forHTTPHeaderField: "X-Plex-Container-Size")
        }
        if case .switchHomeUser(_, let pin) = self {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Self.switchFormBody(pin: pin).data(using: .utf8)
        }

        return request
    }

    /// A strong PIN is the long code behind the `app.plex.tv/auth` page; omitting `strong` asks for
    /// the four character code a person types at plex.tv/link.
    /// The profile's PIN, percent-encoded, beside the client that asks; no PIN for a profile without one.
    static func switchFormBody(pin: String?) -> String {
        var components = URLComponents()
        components.queryItems = (pin.map { [URLQueryItem(name: "pin", value: $0)] } ?? []) + [URLQueryItem(name: "X-Plex-Client-Identifier", value: PlexHeaders.clientIdentifier)]
        return components.percentEncodedQuery ?? ""
    }

    static func pinFormBody(strong: Bool) -> String {
        let fields = (strong ? ["strong=true"] : []) + ["X-Plex-Product=Crucible", "X-Plex-Client-Identifier=\(PlexHeaders.clientIdentifier)"]
        return fields.joined(separator: "&")
    }
}
