import Foundation

package enum Preferences {
    private static let qualityKey = "streamingQuality"
    private static let downloadQualityKey = "downloadQuality"
    private static let downloadCellularKey = "downloadOverCellular"
    private static let downloadConcurrencyKey = "downloadConcurrency"
    private static let deleteWatchedKey = "deleteWatchedDownloads"
    private static let libraryColumnsKey = "libraryColumns"
    private static let skipIntroKey = "skipIntroMode"
    private static let skipOutroKey = "skipOutroMode"
    private static let autoplayNextKey = "autoplayNextEpisode"
    private static let postPlayKey = "postPlaySuggestions"
    private static let appearanceKey = "appearanceMode"
    private static let preferLocalKey = "preferLocalConnection"
    private static let allowRelayKey = "allowRelayConnection"
    private static let recentSearchesKey = "recentSearches"

    package enum Quality: Int, CaseIterable, Sendable {
        case original = 0
        case high = 20000
        case medium = 8000
        case low = 3000

        /// The most a stream of this quality may take, in kbps; nil for the title's own.
        package var ceiling: Int? { self == .original ? nil : rawValue }

        package var title: String {
            switch self {
            case .original: return String(localized: "Original")
            case .high: return String(localized: "High · 20 Mbps")
            case .medium: return String(localized: "Medium · 8 Mbps")
            case .low: return String(localized: "Low · 3 Mbps")
            }
        }
    }

    package enum SkipIntroMode: Int, CaseIterable, Sendable {
        case button = 0
        case automatic = 1
        case off = 2

        package var title: String {
            switch self {
            case .button: return String(localized: "Show Button")
            case .automatic: return String(localized: "Skip Automatically")
            case .off: return String(localized: "Off")
            }
        }
    }

    package enum SkipOutroMode: Int, CaseIterable, Sendable {
        case button = 0
        case automatic = 1
        case off = 2

        package var title: String {
            switch self {
            case .button: return String(localized: "Show Button")
            case .automatic: return String(localized: "Skip Automatically")
            case .off: return String(localized: "Off")
            }
        }
    }

    package enum Appearance: Int, CaseIterable, Sendable {
        case system = 0
        case dark = 1
        case light = 2

        package var title: String {
            switch self {
            case .system: return String(localized: "System")
            case .dark: return String(localized: "Dark")
            case .light: return String(localized: "Light")
            }
        }
    }

    package static var streamingQuality: Quality {
        get { Quality(rawValue: UserDefaults.standard.integer(forKey: qualityKey)) ?? .original }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: qualityKey) }
    }

    package static var downloadQuality: DownloadQuality {
        get {
            guard UserDefaults.standard.object(forKey: downloadQualityKey) != nil else { return .high }
            return DownloadQuality(rawValue: UserDefaults.standard.integer(forKey: downloadQualityKey)) ?? .high
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: downloadQualityKey) }
    }

    package static var downloadOverCellular: Bool {
        get { UserDefaults.standard.bool(forKey: downloadCellularKey) }
        set { UserDefaults.standard.set(newValue, forKey: downloadCellularKey) }
    }

    static var maxConcurrentDownloads: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: downloadConcurrencyKey)
            return stored == 0 ? 3 : stored
        }
        set { UserDefaults.standard.set(newValue, forKey: downloadConcurrencyKey) }
    }

    package static var deleteWatchedDownloads: Bool {
        get { UserDefaults.standard.bool(forKey: deleteWatchedKey) }
        set { UserDefaults.standard.set(newValue, forKey: deleteWatchedKey) }
    }

    /// Poster columns in library grids on a phone: 2 (large), 3 (default) or 4 (dense, posters without captions).
    package static var libraryColumns: Int {
        get {
            let stored = UserDefaults.standard.integer(forKey: libraryColumnsKey)
            return libraryColumnChoices.contains(stored) ? stored : 3
        }
        set { UserDefaults.standard.set(libraryColumnChoices.contains(newValue) ? newValue : 3, forKey: libraryColumnsKey) }
    }

    /// The column counts the library grid offers, largest posters first.
    package static let libraryColumnChoices = [2, 3, 4]

    /// The dense grid shows posters alone, so twice as many fit on a screen as the default grid's captioned ones.
    package static var libraryGridIsDense: Bool { libraryColumns == 4 }

    package static var skipIntroMode: SkipIntroMode {
        get { SkipIntroMode(rawValue: UserDefaults.standard.integer(forKey: skipIntroKey)) ?? .button }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: skipIntroKey) }
    }

    package static var skipOutroMode: SkipOutroMode {
        get { SkipOutroMode(rawValue: UserDefaults.standard.integer(forKey: skipOutroKey)) ?? .button }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: skipOutroKey) }
    }

    package static var autoplayNextEpisode: Bool {
        get { UserDefaults.standard.object(forKey: autoplayNextKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: autoplayNextKey) }
    }

    /// Whether copies of one title a server lists separately show as one (`LibraryDuplicates`).
    package static var mergesDuplicateTitles: Bool {
        get { UserDefaults.standard.object(forKey: "mergesDuplicateTitles") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "mergesDuplicateTitles") }
    }

    package static var postPlaySuggestions: Bool {
        get { UserDefaults.standard.object(forKey: postPlayKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: postPlayKey) }
    }

    package static var appearance: Appearance {
        get { Appearance(rawValue: UserDefaults.standard.integer(forKey: appearanceKey)) ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: appearanceKey) }
    }

    package static var preferLocalConnection: Bool {
        get { UserDefaults.standard.object(forKey: preferLocalKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: preferLocalKey) }
    }

    package static var allowRelayConnection: Bool {
        get { UserDefaults.standard.object(forKey: allowRelayKey) as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: allowRelayKey) }
    }

    package static var recentSearches: [String] {
        get { UserDefaults.standard.stringArray(forKey: recentSearchesKey) ?? [] }
        set { UserDefaults.standard.set(Array(newValue.prefix(8)), forKey: recentSearchesKey) }
    }
}
