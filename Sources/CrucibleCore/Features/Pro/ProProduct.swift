import Foundation

/// The App Store products that turn Crucible Pro on. They all grant the same entitlement and differ in how it is paid for.
package enum ProProduct {
    package static let lifetime = "com.guitaripod.crucible.pro.lifetime"
    /// Lifetime at the price kept for copies downloaded while playing was free (`EarlyCopy`).
    package static let earlyLifetime = "com.guitaripod.crucible.pro.lifetime.early"
    package static let yearly = "com.guitaripod.crucible.pro.yearly"
    package static let monthly = "com.guitaripod.crucible.pro.monthly"

    package static let all = [lifetime, earlyLifetime, yearly, monthly]
}
