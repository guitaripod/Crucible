import MidgarCore
#if canImport(os)
import os
#endif

/// The client that speaks for this install's anonymous Midgar ID, which the card with my other apps shows the person's
/// Midgar with. The App Store builds put it in place (`MidgarServices.install`); without it the card shows the apps alone.
package enum MidgarAccount {
    private static let kept = OSAllocatedUnfairLock<MidgarHTTPClient?>(initialState: nil)

    package static var client: MidgarHTTPClient? { kept.withLock { $0 } }

    package static func install(_ client: MidgarHTTPClient?) {
        kept.withLock { $0 = client }
    }
}
