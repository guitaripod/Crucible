import Foundation

/// Settings › Playback › Skipping: what each kind of stretch does, kept per kind. Linux sets each kind on its own; a kind
/// never set follows the shared Skip Intro setting (Skip Credits for the credits), which is all the Apple apps offer.
@MainActor
package enum SkipSettings {
    private static let key = "linux.skipModes"
    package static let defaultMode = SkipMode.button

    package static func mode(for kind: SkipKind, in defaults: UserDefaults = .standard) -> SkipMode {
        if let raw = (defaults.dictionary(forKey: key) as? [String: String])?[kind.rawValue], let mode = SkipMode(rawValue: raw), kind.modes.contains(mode) {
            return mode
        }
        return kind == .credits ? SkipMode(Preferences.skipOutroMode) : SkipMode(Preferences.skipIntroMode)
    }

    package static func set(_ mode: SkipMode, for kind: SkipKind, in defaults: UserDefaults = .standard) {
        var all = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
        all[kind.rawValue] = mode.rawValue
        defaults.set(all, forKey: key)
        TitleRulesStore.announce()
    }
}

/// The rules each show or movie keeps for itself (`TitlePlaybackRules`), keyed by `key(ratingKey:)` of the show or movie,
/// so a show's episodes share them. A title whose rules all went back to Settings is dropped. The shows and movies Match
/// Content was turned on for on Linux, and the shows that kept an Up Next countdown on iPhone, iPad and Apple TV, before
/// either moved here are read in once.
@MainActor
package enum TitleRulesStore {
    private static let key = "player.titleRules"
    private static let legacyMatchContentKey = "player.matchContentTitles"
    private static let legacyCountdownKey = "showUpNextCountdown.v1"
    /// Posted after any title's rules or a Skipping setting changed, so an open player and Settings follow.
    package static let didChange = Notification.Name("org.guitaripod.Crucible.titleRulesChanged")

    package struct Entry {
        package let key: String
        package let rules: TitlePlaybackRules
        package let changed: Date

        /// The server's rating key of the show or movie, the part of the key after the server.
        package var ratingKey: String? { key.split(separator: "/").last.map(String.init) }
    }

    private struct Kept: Codable {
        var rules: TitlePlaybackRules
        var changed: Date
    }

    /// The show or movie whose rules a title's page sets: an episode's show, or the show or movie itself.
    package struct Owner: Equatable, Sendable {
        package let ratingKey: String
        package let name: String
        package let isShow: Bool
    }

    /// Whose rules `item`'s page sets; nil for anything that keeps none, such as a clip or a track.
    package static func owner(of item: PlexMetadata) -> Owner? {
        switch item.mediaType {
        case "episode":
            guard let show = item.grandparentRatingKey else { return nil }
            return Owner(ratingKey: show, name: item.grandparentTitle ?? item.title, isShow: true)
        case "show": return Owner(ratingKey: item.id, name: item.title, isShow: true)
        case "movie": return Owner(ratingKey: item.id, name: item.title, isShow: false)
        default: return nil
        }
    }

    /// The key a title's rules are kept under: the server it is on and its rating key.
    package static func key(ratingKey: String) -> String {
        "\(ServerBootstrap.savedMachineIdentifier ?? "")/\(ratingKey)"
    }

    package static func rules(for title: String, in defaults: UserDefaults = .standard) -> TitlePlaybackRules {
        kept(in: defaults)[title]?.rules ?? TitlePlaybackRules()
    }

    /// Changes `title`'s rules, taking its name and kind along when given so Settings can list it.
    package static func update(_ title: String, name: String? = nil, isShow: Bool? = nil, in defaults: UserDefaults = .standard,
                               _ change: (inout TitlePlaybackRules) -> Void) {
        var all = kept(in: defaults)
        var rules = all[title]?.rules ?? TitlePlaybackRules()
        change(&rules)
        if let name, !name.isEmpty { rules.name = name }
        if let isShow { rules.isShow = isShow }
        all[title] = rules.hasRules ? Kept(rules: rules, changed: Date()) : nil
        save(all, in: defaults)
    }

    /// Fills in the name of a title kept without one (read in from before names were kept), without counting as a change.
    package static func name(_ title: String, _ name: String, isShow: Bool, in defaults: UserDefaults = .standard) {
        var all = kept(in: defaults)
        guard var entry = all[title], entry.rules.name == nil else { return }
        entry.rules.name = name
        entry.rules.isShow = isShow
        all[title] = entry
        defaults.set(try? JSONEncoder().encode(all), forKey: key)
    }

    package static func forget(_ title: String, in defaults: UserDefaults = .standard) {
        var all = kept(in: defaults)
        guard all.removeValue(forKey: title) != nil else { return }
        save(all, in: defaults)
    }

    /// Forgets every title's rules, those kept before included, as a new install starts.
    package static func forgetAll(in defaults: UserDefaults = .standard) {
        for kept in [key, legacyMatchContentKey, legacyCountdownKey] {
            defaults.removeObject(forKey: kept)
        }
        announce()
    }

    /// Every title with rules of its own, the last changed first.
    package static func all(in defaults: UserDefaults = .standard) -> [Entry] {
        kept(in: defaults).map { Entry(key: $0.key, rules: $0.value.rules, changed: $0.value.changed) }.sorted { $0.changed > $1.changed }
    }

    /// Asks the server for the names of titles kept without one (read in from before names were kept), and keeps them.
    package static func nameUnnamed(api: APIClient, in defaults: UserDefaults = .standard) async {
        for entry in all(in: defaults) where entry.rules.name == nil {
            guard let ratingKey = entry.ratingKey,
                  let item = try? await api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first else { continue }
            guard !Task.isCancelled else { return }
            name(entry.key, item.title, isShow: item.mediaType == "show", in: defaults)
        }
    }

    package static func announce() {
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    private static func save(_ all: [String: Kept], in defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(all), forKey: key)
        announce()
    }

    private static func kept(in defaults: UserDefaults) -> [String: Kept] {
        var all = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([String: Kept].self, from: $0) } ?? [:]
        let matched = defaults.stringArray(forKey: legacyMatchContentKey)
        let countdowns = defaults.dictionary(forKey: legacyCountdownKey) as? [String: Int]
        guard matched != nil || countdowns != nil else { return all }
        for title in matched ?? [] {
            readIn(title, into: &all) { $0.matchContent = true }
        }
        for (legacyKey, seconds) in countdowns ?? [:] {
            guard let title = countdownTitle(legacyKey) else { continue }
            readIn(title, into: &all) {
                $0.upNextCountdown = seconds
                $0.isShow = true
            }
        }
        defaults.set(try? JSONEncoder().encode(all), forKey: key)
        defaults.removeObject(forKey: legacyMatchContentKey)
        defaults.removeObject(forKey: legacyCountdownKey)
        return all
    }

    /// Adds what a store from before kept for `title` to its rules, keeping when they last changed.
    private static func readIn(_ title: String, into all: inout [String: Kept], _ change: (inout TitlePlaybackRules) -> Void) {
        var rules = all[title]?.rules ?? TitlePlaybackRules()
        change(&rules)
        all[title] = Kept(rules: rules, changed: all[title]?.changed ?? Date())
    }

    /// The key a show's countdown kept as "server|show" moves to: "server/show".
    private static func countdownTitle(_ legacyKey: String) -> String? {
        guard let bar = legacyKey.lastIndex(of: "|") else { return nil }
        let show = legacyKey[legacyKey.index(after: bar)...]
        return show.isEmpty ? nil : "\(legacyKey[..<bar])/\(show)"
    }
}

