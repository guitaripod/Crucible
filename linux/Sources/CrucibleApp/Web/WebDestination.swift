import CrucibleUI
import Foundation
import Kiln

/// The places of the YouTube destination that stand under it in the sidebar, each with a stack of its own: the newest
/// videos of the channels the viewer follows, what they watched, what they saved, the inbox and what they downloaded.
/// A place added here is listed in the sidebar, opened by its chip and kept with the window.
@MainActor
enum WebDestination: String, CaseIterable {
    case subscriptions, history, watchLater, notifications, downloads

    static let prefix = "web."

    init?(id: String) {
        guard id.hasPrefix(Self.prefix), let destination = Self(rawValue: String(id.dropFirst(Self.prefix.count))) else { return nil }
        self = destination
    }

    var id: String { Self.prefix + rawValue }

    var title: String {
        switch self {
        case .subscriptions: String(localized: "Subscriptions", comment: "Sidebar: the newest videos of the channels followed on YouTube")
        case .history: WebHistoryCopy.title
        case .watchLater: WebCopy.watchLater
        case .notifications: String(localized: "Notifications")
        case .downloads: WebDownloads.listTitle
        }
    }

    var symbol: Symbol {
        switch self {
        case .subscriptions: "list.bullet.rectangle"
        case .history: "clock.arrow.circlepath"
        case .watchLater: "clock"
        case .notifications: "bell"
        case .downloads: "arrow.down.circle"
        }
    }

    /// The screen the place opens on.
    func makeScreen() -> ScreenView {
        switch self {
        case .subscriptions: WebScreens.feed()
        case .history: WebHistoryScreen()
        case .watchLater: WebScreens.watchLater()
        case .notifications: WebNotificationsScreen()
        case .downloads: WebScreens.downloads()
        }
    }
}
