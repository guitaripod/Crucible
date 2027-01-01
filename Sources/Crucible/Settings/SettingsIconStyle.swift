import CrucibleCore
import UIKit

/// The colours and glyph language of Settings icons: a 29pt tile in the colour of what the row does,
/// like the Settings app. Rows that carry meaning in their symbol colour keep a neutral tile, and a
/// service with its own mark keeps the mark.
enum SettingsIconStyle {
    static func tint(for category: SettingsCategory) -> UIColor {
        switch category {
        case .playback: return .systemBlue
        case .controls: return .systemTeal
        case .home: return .systemGreen
        case .downloads: return .systemBlue
        case .notifications: return .systemRed
        case .integrations: return .systemPurple
        case .translation: return .systemTeal
        case .appearance: return .systemIndigo
        case .connection: return .systemGray
        case .privacy: return .systemBlue
        case .help: return .systemGray
        }
    }

    static func tint(for entry: SettingsEntry) -> UIColor? {
        switch entry.item {
        case .destination(let destination):
            return tint(for: destination)
        case .action(let action):
            return tint(for: action)
        case .preference(let setting):
            return tint(for: setting)
        case .privacyStatement:
            return .systemBlue
        }
    }

    static func tint(for destination: SettingsDestination) -> UIColor? {
        switch destination {
        case .trakt, .seerr: return nil
        case .eyeComfort: return .systemOrange
        case .homeRows, .libraries, .tileSize: return .systemGreen
        case .incompatibleTitles: return .systemOrange
        case .serverConnection: return .systemGray
        case .moveHouse: return .systemOrange
        case .crucibleServer, .exactSkips: return .systemPurple
        case .titleRules, .covers: return .systemIndigo
        case .liveTV: return .systemRed
        case .manageStorage: return .systemBlue
        case .notificationPermission: return .systemRed
        case .diagnostics: return .systemOrange
        case .bugBoard: return .systemRed
        case .about: return .systemGray
        case .sourceCode: return .systemGray
        case .rateApp: return .systemYellow
        }
    }

    static func tint(for action: SettingsAction) -> UIColor? {
        switch action {
        case .shareLogs: return .systemBlue
        case .clearImageCache, .clearSearchHistory: return .systemRed
        case .forgetFinishedTitles: return .systemOrange
        }
    }

    static func tint(for setting: PreferenceSetting) -> UIColor? {
        if let kind = setting.notificationKind { return tint(for: kind) }
        return tint(for: setting.symbol)
    }

    static func tint(for kind: NotificationKind) -> UIColor {
        switch kind {
        case .ratingReminders: return .systemOrange
        case .newEpisodes: return .systemRed
        case .watchlistArrivals: return .systemPurple
        case .weeklyRecap: return .systemIndigo
        case .yearInReview: return .systemPink
        case .downloads: return .systemBlue
        }
    }

    /// A colour for the symbols the app uses in its lists, or nil when a neutral tile reads better.
    static func tint(for symbol: String) -> UIColor? {
        switch symbol {
        case "house", "house.and.flag", "rectangle.grid.1x2", "rectangle.stack", "square.on.square", "square.grid.3x3", "internaldrive", "square.stack.3d.up.fill", "arrow.down.circle", "arrow.down.circle.fill":
            return .systemBlue
        case "list.bullet.clipboard", "list.bullet.rectangle", "bookmark", "bookmark.fill", "puzzlepiece.extension", "checkmark.rectangle.stack", "tray.and.arrow.down", "tray.full", "person.2", "person.2.fill", "figure.and.child.holdinghands":
            return .systemPurple
        case "globe", "cellularbars", "antenna.radiowaves.left.and.right", "bolt.fill", "arrow.triangle.branch":
            return .systemGreen
        case "play", "play.rectangle", "play.circle", "play.rectangle.fill", "tv", "speaker.wave.2", "sparkles.tv", "popcorn.fill":
            return .systemPurple
        case "forward.end", "forward.end.circle", "gobackward", "gobackward.10", "goforward.10", "backward", "forward", "hand.point.up.left":
            return .systemTeal
        case "timer", "clock", "clock.arrow.circlepath", "calendar", "hourglass", "chart.bar.xaxis", "chart.bar", "chart.bar.fill":
            return .systemIndigo
        case "bell", "bell.badge", "ladybug", "ladybug.fill", "trash", "star.slash", "exclamationmark.triangle", "exclamationmark.triangle.fill", "xmark", "xmark.circle", "heart", "heart.fill", "power", "wifi.exclamationmark":
            return .systemRed
        case "arrow.clockwise", "arrow.triangle.2.circlepath", "arrow.uturn.backward", "arrow.uturn.backward.circle", "arrow.left.arrow.right", "arrow.triangle.swap":
            return .systemTeal
        case "checkmark.circle.fill", "checkmark.seal.fill", "checkmark.shield", "creditcard":
            return .systemGreen
        case "speaker.plus": return .systemPink
        case "textformat.size", "safari", "square.and.arrow.up", "hand.thumbsup", "person", "person.fill":
            return .systemBlue
        case "key", "keyboard", "pencil", "list.bullet", "list.number", "pause.circle.fill", "tray.and.arrow.up", "bolt.horizontal":
            return .systemOrange
        case "film.stack", "play.square.stack", "rectangle.stack.fill", "film", "film.fill":
            return .systemPink
        case "doc.on.doc", "slider.horizontal.3", "terminal", "chevron.left", "circle":
            return .systemGray
        case "star", "star.fill", "star.bubble", "sparkles", "sun.max", "sunset", "thermometer.medium", "lightbulb", "gift", "gift.fill", "lock", "lock.fill":
            return .systemOrange
        case "translate", "character.bubble", "music.note.list", "link", "dot.radiowaves.left.and.right":
            return .systemTeal
        case "circle.lefthalf.filled", "paintbrush", "paintbrush.fill", "photostack", "photo.stack", "moon", "moon.zzz":
            return .systemIndigo
        case "server.rack", "gearshape", "gearshape.fill", "info.circle", "questionmark.circle", "doc.text", "doc.text.magnifyingglass", "chevron.left.forwardslash.chevron.right", "ellipsis.circle", "hammer", "hammer.fill":
            return .systemGray
        case "hand.raised", "hand.raised.fill", "lock.shield", "person.crop.circle", "person.crop.circle.fill", "magnifyingglass", "questionmark.bubble":
            return .systemBlue
        case "gauge", "gauge.with.dots.needle.33percent", "speedometer", "dot.scope":
            return .systemBlue
        case "wifi", "network", "antenna.radiowaves.left.and.right.circle":
            return .systemBlue
        case "rectangle.portrait.and.arrow.right", "rectangle.portrait.and.arrow.forward":
            return .systemRed
        default:
            return nil
        }
    }
}
