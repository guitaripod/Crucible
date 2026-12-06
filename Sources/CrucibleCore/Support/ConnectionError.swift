import Foundation

/// Translates transport errors into actionable copy. The raw URLError descriptions ("A TLS error
/// caused the secure connection to fail") read as app bugs; these name what to actually do.
package enum ConnectionError {
    package static func message(for error: Error) -> String {
        if let apiError = error as? APIError, let description = apiError.errorDescription {
            return description
        }
        if let companionError = error as? CompanionError {
            return companionError.message
        }
        guard let urlError = error as? URLError else {
            return error.localizedDescription
        }
        switch urlError.code {
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid:
            return String(localized: "The server's secure certificate could not be verified. Crucible will look for another route on the next launch — or re-add the server from Settings.")
        case .cannotFindHost, .dnsLookupFailed:
            return String(localized: "Couldn't find the server. Check that its address is reachable from this network.")
        case .cannotConnectToHost, .resourceUnavailable:
            return String(localized: "Couldn't reach the server. It may be offline or unreachable from this network.")
        case .notConnectedToInternet:
            return String(localized: "No internet connection.")
        case .timedOut:
            return String(localized: "The request timed out. The server may be slow or unreachable.")
        case .networkConnectionLost:
            return String(localized: "The connection dropped. Try again.")
        default:
            return urlError.localizedDescription
        }
    }
}