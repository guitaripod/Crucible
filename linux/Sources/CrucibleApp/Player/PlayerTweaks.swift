import CrucibleCore
import Foundation

/// What the viewer set on the picture, the sound and the subtitles beyond the tracks. A title keeps what belongs to its
/// file (framing, zoom, rotation, deinterlacing), a show or movie from the server keeps its own sound and its volume
/// (`TitlePlaybackRules.sound`, `PlayerVolumeStore`), and the rest is taste, holding for every title until a show chooses.
struct PlayerTweaks: Equatable {
    /// What one title keeps: the sync of its sound and subtitles where it has no show or movie keeping one (a web video, a
    /// local file), how its picture fills the screen, and whether it needs deinterlacing. A sync an episode kept before
    /// shows kept their own is carried to the show the first time it plays.
    struct Title: Codable, Equatable {
        var audioDelay: Double = 0
        var subtitleDelay: Double = 0
        var framing: Framing = .original
        var zoom: Double = 0
        var rotation: Int = 0
        var deinterlace = false
    }

    /// What holds for every title.
    struct Taste: Codable, Equatable {
        var subtitleStyle: SubtitleStyle = .outline
        var subtitlePosition: Int = 100
        /// The dialogue processing every show or movie follows until it chooses its own.
        var dialogue: TitleSound.Dialogue = .off
        /// Whether every show's or movie's volume may pass 100% until it chooses for itself.
        var volumeBoost = false
        var brightness = 0
        var contrast = 0
        var saturation = 0
        var gamma = 0
        /// Turn subtitles on while the sound is muted.
        var subtitlesWhenMuted = true
    }

    /// How the picture fills the view: as made, cropped to fill it, stretched to it, or as another shape.
    enum Framing: String, Codable, CaseIterable {
        case original, fill, stretch, wide, standard, scope

        /// The aspect mpv is told to use instead of the file's, when the framing forces one.
        var aspect: String? {
            switch self {
            case .wide: "16:9"
            case .standard: "4:3"
            case .scope: "2.39:1"
            case .original, .fill, .stretch: nil
            }
        }
    }

    enum SubtitleStyle: String, Codable, CaseIterable {
        case outline, shadow, box
    }

    var title = Title()
    var taste = Taste()
}

extension TitleSound.Dialogue {
    /// The audio filter mpv runs for it.
    var filter: String {
        switch self {
        case .off: ""
        case .clearSpeech: "lavfi=[speechnorm=e=6.25:r=0.00001:l=1]"
        case .night: "lavfi=[dynaudnorm=f=250:g=15:p=0.9:m=8]"
        }
    }
}

/// Keeps `PlayerTweaks`: taste under one key, and each title's own in a map keyed by server and title, holding the titles
/// changed last (`titleCapacity`) and dropping a title whose settings went back to the defaults.
@MainActor
enum PlayerTweakStore {
    private static let tasteKey = "player.taste"
    private static let titlesKey = "player.titles"
    private static let titleCapacity = 400

    private struct Kept: Codable {
        var title: PlayerTweaks.Title
        var changed: Date
    }

    static func taste(in defaults: UserDefaults = .standard) -> PlayerTweaks.Taste {
        defaults.data(forKey: tasteKey).flatMap { try? JSONDecoder().decode(PlayerTweaks.Taste.self, from: $0) } ?? PlayerTweaks.Taste()
    }

    static func save(_ taste: PlayerTweaks.Taste, in defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(taste), forKey: tasteKey)
    }

    /// Posted when Settings changed the taste (or the subtitle size), so a player that is open takes it up.
    static let tasteChanged = Notification.Name("org.guitaripod.Crucible.playerTasteChanged")

    /// Changes the taste from outside the player and tells an open one.
    static func changeTaste(_ change: (inout PlayerTweaks.Taste) -> Void) {
        var current = taste()
        change(&current)
        save(current)
        NotificationCenter.default.post(name: tasteChanged, object: nil)
    }

    static func title(_ key: String, in defaults: UserDefaults = .standard) -> PlayerTweaks.Title {
        titles(in: defaults)[key]?.title ?? PlayerTweaks.Title()
    }

    static func save(_ title: PlayerTweaks.Title, for key: String, in defaults: UserDefaults = .standard) {
        var all = titles(in: defaults)
        if title == PlayerTweaks.Title() {
            all[key] = nil
        } else {
            all[key] = Kept(title: title, changed: Date())
        }
        if all.count > titleCapacity {
            for stale in all.sorted(by: { $0.value.changed < $1.value.changed }).prefix(all.count - titleCapacity) { all[stale.key] = nil }
        }
        defaults.set(try? JSONEncoder().encode(all), forKey: titlesKey)
    }

    /// The key a title's settings are kept under: the server it is on and its rating key.
    static func key(ratingKey: String) -> String {
        "\(ServerBootstrap.savedMachineIdentifier ?? "")/\(ratingKey)"
    }

    private static func titles(in defaults: UserDefaults) -> [String: Kept] {
        defaults.data(forKey: titlesKey).flatMap { try? JSONDecoder().decode([String: Kept].self, from: $0) } ?? [:]
    }
}

/// The volume each show or movie was last played at (a show's episodes share one), keyed like `TitleRulesStore`. A show
/// or movie not played since, or any while Remember Volume for Each Show is off, starts at the volume the viewer last chose
/// anywhere; one never chosen leaves mpv's.
@MainActor
enum PlayerVolumeStore {
    private static let titlesKey = "player.volumes"
    private static let lastKey = "player.lastVolume"
    private static let perTitleKey = "player.volumePerTitle"
    private static let titleCapacity = 400

    private struct Kept: Codable {
        var volume: Double
        var changed: Date
    }

    /// Whether each show and movie keeps its own volume (on until the viewer turns it off).
    static func isPerTitle(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: perTitleKey) as? Bool ?? true
    }

    static func setPerTitle(_ on: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: perTitleKey)
    }

    static func volume(for title: String, in defaults: UserDefaults = .standard) -> Double? {
        (isPerTitle(in: defaults) ? titleVolume(for: title, in: defaults) : nil) ?? (defaults.object(forKey: lastKey) as? Double)
    }

    /// The volume `title` itself was last played at, if it was kept.
    static func titleVolume(for title: String, in defaults: UserDefaults = .standard) -> Double? {
        titles(in: defaults)[title]?.volume
    }

    /// Drops what `title` kept, so it starts at the last volume chosen anywhere.
    static func forget(_ title: String, in defaults: UserDefaults = .standard) {
        var all = titles(in: defaults)
        guard all.removeValue(forKey: title) != nil else { return }
        defaults.set(try? JSONEncoder().encode(all), forKey: titlesKey)
    }

    static func save(_ volume: Double, for title: String, in defaults: UserDefaults = .standard) {
        var all = titles(in: defaults)
        all[title] = Kept(volume: volume, changed: Date())
        if all.count > titleCapacity {
            for stale in all.sorted(by: { $0.value.changed < $1.value.changed }).prefix(all.count - titleCapacity) { all[stale.key] = nil }
        }
        defaults.set(try? JSONEncoder().encode(all), forKey: titlesKey)
        defaults.set(volume, forKey: lastKey)
    }

    private static func titles(in defaults: UserDefaults) -> [String: Kept] {
        defaults.data(forKey: titlesKey).flatMap { try? JSONDecoder().decode([String: Kept].self, from: $0) } ?? [:]
    }
}
