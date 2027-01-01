import CrucibleCore
import UIKit

extension TabBarController {
    /// Where the Plex server's card leads: the owner's dashboard while the server answers, and otherwise Server &
    /// Connection, whose routes and their latency say why it does not.
    func plexServerScreen() -> UIViewController {
        guard ServerOwnership.allows(.dashboard), PlexServerWatch.shared.status.reach != .unreachable else { return ServerDetailViewController(api: api) }
        return ServerDashboardViewController(api: api)
    }

    /// The Plex server in the system's sidebar, after the other places: its name, a line on how it is under it and a badge
    /// while it does not answer or works on something; a waiting update is said by the line alone, which a badge beside it
    /// would cut short. Only while the window has a sidebar, as Downloads.
    func updatePlexServerTab() {
        guard #available(iOS 18.0, *), !tabs.isEmpty else { return }
        let tab = plexServerTab as? UITab ?? makePlexServerTab()
        let present = tabs.contains { $0 === tab }
        if hasSystemSidebar, !present {
            var updated = tabs
            let crucibleServer = updated.firstIndex { $0.identifier == Self.serverGroupIdentifier } ?? updated.count
            updated.insert(tab, at: crucibleServer)
            tabs = updated
        } else if !hasSystemSidebar, present {
            if selectedTab === tab { select(.home) }
            tabs = tabs.filter { $0 !== tab }
        }
        show(PlexServerCard(PlexServerWatch.shared.status), on: tab)
    }

    @available(iOS 18.0, *)
    private func makePlexServerTab() -> UITab {
        let tab = UITab(title: PlexServerCopy.title, image: UIImage(systemName: "server.rack"), identifier: SidebarOutline.Destination.plexServer.identifier) { [unowned self] _ in
            ContentNavigationController(rootViewController: plexServerScreen())
        }
        tab.preferredPlacement = .sidebarOnly
        tab.allowsHiding = true
        plexServerTab = tab
        plexServerObserver = PlexServerWatch.shared.addObserver { [weak self, weak tab] status in
            guard let self, let tab else { return }
            show(PlexServerCard(status), on: tab)
        }
        return tab
    }

    @available(iOS 18.0, *)
    private func show(_ card: PlexServerCard, on tab: UITab) {
        tab.title = card.title
        tab.subtitle = card.status
        tab.badgeValue = card.needsAttention && !card.isAlarming ? nil : card.badge
        tab.accessibilityLabel = card.spokenLabel
    }
}
