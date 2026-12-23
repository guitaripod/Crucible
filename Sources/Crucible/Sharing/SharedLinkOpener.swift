import CrucibleCore
import CrucibleDesign
import MidgarCore
import SafariServices
@preconcurrency import UIKit

/// Opens what someone shared: the title on the viewer's own server when it is there, its Discover page when Trakt is
/// connected, and otherwise a word that the server lacks it, with a way to ask for it or to read about it.
@MainActor
enum SharedLinkOpener {
    /// Opens `link` on top of the tab in front, so going back lands where the viewer was.
    static func open(_ link: SharedLink, in tabBar: TabBarController) {
        if tabBar.presentedViewController != nil { tabBar.dismiss(animated: false) }
        guard let navigation = tabBar.currentNavigation ?? tabBar.open(.home), let host = navigation.topViewController else { return }
        switch link {
        case .title(let title): open(title, api: tabBar.api, from: host)
        case .list(let address): navigation.pushViewController(SharedListViewController(api: tabBar.api, address: address), animated: true)
        }
    }

    static func open(_ link: SharedTitleLink, api: APIClient, from host: UIViewController) {
        let busy = SharedLinkBusyView.show(in: host.navigationController?.view ?? host.view)
        Task { @MainActor [weak host] in
            defer { busy.leave() }
            do {
                let destination = try await SharedTitles.shared.destination(of: link, api: api)
                guard let host, host.viewIfLoaded?.window != nil else { return }
                switch destination {
                case .server(let item): HomeMediaActions.openDetail(item, api: api, from: host.navigationController)
                case .discovery(let item): host.navigationController?.pushViewController(MediaDetailViewController(api: api, discovery: item), animated: true)
                case .absent(let item): offer(item, link: link, api: api, from: host)
                }
            } catch {
                MidgarLog.notice("Shared link not opened: \(error.localizedDescription)", category: .networking)
                host?.presentSimpleAlert(title: SharingCopy.cannotOpen, message: ConnectionError.message(for: error))
            }
        }
    }

    private static func offer(_ item: DiscoveryItem, link: SharedTitleLink, api: APIClient, from host: UIViewController) {
        let alert = UIAlertController(
            title: item.title,
            message: SharingCopy.notOnServer(item.title, server: ServerBootstrap.connection()?.serverName),
            preferredStyle: .alert
        )
        if SeerrAccount.shared.isConnected {
            let request = UIAlertAction(title: SeerrCopy.request, style: .default) { [weak host] _ in
                guard let host else { return }
                DiscoveryActions.request(item, api: api, from: host)
            }
            alert.addAction(request)
            alert.preferredAction = request
        }
        alert.addAction(UIAlertAction(title: SharingCopy.openPage, style: .default) { [weak host] _ in
            host?.present(SFSafariViewController(url: link.url), animated: true)
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        host.present(alert, animated: true)
    }
}

/// A small spinner over the screen while a shared link is looked up, shown only when that takes long enough to notice.
private final class SharedLinkBusyView: UIVisualEffectView {
    static func show(in container: UIView) -> SharedLinkBusyView {
        let busy = SharedLinkBusyView(effect: UIBlurEffect(style: .systemThickMaterialDark))
        let spinner = UIActivityIndicatorView(style: .large)
        spinner.color = Theme.Color.label
        spinner.startAnimating()
        spinner.translatesAutoresizingMaskIntoConstraints = false
        busy.contentView.addSubview(spinner)
        busy.layer.cornerRadius = 20
        busy.layer.cornerCurve = .continuous
        busy.clipsToBounds = true
        busy.isUserInteractionEnabled = false
        busy.alpha = 0
        busy.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(busy)
        NSLayoutConstraint.activate([
            busy.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            busy.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            busy.widthAnchor.constraint(equalToConstant: 88),
            busy.heightAnchor.constraint(equalToConstant: 88),
            spinner.centerXAnchor.constraint(equalTo: busy.contentView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: busy.contentView.centerYAnchor),
        ])
        UIView.animate(withDuration: 0.2, delay: 0.35) { busy.alpha = 1 }
        return busy
    }

    func leave() {
        UIView.animate(withDuration: 0.15, delay: 0, options: .beginFromCurrentState) { self.alpha = 0 } completion: { _ in self.removeFromSuperview() }
    }
}
