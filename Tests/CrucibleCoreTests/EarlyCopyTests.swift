import Foundation
import Testing
@testable import CrucibleCore

struct EarlyCopyTests {
    @Test func everyBuildBeforePlaybackNeededProIsEarlyAndNoneSince() {
        for build in ["1", "202609010101", "202612070128", "202612070175", "202612070772", String(EarlyCopy.firstPaidBuild - 1)] {
            #expect(EarlyCopy.isEarly(originalAppVersion: build), "\(build)")
        }
        for build in [EarlyCopy.firstPaidBuild, EarlyCopy.firstPaidBuild + 1, 202_701_150_900] {
            #expect(!EarlyCopy.isEarly(originalAppVersion: String(build)), "\(build)")
        }
    }

    @Test func aVersionThatIsNoBuildNumberCountsAsEarly() {
        for version in ["1.0", "2.21.0", "", " "] {
            #expect(EarlyCopy.isEarly(originalAppVersion: version))
        }
    }
}

struct ProOfferListTests {
    private let offers = [
        ProOffer(id: ProProduct.monthly, kind: .monthly, priceText: "$2.99"),
        ProOffer(id: ProProduct.earlyLifetime, kind: .lifetime, priceText: "$14.99"),
        ProOffer(id: ProProduct.yearly, kind: .annual, priceText: "$14.99"),
        ProOffer(id: ProProduct.lifetime, kind: .lifetime, priceText: "$39.99"),
    ]

    @Test func aNewCopySeesTheUsualPlansAndNeverTheEarlyPrice() {
        #expect(ProOffer.listed(offers, isEarlyCopy: false).map(\.id) == [ProProduct.lifetime, ProProduct.yearly, ProProduct.monthly])
    }

    @Test func anEarlyCopySeesItsPriceInPlaceOfTheUsualOneAndNoYear() {
        #expect(ProOffer.listed(offers, isEarlyCopy: true).map(\.id) == [ProProduct.earlyLifetime, ProProduct.monthly])
    }

    @Test func anEarlyCopySeesTheUsualPlansWhereTheEarlyPriceIsNotSold() {
        let without = offers.filter { !$0.isEarlyPrice }
        #expect(ProOffer.listed(without, isEarlyCopy: true).map(\.id) == [ProProduct.lifetime, ProProduct.yearly, ProProduct.monthly])
    }

    @Test func theEarlyPriceSaysWhyAndNeverNamesAnotherPrice() {
        let early = offers[1]
        #expect(early.isEarlyPrice && early.badge == "Early price")
        #expect(early.detail.hasPrefix("You were here early"))
        #expect(early.priceLine == "$14.99" && early.buttonTitle == "Unlock for $14.99")
        #expect(offers[3].badge == nil && !offers[3].isEarlyPrice)
    }

    @Test func theMonthlyPlanStatesItsPriceAndItsRenewal() {
        let monthly = offers[0]
        #expect(monthly.title == "Monthly" && monthly.badge == nil)
        #expect(monthly.priceLine == "$2.99 per month")
        #expect(monthly.buttonTitle == "Subscribe for $2.99 a month")
        #expect(monthly.renewalDisclosure?.hasPrefix("Your Apple Account is charged $2.99 per month.") == true)
        #expect(monthly.renewalDisclosure?.contains("cancel at least 24 hours before") == true)
        let status = ProEntitlement(kind: .subscription, productIdentifier: ProProduct.monthly, expiresAt: .distantFuture, willRenew: true)
        #expect(status.summary().hasPrefix("Monthly · renews "))
    }

    @MainActor
    @Test func thePaywallOpensOnLifetimeForBothKindsOfCopy() async {
        for (isEarly, id) in [(true, ProProduct.earlyLifetime), (false, ProProduct.lifetime)] {
            let access = ProAccess(provider: ScriptedProAccess(isEarlyCopy: isEarly, delay: .milliseconds(1)))
            let model = PaywallModel(access: access)
            model.start()
            for _ in 0..<200 where model.state.offers.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
            #expect(model.state.selectedOfferID == id)
        }
    }
}
