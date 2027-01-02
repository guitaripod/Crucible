import CrucibleCore
@preconcurrency import UIKit

/// Everything the keyboard and the iPad menu bar can do. Each command reaches the window's `TabBarController` through the responder
/// chain; the ones that act on what is on screen are passed on to that screen through `CommandHandling`.
enum AppCommand: String, CaseIterable {
    case home, discover, library, liveTV, downloads, you, search
    case back, dismiss
    case browseFolders, statistics, history, whatToWatch, surpriseMe
    case refresh, largerPosters, smallerPosters
    case biggerText, smallerText, standardText
    case eyeComfort
    case channelUp, channelDown
    case resume, play, skip, playNext, clip, closePlayer, watchTogether, toggleWatched, download, rate
    case settings, switchServer, invite
    case newWindow

    var title: String {
        switch self {
        case .home: return String(localized: "Home")
        case .discover: return String(localized: "Discover")
        case .library: return String(localized: "Library")
        case .liveTV: return String(localized: "Live TV")
        case .downloads: return String(localized: "Downloads")
        case .you: return String(localized: "You")
        case .search: return String(localized: "Search")
        case .back: return String(localized: "Back")
        case .dismiss: return String(localized: "Cancel")
        case .browseFolders: return String(localized: "Browse Folders")
        case .statistics: return String(localized: "Statistics")
        case .history: return String(localized: "Watch History")
        case .whatToWatch: return WatchCopy.title
        case .surpriseMe: return String(localized: "Surprise Me")
        case .refresh: return String(localized: "Refresh")
        case .largerPosters: return String(localized: "Larger Posters")
        case .smallerPosters: return String(localized: "Smaller Posters")
        case .biggerText: return String(localized: "Make Text Bigger", comment: "Mac View menu command that steps the app's text size up")
        case .smallerText: return String(localized: "Make Text Smaller", comment: "Mac View menu command that steps the app's text size down")
        case .standardText: return String(localized: "Make Text Normal Size", comment: "Mac View menu command that puts the app's text size back to the default")
        case .channelUp: return LiveTVCopy.channelUp
        case .channelDown: return LiveTVCopy.channelDown
        case .resume: return String(localized: "Continue Watching")
        case .play: return String(localized: "Play")
        case .skip: return String(localized: "Skip Intro")
        case .playNext: return String(localized: "Play Next Episode")
        case .clip: return ClipStudioCopy.make
        case .closePlayer: return String(localized: "Close Player")
        case .watchTogether: return TogetherCopy.title
        case .toggleWatched: return String(localized: "Mark as Watched")
        case .download: return String(localized: "Download")
        case .rate: return String(localized: "Rate…", comment: "Menu bar command that opens the star rating control for the title on screen")
        case .eyeComfort: return EyeComfortCopy.title
        case .settings: return String(localized: "Settings…")
        case .switchServer: return String(localized: "Switch Server…")
        case .invite: return InviteCopy.title
        case .newWindow: return String(localized: "New Window")
        }
    }

    var symbol: String {
        switch self {
        case .home: return "house"
        case .discover: return "binoculars.fill"
        case .library: return "rectangle.stack"
        case .liveTV: return "antenna.radiowaves.left.and.right"
        case .downloads: return "arrow.down.circle"
        case .you: return "person.crop.circle"
        case .search: return "magnifyingglass"
        case .back: return "chevron.backward"
        case .dismiss: return "xmark"
        case .browseFolders: return "folder"
        case .statistics: return "chart.bar"
        case .history: return "clock.arrow.circlepath"
        case .whatToWatch: return "wand.and.stars"
        case .surpriseMe: return "shuffle"
        case .refresh: return "arrow.clockwise"
        case .largerPosters: return "plus.magnifyingglass"
        case .smallerPosters: return "minus.magnifyingglass"
        case .biggerText: return "textformat.size.larger"
        case .smallerText: return "textformat.size.smaller"
        case .standardText: return "textformat.size"
        case .eyeComfort: return "sunset"
        case .channelUp: return "chevron.up"
        case .channelDown: return "chevron.down"
        case .resume: return "play.circle"
        case .play: return "play.fill"
        case .skip: return "forward.end"
        case .playNext: return "forward.frame"
        case .clip: return ClipStudioCopy.symbol
        case .closePlayer: return "xmark"
        case .watchTogether: return TogetherCopy.symbol
        case .toggleWatched: return "checkmark.circle"
        case .download: return "arrow.down.circle"
        case .rate: return "star"
        case .settings: return "gearshape"
        case .switchServer: return "server.rack"
        case .invite: return InviteCopy.symbol
        case .newWindow: return "macwindow.badge.plus"
        }
    }

