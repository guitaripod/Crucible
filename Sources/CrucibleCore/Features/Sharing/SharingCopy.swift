import Foundation

/// The words around sharing a title or a list by link, and opening one.
package enum SharingCopy {
    package static let share = String(localized: "Share", comment: "Menu item that shares a title")
    package static let shareList = String(localized: "Share List", comment: "Menu item that shares a collection, playlist, watchlist or top ten as a link to a page with its titles")
    package static let copyLink = String(localized: "Copy Link", comment: "Button and menu item that copies the web link of a title")
    package static let linkCopied = String(localized: "Link Copied", comment: "Confirmation after the web link of a title was copied")
    package static let scan = String(localized: "Scan to Share", comment: "Title of the Apple TV screen with a QR code that opens a title's web page on a phone")
    package static let scanText = String(
        localized: "Point your phone’s camera at the code to open the page, then send it to anyone.",
        comment: "Text on the Apple TV screen with a QR code that opens the web page of a title or a list of titles on a phone"
    )
    package static let scanToRate = String(
        localized: "Point your phone’s camera at the code to rate Crucible or write a review.",
        comment: "Text on the Apple TV screen with a QR code that opens the App Store's Write a Review page for Crucible on a phone"
    )
    package static let unidentified = String(
        localized: "This title isn’t matched to a known movie or show, so it has no page to share.",
        comment: "Shown when a title on the server has no known id and cannot be shared as a link"
    )
    package static let emptyList = String(
        localized: "None of these titles are matched to a known movie or show, so there is no list to share.",
        comment: "Shown when a collection, playlist or watchlist holds no title that can be shared as a link"
    )
    package static let makingLink = String(localized: "Making a Link…", comment: "Shown while a link to a title or a list of titles is being made")
    package static let cannotShare = String(localized: "Couldn’t Share", comment: "Title of the alert shown when a title or list could not be shared as a link")
    package static let cannotOpen = String(localized: "Couldn’t Open the Link", comment: "Title of the alert shown when a shared link could not be opened")
    package static let listGone = String(localized: "This list couldn’t be loaded. Check your connection and try again.", comment: "Shown when a shared list could not be loaded")
    package static let openPage = String(localized: "Open Web Page", comment: "Button that opens the web page of a shared title the viewer's server does not have")
    package static let link = String(localized: "Link", comment: "Option of the share card: also send a link to the title's web page")
    package static let sharedWithYou = String(localized: "Shared with you", comment: "Small line over a list of titles someone sent the viewer")

    package static func notOnServer(_ title: String, server: String?) -> String {
        guard let server, !server.isEmpty else {
            return String(localized: "Crucible couldn’t find \(title) on your server.", comment: "Shown when a shared link names a title the viewer's server does not have")
        }
        return String(localized: "Crucible couldn’t find \(title) on \(server).", comment: "Shown when a shared link names a title the viewer's server does not have: the title, then the server's name")
    }

    /// The name a shared watchlist or top ten goes by, since it has none of its own.
    package static let watchlistName = String(localized: "Watchlist")
    package static let topTenName = String(localized: "Top 10 This Week", comment: "Name of the shared list of the ten titles watched most on a server this week")
}
