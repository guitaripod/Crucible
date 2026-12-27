import Foundation

/// One way to buy Pro, already priced and described for the user's storefront.
package struct ProOffer: Equatable, Sendable, Identifiable {
    package enum Kind: String, Sendable {
        case lifetime
        case annual
        case monthly
    }

    package struct Trial: Equatable, Sendable {
        package var days: Int

        package init(days: Int) {
            self.days = days
        }
    }

    package var id: String
    package var kind: Kind
    package var priceText: String
    package var monthlyEquivalentText: String?
    package var trial: Trial?

    package init(id: String, kind: Kind, priceText: String, monthlyEquivalentText: String? = nil, trial: Trial? = nil) {
        self.id = id
        self.kind = kind
        self.priceText = priceText
        self.monthlyEquivalentText = monthlyEquivalentText
        self.trial = trial
    }

    /// Lifetime at the price an early copy keeps (`EarlyCopy`).
    package var isEarlyPrice: Bool { id == ProProduct.earlyLifetime }

    package var title: String {
        switch kind {
        case .lifetime: return String(localized: "Lifetime")
        case .annual: return String(localized: "Annual")
        case .monthly: return String(localized: "Monthly", comment: "Crucible Pro plan that renews every month")
        }
    }

    /// The words on the capsule beside the plan's name: the early price, or the days of a free trial.
    package var badge: String? {
        if isEarlyPrice { return String(localized: "Early price", comment: "Badge on Crucible Pro Lifetime at the lower price kept for people who had the app early") }
        return trial.map { String(localized: "Free for \($0.days) days") }
    }

    /// What the plan means under its price.
    package var detail: String {
        switch kind {
        case .lifetime where isEarlyPrice: return String(localized: "You were here early, so this price is yours. Pay once. Every update, on every device.", comment: "Under Crucible Pro Lifetime at the early price")
        case .lifetime: return String(localized: "Pay once. Every update, on every device.")
        case .annual: return String(localized: "Renews every year. Cancel any time.")
        case .monthly: return String(localized: "Renews every month. Cancel any time.")
        }
    }

    /// The price line, including the trial when this user can still have it.
    package var priceLine: String {
        switch kind {
        case .lifetime: return priceText
        case .annual:
            guard let trial else { return String(localized: "\(priceText) per year") }
            return String(localized: "\(trial.days)-day free trial, then \(priceText) per year")
        case .monthly: return String(localized: "\(priceText) per month")
        }
    }

    /// The text of the button that buys this offer.
    package var buttonTitle: String {
        switch kind {
        case .lifetime: return String(localized: "Unlock for \(priceText)")
        case .annual: return trial == nil ? String(localized: "Subscribe for \(priceText) a year") : String(localized: "Start \(trial?.days ?? 0)-day free trial")
        case .monthly: return String(localized: "Subscribe for \(priceText) a month")
        }
    }

    /// The auto-renewal terms Apple requires next to a subscription's price.
    package var renewalDisclosure: String? {
        let charge: String
        switch kind {
        case .lifetime: return nil
        case .annual:
            charge = trial.map { String(localized: "Your \($0.days)-day free trial starts today. After it ends, your Apple Account is charged \(priceText) per year.") }
                ?? String(localized: "Your Apple Account is charged \(priceText) per year.")
        case .monthly:
            charge = String(localized: "Your Apple Account is charged \(priceText) per month.")
        }
        return String(localized: "\(charge) The subscription renews automatically unless you cancel at least 24 hours before the end of the current period. Manage or cancel it any time in your Apple Account settings.")
    }
}

extension ProOffer {
    /// The offers a copy is shown, dearest promise first and the monthly plan last. An early copy sees its own lifetime price in place
    /// of the usual one, and no annual plan, which costs as much for a single year.
    package static func listed(_ offers: [ProOffer], isEarlyCopy: Bool) -> [ProOffer] {
        let hasEarlyPrice = isEarlyCopy && offers.contains(where: \.isEarlyPrice)
        let order = hasEarlyPrice ? [ProProduct.earlyLifetime, ProProduct.monthly] : [ProProduct.lifetime, ProProduct.yearly, ProProduct.monthly]
        return order.compactMap { id in offers.first { $0.id == id } }
    }
}
