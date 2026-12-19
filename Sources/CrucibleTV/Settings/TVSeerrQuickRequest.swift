import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// Pressing Request on Apple TV: like Linux, it goes to Seerr the moment it is pressed, with no request screen in between.
/// A short toast says what happened; only a failure, or Seerr not set up, asks anything of the viewer.
@MainActor
enum TVSeerrQuickRequest {
    private static var sending = Set<String>()

    /// Requests `item` at once, or shows how to set Seerr up when it is not connected.
    static func send(
        _ item: PlexMetadata,
        env: TVAppEnvironment,
        isOnServer: Bool,
        missing: [SeerrMissingEpisode] = [],
        from host: UIViewController?
    ) {
        guard SeerrAccount.shared.isConnected else {
            guard let host else { return }
            TVSeerrRequestViewController.open(item, env: env, isOnServer: isOnServer, from: host)
            return
        }
        let key = item.guid ?? item.ratingKey ?? item.title
        guard sending.insert(key).inserted else { return }
        Task { @MainActor [weak host] in
            defer { sending.remove(key) }
            do {
                let outcome = try await SeerrQuickRequester.request(item, api: env.api, isOnServer: isOnServer, missing: missing)
                feedback(outcome, in: host)
            } catch {
                Haptics.error()
                MidgarLog.error("Seerr request failed: \(error)", category: .seerr)
                host?.presentAlert(title: SeerrCopy.connectFailed, message: error.localizedDescription)
            }
        }
    }

    /// Requests a Discover title at once; a title Seerr cannot name, or Seerr not connected, opens the request page so the
    /// viewer can look it up or set Seerr up.
    static func send(
        _ item: DiscoveryItem,
        env: TVAppEnvironment,
        from host: UIViewController?,
        onChange: (@MainActor () -> Void)? = nil
    ) {
        guard SeerrAccount.shared.isConnected, let tmdb = item.ids.tmdb else {
            guard let host else { return }
            TVSeerrRequestViewController.openDiscovery(item, env: env, from: host, onChange: onChange)
            return
        }
        let key = "discover.\(item.id)"
        guard sending.insert(key).inserted else { return }
        Task { @MainActor [weak host] in
            defer { sending.remove(key) }
            do {
                let outcome = try await SeerrQuickRequester.request(tmdbID: tmdb, kind: item.seerrKind)
                if outcome == .requested {
                    DiscoveryAvailabilityBook.shared.invalidate(item)
                    await DiscoveryAvailabilityBook.shared.refresh()
                    onChange?()
                }
                feedback(outcome, in: host)
            } catch {
                Haptics.error()
                MidgarLog.error("Seerr request failed: \(error)", category: .seerr)
                host?.presentAlert(title: DiscoveryCopy.requestFailed, message: error.localizedDescription)
            }
        }
    }

    static func feedback(_ outcome: SeerrQuickOutcome, in host: UIViewController?) {
        switch outcome {
        case .requested, .reported: Haptics.success()
        default: Haptics.light()
        }
        TVToast.flash(outcome.message, symbol: outcome.symbol, in: host)
    }
}
