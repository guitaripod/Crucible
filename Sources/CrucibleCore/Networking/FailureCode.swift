import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import MidgarCore

extension MidgarSignal.FaultCode {
    /// What a failed request says went wrong, from the fixed list `error.hit` counts; nil for a request the viewer or the app
    /// cancelled, which is no one's failure and so no friction.
    package static func of(_ error: any Error) -> MidgarSignal.FaultCode? {
        if error is CancellationError { return nil }
        if let error = error as? APIError { return of(error) }
        if let error = error as? URLError { return of(error) }
        return .unknown
    }

    private static func of(_ error: APIError) -> MidgarSignal.FaultCode {
        switch error {
        case .invalidURL: .unsupported
        case .httpError(let status, _): of(status: status)
        case .decodingError: .corrupt
        case .noServerConfigured: .notFound
        case .unauthorized: .denied
        case .rateLimited: .quota
        case .serverUnavailable: .server
        case .timedOut: .timeout
        case .secureConnectionFailed: .refused
        }
    }

    private static func of(status: Int) -> MidgarSignal.FaultCode {
        switch status {
        case 401, 403: .denied
        case 404, 410: .notFound
        case 429: .quota
        case 500...: .server
        default: .refused
        }
    }

    private static func of(_ error: URLError) -> MidgarSignal.FaultCode? {
        switch error.code {
        case .cancelled: nil
        case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff: .offline
        case .timedOut: .timeout
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed: .server
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
             .serverCertificateHasUnknownRoot, .clientCertificateRejected: .refused
        default: .unknown
        }
    }
}
