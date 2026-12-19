import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// Pressing Request on iPhone or iPad: like Linux, it goes to Seerr the moment it is pressed, with no request sheet in
/// between. A toast says what happened; only a failure, or Seerr not set up, asks anything of the viewer.
@MainActor
enum SeerrPhoneQuickRequest {
    private static var sending = Set<String>()

    /// Requests `item` at once, or shows how to set Seerr up when it is not connected.
    static func send(
        _ item: PlexMetadata,
        api: APIClient,
        isOnServer: Bool,
        missing: [SeerrMissingEpisode] = [],
        posterURL: URL? = nil,
        from host: UIViewController?
    ) {
        guard SeerrAccount.shared.isConnected else {
            SeerrRequestViewController.present(for: item, api: api, isOnServer: isOnServer, posterURL: posterURL, from: host)
            return
        }
        let key = item.guid ?? item.ratingKey ?? item.title
        guard sending.insert(key).inserted else { return }
        Task { @MainActor [weak host] in
            defer { sending.remove(key) }
            do {
                let outcome = try await SeerrQuickRequester.request(item, api: api, isOnServer: isOnServer, missing: missing)
                feedback(outcome, in: host)
            } catch {
                Haptics.error()
                MidgarLog.error("Seerr request failed: \(error)", category: .seerr)
                host?.presentSimpleAlert(title: SeerrCopy.connectFailed, message: error.localizedDescription)
            }
        }
    }

    /// Requests a Discover title at once; a title Seerr cannot name, or Seerr not connected, opens the request sheet so the
    /// viewer can look it up or set Seerr up.
    static func send(
        _ item: DiscoveryItem,
        api: APIClient,
        from host: UIViewController?,
        onChange: (() -> Void)? = nil
    ) {
        guard SeerrAccount.shared.isConnected, let tmdb = item.ids.tmdb else {
            if let host { DiscoveryRequestSheet.present(for: item, api: api, from: host, onChange: onChange) }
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
                host?.presentSimpleAlert(title: DiscoveryCopy.requestFailed, message: error.localizedDescription)
            }
        }
    }

    static func feedback(_ outcome: SeerrQuickOutcome, in host: UIViewController?) {
        switch outcome {
        case .requested, .reported: Haptics.success()
        default: Haptics.light()
        }
        guard let host else { return }
        let container = host.navigationController?.view ?? host.viewIfLoaded
        guard let container else { return }
        TraktToast.show(
            outcome.message,
            symbol: outcome.symbol,
            in: container,
            belowBar: host.navigationController != nil,
            identifier: "seerr.toast"
        )
    }
}
