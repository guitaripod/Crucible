import Foundation

/// One title, library, person's picture or playlist entry as a Jellyfin server describes it. Jellyfin sends a field only when the
/// request asked for it or the title has it, so everything but the id is optional.
struct JellyfinItem: Decodable, Sendable {
    let id: String
    let name: String?
    let type: String?
    let collectionType: String?
    let sortName: String?
    let originalTitle: String?
    let overview: String?
    let taglines: [String]?
    let genres: [String]?
    let studios: [JellyfinName]?
    let people: [JellyfinPerson]?
    let providerIds: [String: String?]?
    let officialRating: String?
    let communityRating: Double?
    let criticRating: Double?
    let productionYear: Int?
    let premiereDate: String?
    let endDate: String?
    let productionLocations: [String]?
    let dateCreated: String?
    let runTimeTicks: Int64?
    let indexNumber: Int?
    let indexNumberEnd: Int?
    let parentIndexNumber: Int?
    let seriesId: String?
    let seriesName: String?
    let seasonId: String?
    let seasonName: String?
    let seriesPrimaryImageTag: String?
    let parentBackdropItemId: String?
    let parentBackdropImageTags: [String]?
    let parentLogoItemId: String?
    let parentLogoImageTag: String?
    let imageTags: [String: String]?
    let backdropImageTags: [String]?
    let childCount: Int?
    let recursiveItemCount: Int?
    let userData: JellyfinUserData?
    let mediaSources: [JellyfinMediaSource]?
    let chapters: [JellyfinChapter]?
    /// The stills of each version, by the width they were made at.
    let trickplay: [String: [String: JellyfinStills]]?
    let tags: [String]?
    /// What Emby calls `tags`.
    let tagItems: [JellyfinName]?
    let extraType: String?
    let playlistItemId: String?
    let isFolder: Bool?
    let path: String?
    let parentId: String?

    /// Whether the viewer stopped somewhere in it.
    var isBegun: Bool { userData?.playbackPositionTicks ?? 0 > 0 }

    /// Whether it is only a folder of files: a show, a season and a collection are folders to Jellyfin too, and titles besides.
    var isPlace: Bool { isFolder == true && !["Series", "Season", "BoxSet", "Playlist"].contains(type) }
}

struct JellyfinPage: Decodable, Sendable {
    let items: [JellyfinItem]
    let totalRecordCount: Int?
}

struct JellyfinName: Decodable, Sendable {
    let name: String?
}

struct JellyfinPerson: Decodable, Sendable {
    let id: String?
    let name: String?
    let role: String?
    let type: String?
    let primaryImageTag: String?
}

struct JellyfinUserData: Decodable, Sendable {
    let playbackPositionTicks: Int64?
    let playCount: Int?
    let played: Bool?
    let unplayedItemCount: Int?
    let lastPlayedDate: String?
    let rating: Double?
}

struct JellyfinMediaSource: Decodable, Sendable {
    let id: String?
    /// The title of its own that Emby makes of every version.
    var itemId: String?
    let path: String?
    let container: String?
    let size: Int64?
    let bitrate: Int?
    let runTimeTicks: Int64?
    let mediaStreams: [JellyfinStream]?
    var liveStreamId: String?
    let defaultAudioStreamIndex: Int?
    let defaultSubtitleStreamIndex: Int?
}

struct JellyfinStream: Decodable, Sendable {
    let index: Int
    let type: String?
    let codec: String?
    let language: String?
    let title: String?
    let displayTitle: String?
    let bitRate: Int?
    let bitDepth: Int?
    let channels: Int?
    let width: Int?
    let height: Int?
    let profile: String?
    let realFrameRate: Double?
    let videoRangeType: String?
    let dvProfile: Int?
    let dvBlSignalCompatibilityId: Int?
    let hdr10PlusPresentFlag: Bool?
    let isDefault: Bool?
    let isForced: Bool?
    let isExternal: Bool?
    let isHearingImpaired: Bool?
    let isTextSubtitleStream: Bool?
    var isInterlaced: Bool?
}

/// Stills on sheets. `tileWidth` and `tileHeight` count the stills across and down one.
struct JellyfinStills: Decodable, Sendable {
    let width: Int
    let height: Int
    let tileWidth: Int
    let tileHeight: Int
    let thumbnailCount: Int
    let interval: Int
}

struct JellyfinChapter: Decodable, Sendable {
    let startPositionTicks: Int64?
    let name: String?
    let imageTag: String?
    /// What else than a chapter it is: Emby keeps where the opening and the credits are among the chapters.
    let markerType: String?
}

struct JellyfinSegments: Decodable, Sendable {
    struct Segment: Decodable, Sendable {
        let type: String?
        let startTicks: Int64?
        let endTicks: Int64?
    }

    let items: [Segment]
}

