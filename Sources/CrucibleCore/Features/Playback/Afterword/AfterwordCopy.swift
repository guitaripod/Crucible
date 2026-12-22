import Foundation

/// The words of the player's rating and comments, shared by iPhone, iPad, Apple TV and Linux.
package enum AfterwordCopy {
    /// Opens the panel, from the credits, the Up Next card and the player's menu.
    package static let open = String(localized: "Rate & Comments", comment: "Button in the player that opens the viewer's star rating and Trakt's comments beside the picture, short enough for a button")
    /// The symbol beside it: a rating inside a speech bubble.
    package static let symbol = "star.bubble"
    package static let close = String(localized: "Back to the Full Picture", comment: "Accessibility label of the button that closes the rating and comments beside the picture in the player")

    package static let askEpisode = String(localized: "How was this episode?", comment: "Above the viewer's star rating in the player, for an episode")
    package static let askMovie = String(localized: "How was this movie?", comment: "Above the viewer's star rating in the player, for a movie")
    package static let askShow = String(localized: "How is the show?", comment: "Above the viewer's star rating in the player, for the whole show of the episode playing")
    /// Under the empty stars, where a finger or a pointer rates.
    package static let slideHint = String(localized: "Slide for half stars", comment: "Hint under the empty star rating in the player: sliding across the stars gives half a star")
    package static let couldNotSave = String(localized: "Couldn\u{2019}t Save Rating")

    package static let thisEpisode = String(localized: "This Episode", comment: "Choice in the player's rating and comments: about the episode playing, beside This Show")
    package static let thisShow = TitleRulesCopy.thisShow

    package static let atCredits = String(localized: "At the Credits", comment: "Menu in the player's rating and comments: whether a button offers them, they open by themselves or nothing happens when the credits start")
    package static let spoilers = String(localized: "Show Spoilers at the Credits", comment: "Switch in the player's rating and comments: uncovers spoilers about the title playing once its credits start")
    package static let unknownTitle = String(localized: "Trakt Doesn\u{2019}t Know This Title", comment: "Shown in the player in place of the comments when Trakt has no match for what is playing")
    package static let unknownMessage = String(localized: "Your rating is still saved on your Plex server.", comment: "Under Trakt Doesn't Know This Title in the player")

    package static func name(of scope: Afterword.Scope) -> String {
        switch scope {
        case .title: return thisEpisode
        case .show: return thisShow
        }
    }

    /// How the viewer's rating compares with everyone's on Trakt.
    static func standing(_ standing: TraktRatingDistribution.Standing) -> String {
        switch standing {
        case .common:
            return String(localized: "The most common rating on Trakt", comment: "Under the viewer's star rating when it is the score most Trakt members gave the title")
        case .above(let percent):
            return String(localized: "Higher than \(percent)% of ratings on Trakt", comment: "Under the viewer's star rating: the share of Trakt members who rated the title lower. The value is a whole number")
        case .below(let percent):
            return String(localized: "Lower than \(percent)% of ratings on Trakt", comment: "Under the viewer's star rating: the share of Trakt members who rated the title higher. The value is a whole number")
        }
    }
}
