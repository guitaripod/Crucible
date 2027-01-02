import Foundation
import MidgarCore

package enum SearchCopy {
    package static let placeholder = String(localized: "Movies, shows, episodes")
    package static let idleTitle = String(localized: "Search your library")
    package static let idleMessage = String(localized: "Find movies, shows and episodes.")
    package static let clearRecents = String(localized: "Clear")
    package static let removeRecent = String(localized: "Remove")
    package static let failureTitle = String(localized: "Search Failed")
    package static let retry = String(localized: "Try Again")

    package static func noResultsTitle(query: String) -> String {
        String(localized: "No results for \u{201C}\(query)\u{201D}")
    }

    package static func noResultsHint(scope: SearchScope) -> String {
        scope == .all ? String(localized: "Check the spelling or try a different search.") : String(localized: "Try the All scope.")
    }

    package static func genreEmptyTitle(_ genre: String) -> String {
        String(localized: "No \(genre) Titles")
    }

    package static let genreEmptyMessage = String(localized: "Nothing in your libraries is tagged with this genre.")

    package static func genreFailureTitle(_ genre: String) -> String {
        String(localized: "Couldn\u{2019}t Load \(genre)")
    }

    /// What is happening while the words are worked out: `show` is the one whose episodes are being looked through, once it is known.
    package static func looking(through show: String?) -> String {
        guard let show else { return String(localized: "Working out what you mean\u{2026}") }
        return String(localized: "Looking through \(show)\u{2026}", comment: "Search: a scene is being looked for among the episodes of a show; the value is the show's name")
    }


    package static let offerTitle = String(localized: "Looking for a scene?", comment: "Search: above the offer to have AI work out which film or episode the typed words describe")
    package static let offerAction = String(localized: "Find the Scene", comment: "Search: a button that has AI work out which film or episode the typed words describe")
    package static let offerSymbol = "sparkle.magnifyingglass"

    /// What the press sends and to whom, what it costs this viewer, or why the last press gave no answer.
    package static func offerMessage(_ offer: SceneOffer) -> String {
        if let trouble = offer.trouble { return refusal(trouble) }
        switch offer.access {
        case .whole: return offerSends
        case .taste: return offerSends + " " + String(localized: "The first one is free, then this is part of Crucible Pro.", comment: "Search: after what finding a described scene sends, for a viewer without Crucible Pro who has not used it")
        case .locked: return String(localized: "Crucible's AI can work out which film or episode you mean. It is part of Crucible Pro.", comment: "Search: the offer to find a described scene, for a viewer without Crucible Pro")
        }
    }

    /// The scene the demo's tour types into Search, and what in the demo library's episode answers it.
    package static let demoScene = String(localized: "the tide goes out and a sunken ship appears", comment: "A scene somebody remembers, typed into Search by the demo's tour, in the words a person would type")
    package static let demoSceneReason = String(localized: "The tide drops lower than it has in a century and uncovers the hull nobody believed in.", comment: "Why an episode of the demo's fictional show is the scene somebody remembers")

    private static var offerSends: String {
        guard HostedBrain.takesAnyRequest else {
            return String(localized: "The demo finds this scene with an answer prepared ahead, and nothing leaves this device. In your own library you can describe any scene.", comment: "Search in the demo: what finding a described scene sends")
        }
        #if os(Linux)
        return String(localized: "Your own model can work out which film or episode you mean. Only your words go to it and, for a show, the names and descriptions of its episodes.", comment: "Search on Linux: what finding a described scene sends to the model the person set up")
        #else
        return String(localized: "Crucible's AI can work out which film or episode you mean. Only your words go to it and, for a show, the names and descriptions of its episodes.", comment: "Search: what finding a described scene sends to Crucible's AI")
        #endif
    }

    private static func refusal(_ error: HostedBrainError) -> String {
        switch error {
        case .unavailable:
            return String(localized: "This build of Crucible can't look for scenes.")
        case .offline:
            return String(localized: "Couldn't look for it because the AI or your server couldn't be reached. Check your connection and try again.", comment: "Search: finding a described scene failed")
        case .needsPro:
            return String(localized: "Couldn't look for it because that comes with Crucible Pro.", comment: "Search: finding a described scene failed")
        case .allowanceUsed(let resetsAt):
            let time = resetsAt.formatted(date: .omitted, time: .shortened)
            return String(localized: "Couldn't look for it because today's AI allowance is used up. It comes back at \(time).", comment: "Search: finding a described scene failed. The placeholder is a time of day, e.g. 2:00")
        case .busy:
            return String(localized: "Couldn't look for it because the AI is busy. Try again in a minute.", comment: "Search: finding a described scene failed")
        case .declined:
            return String(localized: "Couldn't look for that. Describe what happens in it another way.", comment: "Search: the AI would not work with the words typed")
        case .failed:
            return String(localized: "Couldn't look for it because the AI gave no answer. Try again in a few minutes.", comment: "Search: finding a described scene failed")
        case .unavailableInRegion:
            return MidgarModelRegion.unavailableMessage
        }
    }

    /// The button that starts playback where the scene the viewer described begins; `start` is in seconds.
    package static func playScene(at start: Double) -> String {
        String(localized: "Play Scene at \(Formatters.timestamp(start))", comment: "Search: a button; the value is a position in the video such as 9:25")
    }

    package static func missingTitle(_ missing: MissingTitle) -> String {
        String(localized: "That sounds like \(missing.name)", comment: "Search: the title of the empty state when the film or show described is known but not on the server; the value is a title and year")
    }

    package static let missingMessage = String(localized: "It isn\u{2019}t on your server.", comment: "Search: under the name of the film or show the viewer described")

    package static let topResultEyebrow = String(localized: "Top Result")

    /// The alert title when marking a title watched (`true`) or unwatched (`false`) failed.
    package static func watchedFailureTitle(watched: Bool) -> String {
        watched ? String(localized: "Couldn\u{2019}t Mark Watched") : String(localized: "Couldn\u{2019}t Mark Unwatched")
    }
}