    /// The key that runs the command; nil for commands that live in the menu bar only.
    private var shortcut: (input: String, modifiers: UIKeyModifierFlags)? {
        switch self {
        case .home: return ("1", .command)
        case .discover: return ("5", .command)
        case .library: return ("2", .command)
        case .liveTV: return ("6", .command)
        case .downloads: return ("3", .command)
        case .you: return ("4", .command)
        case .search: return ("f", .command)
        case .back: return ("[", .command)
        case .dismiss: return (UIKeyCommand.inputEscape, [])
        case .browseFolders: return ("o", [.command, .shift])
        case .statistics: return ("s", [.command, .shift])
        case .history: return ("y", .command)
        case .surpriseMe: return ("s", [.command, .alternate])
        case .refresh: return ("r", .command)
        case .largerPosters: return ("+", .command)
        case .smallerPosters: return ("-", .command)
        case .biggerText: return ("+", [.command, .alternate])
        case .smallerText: return ("-", [.command, .alternate])
        case .standardText: return ("0", [.command, .alternate])
        case .eyeComfort: return ("e", [.command, .alternate])
        case .channelUp: return (UIKeyCommand.inputUpArrow, .command)
        case .channelDown: return (UIKeyCommand.inputDownArrow, .command)
        case .resume: return ("p", .command)
        case .play: return (" ", [])
        case .skip: return ("s", [])
        case .playNext: return ("n", [])
        case .clip: return ("c", [])
        case .rate: return ("r", [])
        case .settings: return (",", .command)
        case .newWindow: return ("n", .command)
        case .watchTogether: return ("t", [.command, .shift])
        case .whatToWatch, .closePlayer, .toggleWatched, .download, .switchServer, .invite: return nil
        }
    }

    /// Poster and text size may step while the key is held; everything else fires once per press, where the system can be told so:
    /// a key command has had a repeat behaviour to set only since iOS 26, and setting it before that is a selector the
    /// command does not answer, which ended the app the moment a keyboard made UIKit build the menu on iOS 17 and 18.
    private var repeats: Bool {
        [.largerPosters, .smallerPosters, .biggerText, .smallerText].contains(self)
    }

    /// The channel keys go before the system's own arrow keys, which the player and the focus engine otherwise take.
    @MainActor
    func menuElement() -> UICommand {
        let action = #selector(TabBarController.performCommand(_:))
        guard let shortcut else {
            return UICommand(title: title, image: UIImage(systemName: symbol), action: action, propertyList: rawValue)
        }
        let command = UIKeyCommand(
            title: title,
            image: UIImage(systemName: symbol),
            action: action,
            input: shortcut.input,
            modifierFlags: shortcut.modifiers,
            propertyList: rawValue
        )
        command.discoverabilityTitle = title
        command.wantsPriorityOverSystemBehavior = self == .channelUp || self == .channelDown
        if #available(iOS 26.0, *), !repeats { command.repeatBehavior = .nonRepeatable }
        return command
    }

    init?(sender: Any?) {
        guard let command = sender as? UICommand, let raw = command.propertyList as? String else { return nil }
        self.init(rawValue: raw)
    }
}

/// A screen that acts on the commands about what it shows (play, refresh, mark as watched, poster size).
@MainActor
protocol CommandHandling: AnyObject {
    func canPerform(_ command: AppCommand) -> Bool
    func perform(_ command: AppCommand)
    /// The menu title for `command` right now, when it should read differently from the default ("Resume", "Mark as Unwatched").
    func title(for command: AppCommand) -> String?
}

