import Foundation

/// Tells a copy of Crucible first downloaded while playing was free from one downloaded since. An early copy buys Pro for good at a
/// lower price, for as long as it likes; everything else is one rule for every copy.
package enum EarlyCopy {
    /// The first build whose playback needs Pro after the free week, on iPhone and on Apple TV. Every build before it carries a lower
    /// number, and Midgar's release registry (`minimum_build`) keeps every later one at or above it.
    package static let firstPaidBuild = 202_612_280_000

    /// `originalAppVersion` is what `AppTransaction` says was downloaded first: a build number from the App Store, and "1.0" in the
    /// sandbox and on TestFlight. A version that is not a build number counts as early, so nobody loses the price to a guess.
    package static func isEarly(originalAppVersion: String) -> Bool {
        guard let build = Int(originalAppVersion.trimmingCharacters(in: .whitespacesAndNewlines)) else { return true }
        return build < firstPaidBuild
    }
}