extension JellyfinSegments {
    /// The opening and the credits as Emby keeps them, among the chapters of a title that is over at `end`: where the opening begins,
    /// where it is over, and where the credits begin.
    init(chapters: [JellyfinChapter], end: Int64?) {
        func place(_ marker: String) -> Int64? { chapters.first { $0.markerType == marker }?.startPositionTicks }
        let opening = place("IntroStart").map { Segment(type: "Intro", startTicks: $0, endTicks: place("IntroEnd")) }
        let credits = place("CreditsStart").map { Segment(type: "Outro", startTicks: $0, endTicks: end) }
        self.init(items: [opening, credits].compactMap { $0 })
    }
}

struct JellyfinFacets: Decodable, Sendable {
    var genres: [String]?
    var officialRatings: [String]?
    var years: [Int]?
    var tags: [String]?
}

struct JellyfinSystem: Decodable, Sendable {
    let id: String?
    let serverName: String?
    let version: String?
    var productName: String?
}

struct JellyfinSession: Decodable, Sendable {
    struct PlayState: Decodable, Sendable {
        let positionTicks: Int64?
        let isPaused: Bool?
        let playMethod: String?
    }

    let id: String?
    let userName: String?
    let client: String?
    let deviceName: String?
    /// Whether the player lets others stop it.
    let supportsRemoteControl: Bool?
    let nowPlayingItem: JellyfinItem?
    let playState: PlayState?
}

/// Jellyfin counts time in ticks of a ten-millionth of a second and dates in ISO 8601 with seven decimals, which no formatter reads.
enum JellyfinTime {
    static func milliseconds(_ ticks: Int64?) -> Int? {
        ticks.map { Int($0 / 10_000) }
    }

    static func ticks(milliseconds: Int) -> Int64 {
        Int64(milliseconds) * 10_000
    }

    static func day(_ date: String?) -> String? {
        guard let date, date.count >= 10 else { return nil }
        return String(date.prefix(10))
    }

    /// The Unix time of `2027-01-01T05:21:49.7549026Z`, to the second.
    static func epoch(_ date: String?) -> Int? {
        guard let date else { return nil }
        let parts = date.prefix(19).split { "-T:".contains($0) }.compactMap { Int($0) }
        guard parts.count == 6, parts[0] > 1 else { return nil }
        return daysSinceEpoch(year: parts[0], month: parts[1], day: parts[2]) * 86_400 + parts[3] * 3600 + parts[4] * 60 + parts[5]
    }

    /// The Unix time of `2027-01-01T05:21:49.7549026Z`, with what there is of the second.
    static func seconds(_ date: String?) -> Double? {
        guard let date, let whole = epoch(date) else { return nil }
        let fraction = date.dropFirst(19).prefix { $0 == "." || $0.isNumber }
        return Double(whole) + (Double("0" + fraction) ?? 0)
    }

    static func date(_ seconds: Double) -> String {
        Date(timeIntervalSince1970: seconds).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    private static func daysSinceEpoch(year: Int, month: Int, day: Int) -> Int {
        let shifted = month <= 2 ? year - 1 : year
        let era = shifted / 400
        let yearOfEra = shifted - era * 400
        let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        return era * 146_097 + yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear - 719_468
    }
}

/// The whole numbers Crucible knows libraries, files, tracks, people and genres by. Jellyfin names them by 32 hexadecimal digits or,
/// for a genre, by its word; the number is made from that and is the same every time.
enum JellyfinNumber {
    /// The first 52 bits of a Jellyfin id, which every reader of JSON keeps whole.
    static func of(_ id: String) -> Int {
        Int(id.filter { $0 != "-" }.prefix(13), radix: 16) ?? word(id)
    }

    static func word(_ word: String) -> Int {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in word.lowercased().utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return Int(hash >> 12)
    }

    private static let tracksPerFile = 1000
    /// What a server is told when the viewer turned the subtitles off; told nothing, it goes on with the ones it knows.
    static let noTrack = -1

    /// A track's number: its file's, shortened to leave room, with its place in the file.
    static func track(_ index: Int, of source: String) -> Int {
        (Int(source.filter { $0 != "-" }.prefix(10), radix: 16) ?? word(source) >> 12) * tracksPerFile + index + 1
    }

    /// The place in its file of the track called `number`; nil for 0, which means no track.
    static func trackIndex(_ number: Int) -> Int? {
        number > 0 ? number % tracksPerFile - 1 : nil
    }
}

/// A title's numbers in the catalogues online, whatever letters the server writes a catalogue's name in.
struct JellyfinSites {
    private let numbers: [String: String]

    init(_ kept: [String: String?]?) {
        let named = (kept ?? [:]).compactMap { site, number in number.flatMap { $0.isEmpty ? nil : (site.lowercased(), $0) } }
        numbers = Dictionary(named) { first, _ in first }
    }

    subscript(_ site: String) -> String? { numbers[site] }

    var guids: [String] { numbers.map { "\($0)://\($1)" }.sorted() }
}