/// The words of a show's or movie's own settings, shared by every player that sets them.
package enum TitleRulesCopy {
    package static var thisShow: String { String(localized: "This Show", comment: "Player menu: the settings kept for the show playing") }
    package static var thisMovie: String { String(localized: "This Movie", comment: "Player menu: the settings kept for the movie playing") }
    package static var thisTitle: String { String(localized: "This Title", comment: "Player menu: the settings kept for the title playing, neither a show nor a movie") }
    package static var ownRules: String { String(localized: "Own Settings", comment: "Detail of the player's This Show menu while the show has settings of its own") }
    package static var useSettingsForAll: String {
        String(localized: "Use Settings for Everything", comment: "Menu action: a show or movie goes back to following Settings for every rule it had of its own")
    }

    /// "Default (Show Button)": the choice that follows Settings, naming what Settings say.
    package static func followingSettings(_ value: String) -> String {
        String(localized: "Default (\(value))", comment: "Choice that follows Settings, with what Settings say, e.g. Default (Show Button)")
    }

    /// This Show, This Movie or This Title, for a title of `mediaType`.
    package static func menuTitle(mediaType: String) -> String {
        switch mediaType {
        case "episode", "show": thisShow
        case "movie": thisMovie
        default: thisTitle
        }
    }

    package static func onOff(_ isOn: Bool) -> String { isOn ? String(localized: "On") : String(localized: "Off") }

    /// "Intros: Skip Automatically", with the language's own punctuation.
    package static func labelled(_ label: String, _ value: String) -> String { String(localized: "\(label): \(value)") }

    /// The show's own countdown, or "Default (10 Seconds)" while it follows Settings.
    package static func countdownDetail(_ seconds: Int?) -> String {
        seconds.map(PreferenceSetting.upNextCountdownTitle) ?? followingSettings(PreferenceSetting.upNextCountdownTitle(UpNextOffer.countdownSeconds))
    }

    /// Settings' row and screen for the shows and movies with settings of their own.
    package static var listTitle: String {
        String(localized: "Shows & Movies", comment: "Settings: the shows and movies with skip and Up Next settings of their own")
    }

    /// What Settings' Shows & Movies lists on iPhone, iPad and Apple TV, where a title keeps how it skips and plays on.
    package static var listExplanation: String {
        String(localized: "Shows and movies that skip or play on their own way. Set them in the player's menu, on the title's page, or here.",
               comment: "Settings: what the Shows & Movies row lists on iPhone, iPad and Apple TV")
    }

    package static var listKeywords: String {
        String(localized: "per show, per movie, override, exception, series", comment: "Search keywords for the shows and movies with settings of their own, comma separated")
    }

    package static func listValue(_ count: Int) -> String {
        count == 0 ? String(localized: "None", comment: "Settings: no show or movie has settings of its own")
            : String(localized: "\(count) Titles", comment: "Settings: how many shows and movies have settings of their own, e.g. 3 Titles")
    }

    /// The page for one show's or movie's settings, and the action that opens it.
    package static var pageTitle: String {
        String(localized: "Playback Settings", comment: "Title page action and screen: how this show or movie skips, plays on and matches the screen")
    }

    /// The headings a title's Playback Settings page groups its rules under, Settings' own.
    package static var skippingSection: String { String(localized: "Skipping", comment: "Settings section for skip intro and skip credits") }
    package static var upNextSection: String { String(localized: "Up Next") }

    package static var noneYet: String {
        String(localized: "No show or movie has settings of its own yet.", comment: "Settings: the empty Shows & Movies list")
    }

    /// What a title skips and plays on its own way, for its row: "Intros: Skip Automatically", "Autoplay Next Episode: Off".
    @MainActor
    package static func summaryParts(of rules: TitlePlaybackRules) -> [String] {
        var parts = SkipKind.allCases.compactMap { kind in rules[kind].map { labelled(kind.title, $0.title) } }
        if let autoplay = rules.autoplay { parts.append(labelled(PreferenceSetting.autoplayNextEpisode.title, onOff(autoplay))) }
        if let seconds = rules.upNextCountdown { parts.append(labelled(PreferenceSetting.upNextCountdown.title, PreferenceSetting.upNextCountdownTitle(seconds))) }
        return parts
    }
}
