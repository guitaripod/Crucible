import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarCore
import os
@preconcurrency import UIKit

extension HomeViewController {
    // MARK: - Navigation bar

    func configureNavButtons() {
        surpriseMenuItem.image = UIImage(systemName: "shuffle")
        surpriseMenuItem.title = String(localized: "Surprise Me")
        surpriseMenuItem.accessibilityLabel = String(localized: "Surprise Me")
        let kinds: [(SurpriseMe.Kind, String)] = [
            (.any, "sparkles"),
            (.movie, "film"),
            (.show, "tv"),
        ]
        surpriseMenuItem.menu = UIMenu(title: String(localized: "Surprise Me"), children: kinds.map { kind, symbol in
            UIAction(title: kind.menuTitle, image: UIImage(systemName: symbol)) { [weak self] _ in self?.surprise(kind) }
        })

        serverMenuItem.image = UIImage(systemName: "server.rack")
        updateBarChrome()
        updateServerMenu()
        VerticalBar.observe(self) { (controller: HomeViewController) in controller.updateBarChrome() }
        registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (controller: HomeViewController, _: UITraitCollection) in
            controller.updateBarChrome()
        }
    }

    /// Where Home keeps its one-press actions: at the foot of a vertical bar, beside the server and Surprise Me menus at
    /// the top, and in the navigation bar where the bars run across the screen. A window too narrow for the system's
    /// sidebar has the button for its own on the leading side.
    func updateBarChrome() {
        let vertical = VerticalBar.isPresent(in: traitCollection)
        let clips = DemoMode.shared.isActive ? [] : [clipsItem]
        var top = [serverMenuItem]
        if HostedBrain.isAvailable, !vertical { top.append(whatToWatchItem) }
        top.append(surpriseMenuItem)
        navigationItem.rightBarButtonItems = top
        let hasSidebar = (tabBarController as? TabBarController)?.homeSidebar.isAvailable == true
        navigationItem.leftBarButtonItem = hasSidebar ? sidebarItem : nil
        let foot = (HostedBrain.isAvailable ? [whatToWatchItem] : []) + clips + [resumeItem]
        VerticalBar.show(vertical ? foot : nil, on: self)
    }

    func updateServerMenu() {
        let connection = ServerBootstrap.connection()
        let name = connection?.serverName ?? String(localized: "Media Server")
        let route = connection.map { HomeServerRoute.classify($0.serverURI) }
        let status = UIAction(
            title: String(localized: "Connected to \(name)"),
            image: UIImage(systemName: route?.symbol ?? "checkmark.circle.fill"),
            attributes: [.disabled],
            handler: { _ in }
        )
        status.subtitle = route.map { String(localized: "\($0.title) connection") }
        let switchServer = UIAction(title: String(localized: "Switch Server"), image: UIImage(systemName: "arrow.left.arrow.right")) { [weak self] _ in
            self?.presentServerSwitcher()
        }
        serverMenuItem.title = name
        serverMenuItem.menu = UIMenu(children: DemoMode.shared.isActive ? [status] : [status, switchServer])
        serverMenuItem.accessibilityLabel = route.map { String(localized: "Server: \(name), \($0.title.lowercased())") } ?? String(localized: "Server: \(name)")
    }

    private func presentServerSwitcher() {
        Haptics.selection()
        let setup = ServerSetupViewController(allowsCancel: true)
        setup.onConnected = { [weak self] _ in
            if let scene = self?.view.window?.windowScene?.delegate as? SceneDelegate {
                scene.reconfigureRoot()
            }
        }
        let nav = UINavigationController(rootViewController: setup)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    // MARK: - Surprise Me

    func surprise(_ kind: SurpriseMe.Kind) {
        Haptics.selection()
        guard surpriseTask == nil else { return }
        surpriseTask = Task { [weak self] in
            guard let self else { return }
            defer { surpriseTask = nil }
            let pick: SurpriseMe.Target?
            do {
                pick = try await feed.surprise(kind)
            } catch let failure as SurpriseMe.LookupFailure {
                Haptics.error()
                presentSurpriseFailure(failure)
                return
            } catch {
                return
            }
            guard let pick else {
                Haptics.error()
                presentNothingToPick(kind)
                return
            }
            switch pick {
            case .movie(let ratingKey):
                navigationController?.pushViewController(MediaDetailViewController(api: api, ratingKey: ratingKey, mediaType: "movie"), animated: true)
            case .show(let ratingKey):
                navigationController?.pushViewController(ShowDetailViewController(api: api, showRatingKey: ratingKey), animated: true)
            }
        }
    }

    private func presentSurpriseFailure(_ failure: SurpriseMe.LookupFailure) {
        let alert = UIAlertController(title: SurpriseMe.lookupFailedTitle, message: failure.message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }

    private func presentNothingToPick(_ kind: SurpriseMe.Kind) {
        let alert = UIAlertController(title: SurpriseMe.nothingToPickTitle, message: SurpriseMe.nothingToPickMessage(for: kind), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }
}