extension CommandHandling {
    func title(for command: AppCommand) -> String? { nil }
}

/// The menus Crucible adds to the iPad menu bar and to the keyboard shortcut overlay (hold Command).
@MainActor
enum AppMenu {
    static func build(_ builder: any UIMenuBuilder) {
        let account = [AppCommand.settings, .switchServer, .invite].map { $0.menuElement() }
        if builder.menu(for: .preferences) != nil {
            builder.replaceChildren(ofMenu: .preferences) { _ in [account[0]] }
            builder.insertSibling(UIMenu(options: .displayInline, children: Array(account.dropFirst())), afterMenu: .preferences)
        } else {
            builder.insertChild(UIMenu(options: .displayInline, children: account), atEndOfMenu: .application)
        }
        let anchor: UIMenu.Identifier = builder.menu(for: .view) != nil ? .view : .edit
        if anchor == .view {
            builder.insertChild(UIMenu(options: .displayInline, children: [AppCommand.refresh.menuElement()]), atStartOfMenu: .view)
            builder.insertChild(
                UIMenu(options: .displayInline, children: [AppCommand.largerPosters, .smallerPosters].map { $0.menuElement() }),
                atEndOfMenu: .view
            )
            builder.insertChild(UIMenu(options: .displayInline, children: [AppCommand.eyeComfort.menuElement()]), atEndOfMenu: .view)
            if TextSizeControl.isAvailable {
                builder.insertChild(
                    UIMenu(options: .displayInline, children: [AppCommand.biggerText, .smallerText, .standardText].map { $0.menuElement() }),
                    atEndOfMenu: .view
                )
            }
            builder.insertSibling(go(), afterMenu: .view)
        } else {
            builder.insertSibling(go(including: [.refresh, .largerPosters, .smallerPosters, .eyeComfort]), afterMenu: anchor)
        }
        builder.insertSibling(media, afterMenu: goIdentifier)
        let cancel = UIMenu(options: .displayInline, children: [AppCommand.dismiss.menuElement()])
        if builder.menu(for: .file) != nil {
            builder.insertChild(cancel, atStartOfMenu: .file)
        } else {
            builder.insertChild(cancel, atEndOfMenu: mediaIdentifier)
        }
    }

    /// The command overlay on iPadOS before the menu bar has no New Window of its own.
    static func buildLegacy(_ builder: any UIMenuBuilder) {
        build(builder)
        builder.insertChild(
            UIMenu(options: .displayInline, children: [AppCommand.newWindow.menuElement()]),
            atStartOfMenu: .file
        )
    }

    private static let goIdentifier = UIMenu.Identifier("com.guitaripod.crucible.menu.go")
    private static let mediaIdentifier = UIMenu.Identifier("com.guitaripod.crucible.menu.media")

    private static func go(including extras: [AppCommand] = []) -> UIMenu {
        var sections = [
            UIMenu(options: .displayInline, children: [AppCommand.home, .discover, .library, .liveTV, .downloads, .you, .search].map { $0.menuElement() }),
            UIMenu(options: .displayInline, children: [AppCommand.back.menuElement()]),
            UIMenu(options: .displayInline, children: [AppCommand.browseFolders, .statistics, .history, .whatToWatch, .surpriseMe].map { $0.menuElement() }),
        ]
        if !extras.isEmpty {
            sections.append(UIMenu(options: .displayInline, children: extras.map { $0.menuElement() }))
        }
        return UIMenu(title: String(localized: "Go"), identifier: goIdentifier, children: sections)
    }

    private static var media: UIMenu {
        UIMenu(title: String(localized: "Media"), identifier: mediaIdentifier, children: [
            UIMenu(options: .displayInline, children: [AppCommand.resume, .play, .skip, .playNext, .clip, .closePlayer].map { $0.menuElement() }),
            UIMenu(options: .displayInline, children: [AppCommand.watchTogether.menuElement()]),
            UIMenu(options: .displayInline, children: [AppCommand.channelUp, .channelDown].map { $0.menuElement() }),
            UIMenu(options: .displayInline, children: [AppCommand.toggleWatched, .download, .rate].map { $0.menuElement() }),
        ])
    }
}
