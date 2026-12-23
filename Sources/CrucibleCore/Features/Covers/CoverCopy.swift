import Foundation

/// The words of Spoilers & Scores.
package enum CoverCopy {
    package static let title = String(localized: "Spoilers & Scores", comment: "Settings page, and a title's menu, for what is blurred until the viewer wants it")
    package static let explanation = String(localized: "Blur scores, comments and episode details until you want them.", comment: "Under Spoilers & Scores in Settings")
    package static let keywords = String(localized: "spoiler, blur, hide, ratings, scores, stars, reviews, comments, titles, synopsis, IMDb, Rotten Tomatoes", comment: "Search keywords for Spoilers & Scores, comma separated")
    package static let howTo = String(localized: "What is blurred shows itself when you choose it, and stays open until you close Crucible. A movie or a show can have its own answer in its menu.", comment: "Footer of the Spoilers & Scores settings page")
    package static let presets = String(localized: "All at Once", comment: "Heading over the choices that set every Spoilers & Scores rule together")
    package static let custom = String(localized: "Your Own Mix", comment: "Value of Spoilers & Scores when the rules match none of the ready-made choices")
    package static let exceptions = String(localized: "Shows and Movies with Their Own Answer", comment: "Settings row that counts the titles that differ from the Spoilers & Scores rules")
    package static let forgetExceptions = String(localized: "Follow the Settings Everywhere", comment: "Button that removes every title's own Spoilers & Scores answer")
    package static let forgetExceptionsMessage = String(localized: "Every show and movie loses its own answer, on all of your devices.", comment: "Confirmation message for Follow the Settings Everywhere")
    package static let everywhere = String(localized: "Everywhere You Watch", comment: "Settings section of Spoilers & Scores: titles with their own answer and whether other devices follow")
    package static let devices = String(localized: "Your Devices", comment: "Settings row that says whether Spoilers & Scores is the same on the person's other devices")

    // MARK: - Settings

    package static func title(_ group: CoverTopic.Group) -> String {
        switch group {
        case .ratings: String(localized: "Ratings", comment: "Spoilers & Scores group: scores, votes and the viewer's stars")
        case .community: String(localized: "Community", comment: "Heading of the Trakt community section on a title's page")
        case .story: String(localized: "Movies and Shows", comment: "Spoilers & Scores group: the synopses of movies and shows")
        case .episodes: String(localized: "Episodes", comment: "Spoilers & Scores group: an episode's title, synopsis and picture")
        }
    }

    package static func title(_ topic: CoverTopic) -> String {
        switch topic {
        case .scores: String(localized: "Scores", comment: "Spoilers & Scores: what critics and audiences score a title")
        case .votes: String(localized: "Vote Spread", comment: "Spoilers & Scores: how Trakt's votes are spread from one to ten")
        case .stars: String(localized: "Your Stars", comment: "Spoilers & Scores: the viewer's own ratings")
        case .sentiments: String(localized: "What People Say", comment: "Spoilers & Scores: what people love and dislike about a title")
        case .comments: String(localized: "Comments", comment: "Spoilers & Scores: comments from Trakt")
        case .synopses: String(localized: "Synopses", comment: "Spoilers & Scores: the synopses of movies and shows")
        case .episodeTitles: String(localized: "Episode Titles", comment: "Spoilers & Scores: the names of episodes")
        case .episodeSynopses: String(localized: "Episode Synopses", comment: "Spoilers & Scores: the synopses of episodes")
        case .episodePictures: String(localized: "Episode Pictures", comment: "Spoilers & Scores: the stills of episodes")
        }
    }

    package static func explanation(_ topic: CoverTopic) -> String {
        switch topic {
        case .scores: String(localized: "Plex, IMDb, Rotten Tomatoes, TMDB, Trakt and the rest, everywhere they show.", comment: "Spoilers & Scores: what the Scores rule covers")
        case .votes: String(localized: "How Trakt’s votes fall from one to ten.", comment: "Spoilers & Scores: what the Vote Spread rule covers")
        case .stars: String(localized: "The rating you gave, on a title’s page and in your history.", comment: "Spoilers & Scores: what the Your Stars rule covers")
        case .sentiments: String(localized: "What people love about a title and what they do not.", comment: "Spoilers & Scores: what the What People Say rule covers")
        case .comments: String(localized: "Every comment, not only the ones marked as spoilers.", comment: "Spoilers & Scores: what the Comments rule covers")
        case .synopses: String(localized: "What a movie or a show is about.", comment: "Spoilers & Scores: what the Synopses rule covers")
        case .episodeTitles: String(localized: "An episode goes by its number instead, in the player and in notifications too.", comment: "Spoilers & Scores: what the Episode Titles rule covers")
        case .episodeSynopses: String(localized: "What an episode is about.", comment: "Spoilers & Scores: what the Episode Synopses rule covers")
        case .episodePictures: String(localized: "The still of an episode, on its page, in lists and on Up Next.", comment: "Spoilers & Scores: what the Episode Pictures rule covers")
        }
    }

    package static func symbol(_ topic: CoverTopic) -> String {
        switch topic {
        case .scores: "gauge.with.dots.needle.67percent"
        case .votes: "chart.bar"
        case .stars: "star"
        case .sentiments: "hand.thumbsup"
        case .comments: "text.bubble"
        case .synopses: "text.alignleft"
        case .episodeTitles: "textformat"
        case .episodeSynopses: "text.quote"
        case .episodePictures: "photo"
        }
    }

    package static func title(_ rule: CoverRule) -> String {
        switch rule {
        case .shown: String(localized: "Always Show", comment: "Spoilers & Scores rule: never blurred")
        case .untilWatched: String(localized: "Blur Until Watched", comment: "Spoilers & Scores rule: blurred until the viewer has watched the title")
        case .always: String(localized: "Always Blur", comment: "Spoilers & Scores rule: blurred, watched or not")
        }
    }

    package static func title(_ preset: CoverPreset) -> String {
        switch preset {
        case .everythingShown: String(localized: "Show Everything", comment: "Spoilers & Scores: nothing is blurred")
        case .noSpoilers: String(localized: "No Spoilers", comment: "Spoilers & Scores: episode details and comments are blurred until watched")
        case .ownOpinion: String(localized: "My Own Opinion First", comment: "Spoilers & Scores: scores and what people say are blurred until watched")
        case .everythingCovered: String(localized: "Blur Everything", comment: "Spoilers & Scores: everything is blurred until watched")
        }
    }

    package static func explanation(_ preset: CoverPreset) -> String {
        switch preset {
        case .everythingShown: String(localized: "Nothing is blurred.", comment: "Spoilers & Scores: what Show Everything does")
        case .noSpoilers: String(localized: "Episode titles, synopses, pictures and comments, until you have watched.", comment: "Spoilers & Scores: what No Spoilers blurs")
        case .ownOpinion: String(localized: "Scores, votes and what people say, until you have watched.", comment: "Spoilers & Scores: what My Own Opinion First blurs")
        case .everythingCovered: String(localized: "All of it, until you have watched.", comment: "Spoilers & Scores: what Blur Everything blurs")
        }
    }

    package static func symbol(_ preset: CoverPreset) -> String {
        switch preset {
        case .everythingShown: "eye"
        case .noSpoilers: "lock.shield"
        case .ownOpinion: "star.slash"
        case .everythingCovered: "eye.slash"
        }
    }

    /// The rules in a word, for the row that opens the page.
    package static func summary(in book: CoverBook = .shared) -> String {
        book.preset.map(title) ?? custom
    }

    /// Where the rules are kept, under them.
    @MainActor
    package static func syncNote(_ state: ChoiceSync.State = ChoiceSync.shared.state) -> String {
        switch state {
        case .shared: String(localized: "The same on all of your devices, through Crucible Server.", comment: "Spoilers & Scores footer while the rules are synced")
        case .waiting: String(localized: "Your other devices follow as soon as Crucible Server answers.", comment: "Spoilers & Scores footer while Crucible Server does not answer")
        case .outdated: String(localized: "On this device only. Update Crucible Server to have it on all of your devices.", comment: "Spoilers & Scores footer while Crucible Server is too old to sync the rules")
        case .onThisDevice: String(localized: "On this device only. Pair Crucible Server to have it on all of your devices.", comment: "Spoilers & Scores footer without a Crucible Server")
        }
    }

    // MARK: - A title's own answer

    package static let followSettings = String(localized: "Follow the Settings", comment: "A title's Spoilers & Scores choice: nothing of its own")

    package static func title(_ exception: CoverException?) -> String {
        switch exception {
        case nil: followSettings
        case .shield: String(localized: "Spoiler Shield", comment: "Toggle that hides the titles, synopses and stills of unwatched episodes")
        case .covered: title(CoverPreset.everythingCovered)
        case .open: title(CoverPreset.everythingShown)
        }
    }

    package static func explanation(_ exception: CoverException?, in book: CoverBook = .shared) -> String {
        switch exception {
        case nil: summary(in: book)
        case .shield: String(localized: "Titles, synopses and pictures of episodes you haven’t seen", comment: "Under Spoiler Shield in a show's Spoilers & Scores menu: what it blurs")
        case .covered: explanation(CoverPreset.everythingCovered)
        case .open: explanation(CoverPreset.everythingShown)
        }
    }

    package static func symbol(_ exception: CoverException?) -> String {
        switch exception {
        case nil: "gearshape"
        case .shield: symbol(CoverPreset.noSpoilers)
        case .covered: symbol(CoverPreset.everythingCovered)
        case .open: symbol(CoverPreset.everythingShown)
        }
    }

    /// The answers a title can have: Spoiler Shield is about episodes, so a movie does without it.
    package static func answers(isShow: Bool) -> [CoverException?] {
        isShow ? [nil, .shield, .covered, .open] : [nil, .covered, .open]
    }

    // MARK: - Showing what is blurred

    package static let openAll = String(localized: "Show What’s Blurred", comment: "Menu action that shows a title's blurred scores and spoilers for now")
    package static let closeAll = String(localized: "Blur Again", comment: "Menu action that blurs what was shown for now")
    package static let openSynopsis = String(localized: "Show Synopsis", comment: "Button under a blurred synopsis that shows it for now")
    package static let openScores = String(localized: "Show Scores", comment: "Button over a blurred score that shows it for now")
    package static let openVotes = String(localized: "Show Votes", comment: "Button over the blurred spread of votes that shows it for now")
    package static let openComments = String(localized: "Show Comments", comment: "Button that shows a title's blurred comments for now")
    package static let openHint = String(localized: "Shows it until you close Crucible", comment: "Accessibility hint of something blurred that shows itself when chosen")

    /// What a panel says over what it covers.
    package static func cover(_ topic: CoverTopic) -> String {
        switch topic {
        case .scores: spokenScores
        case .votes: String(localized: "Votes are blurred", comment: "Over a blurred panel of how Trakt's votes are spread")
        case .stars: spokenStars
        case .sentiments: String(localized: "What people say is blurred", comment: "Over a blurred panel of what people love and dislike about a title")
        case .comments: String(localized: "Comment is blurred", comment: "Over a blurred comment")
        case .synopses, .episodeSynopses: spokenSynopsis
        case .episodeTitles: title(CoverTopic.episodeTitles)
        case .episodePictures: String(localized: "Picture is blurred", comment: "Spoken for a blurred episode picture")
        }
    }

    package static let spokenScores = String(localized: "Scores are blurred", comment: "Spoken instead of a title's scores while they are blurred")
    package static let spokenStars = String(localized: "Your rating is blurred", comment: "Spoken instead of the viewer's own stars while they are blurred")
    package static let spokenSynopsis = String(localized: "Synopsis is blurred", comment: "Spoken instead of a synopsis while it is blurred")

    /// "Episode 77", what an episode goes by while its title is covered.
    package static func episode(_ number: Int?) -> String {
        number.map { String(localized: "Episode \($0)", comment: "A shielded episode's title, e.g. Episode 77") }
            ?? String(localized: "Episode", comment: "A shielded episode's title when it has no number")
    }
}
