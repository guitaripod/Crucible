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
/// Content was turned on for before it moved here are read in once.
@MainActor
package enum TitleRulesStore {
    private static let key = "player.titleRules"
    private static let legacyMatchContentKey = "player.matchContentTitles"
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

    /// Every title with rules of its own, the last changed first.
    package static func all(in defaults: UserDefaults = .standard) -> [Entry] {
        kept(in: defaults).map { Entry(key: $0.key, rules: $0.value.rules, changed: $0.value.changed) }.sorted { $0.changed > $1.changed }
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
        guard let legacy = defaults.stringArray(forKey: legacyMatchContentKey) else { return all }
        for title in legacy {
            var rules = all[title]?.rules ?? TitlePlaybackRules()
            rules.matchContent = true
            all[title] = Kept(rules: rules, changed: all[title]?.changed ?? Date())
        }
        defaults.set(try? JSONEncoder().encode(all), forKey: key)
        defaults.removeObject(forKey: legacyMatchContentKey)
        return all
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
        case "episode": thisShow
        case "movie": thisMovie
        default: thisTitle
        }
    }
}
