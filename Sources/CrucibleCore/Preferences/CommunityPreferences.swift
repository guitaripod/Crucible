import Foundation

/// What the player does about a title's rating and comments once its credits start.
package enum CreditsAfterword: String, CaseIterable, Sendable {
    /// A button over the credits opens them.
    case button
    /// They open beside the credits by themselves.
    case opens
    /// Nothing: the player's menu still has them.
    case off

    package var title: String {
        switch self {
        case .button: return String(localized: "Show a Button", comment: "Choice for the player's rating and comments when the credits start: offer a button that opens them")
        case .opens: return String(localized: "Open by Itself", comment: "Choice for the player's rating and comments when the credits start: open them beside the credits")
        case .off: return String(localized: "Do Nothing", comment: "Choice for the player's rating and comments when the credits start")
        }
    }
}

extension Preferences {
    private static let commentSortKey = "view.comments.sort"
    private static let afterwordScopeKey = "player.afterword.scope"
    private static let afterwordSpoilersKey = "player.afterword.spoilers"
    private static let afterwordAtCreditsKey = "player.afterword.atCredits"

    /// The order a title's comments are listed in, wherever they are read: the one the viewer picked last.
    package static var commentSort: TraktCommentSort {
        get { stored(commentSortKey) ?? .likes }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: commentSortKey) }
    }

    /// Whether the player's rating and comments open on the episode playing or on its show.
    package static var afterwordScope: Afterword.Scope {
        get { stored(afterwordScopeKey) ?? .title }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: afterwordScopeKey) }
    }

    /// Whether spoilers about what is playing are shown once its credits start, when there is nothing left to spoil.
    package static var afterwordShowsSpoilers: Bool {
        get { UserDefaults.standard.object(forKey: afterwordSpoilersKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: afterwordSpoilersKey) }
    }

    package static var creditsAfterword: CreditsAfterword {
        get { stored(afterwordAtCreditsKey) ?? .button }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: afterwordAtCreditsKey) }
    }

    /// The choice kept under `key`, or nil when none was, or when this build does not know it.
    private static func stored<Choice: RawRepresentable>(_ key: String) -> Choice? where Choice.RawValue == String {
        UserDefaults.standard.string(forKey: key).flatMap(Choice.init)
    }
}
