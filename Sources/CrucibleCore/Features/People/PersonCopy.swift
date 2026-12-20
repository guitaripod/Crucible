import Foundation

/// The words of a person's page, shared by every platform.
package enum PersonCopy {
    package static var knownFor: String { String(localized: "Known For", comment: "Person page: heading of the row of titles the person is best known for") }
    package static var biography: String { String(localized: "Biography", comment: "Person page: heading of the person's life story") }
    package static var about: String { String(localized: "About", comment: "Person page: heading of the facts about the person (born, birthplace, credits)") }
    package static var filmography: String { String(localized: "Filmography", comment: "Person page: heading of every title the person worked on") }
    package static var inYourLibrary: String { String(localized: "In Your Library", comment: "Person page: heading of the person's titles the server has") }
    package static var portraits: String { String(localized: "Portraits", comment: "Person page: heading of the person's photographs") }
    package static var showAll: String { String(localized: "Show All", comment: "Person page: button that lists the whole filmography of a department") }
    package static var showLess: String { String(localized: "Show Less", comment: "Person page: button that shortens a long filmography again") }
    package static var readMore: String { String(localized: "Read More", comment: "Person page: button that opens the whole biography") }
    package static var onServer: String { String(localized: "On Your Server", comment: "Person page: badge on a title the viewer's server has") }
    package static var sourcePlex: String { String(localized: "Person data from Plex", comment: "Person page: footer naming where the biography, dates and filmography come from") }
    package static var bornLabel: String { String(localized: "Born", comment: "Person page: facts label for the birth date") }
    package static var diedLabel: String { String(localized: "Died", comment: "Person page: facts label for the date of death") }
    package static var birthplaceLabel: String { String(localized: "Birthplace", comment: "Person page: facts label for where the person was born") }
    package static var knownForLabel: String { String(localized: "Known for", comment: "Person page: facts label for the person's main department, e.g. Known for: Acting") }
    package static var creditsLabel: String { String(localized: "Credits", comment: "Person page: facts label for how many titles the person has in each department") }
    package static var onServerLabel: String { String(localized: "On your server", comment: "Person page: facts label for how many of the person's titles the server has") }
    package static var noLibraryTitles: String {
        String(localized: "None of this person\u{2019}s titles are on your server.", comment: "Message of the empty list of a person's titles")
    }
    package static var noProfile: String {
        String(localized: "Plex has no profile for this person yet.", comment: "Person page: shown when Plex knows nothing about the person")
    }
    package static var profileUnavailable: String {
        String(localized: "Plex\u{2019}s profile couldn\u{2019}t be loaded, so this page shows your server\u{2019}s titles.", comment: "Person page: shown when the Plex profile could not be read")
    }
    package static var signInForProfile: String {
        String(localized: "Sign in with Plex to see this person\u{2019}s biography and filmography.", comment: "Person page: shown when no Plex account can be asked for the profile")
    }
    package static var openPortrait: String { String(localized: "Open Portrait", comment: "Person page: accessibility hint of the portrait, which opens it full screen") }
    package static var closePortrait: String { String(localized: "Close", comment: "Person page: closes the full-screen portrait") }

    /// The cast of the title the page was opened from, such as "More from Halcyon".
    package static func moreFrom(_ title: String) -> String {
        String(localized: "More from \(title)", comment: "Person page: heading of the other people of the title the page was opened from, e.g. More from Halcyon")
    }

    package static var castAndCrew: String { String(localized: "Cast & Crew") }

    package static func credits(_ count: Int) -> String {
        String(localized: "\(count) credits", comment: "Person page: how many titles the person is credited on, e.g. 239 credits")
    }

    package static func titles(_ count: Int) -> String {
        String(localized: "\(count) titles", comment: "Person page: how many of the person's titles the server has, e.g. 12 titles")
    }

    /// A character or job, as a filmography row speaks it: "as Han Solo".
    package static func spokenRole(_ role: String) -> String {
        String(localized: "as \(role)", comment: "Person page: the character a person plays in a title, e.g. as Han Solo")
    }

    package static func born(_ date: String, age: Int) -> String {
        String(localized: "Born \(date) (age \(age))", comment: "Person page: the line under the name, e.g. Born July 13, 1942 (age 84)")
    }

    package static func died(_ date: String) -> String {
        String(localized: "Died \(date)", comment: "Person page: the line under the name when only the date of death is known")
    }

    package static func lifespan(_ born: String, _ died: String, age: Int) -> String {
        String(localized: "\(born) to \(died), aged \(age)", comment: "Person page: the line under the name of a person who has died, e.g. July 13, 1942 to May 1, 2020, aged 77")
    }

    package static func dateWithAge(_ date: String, age: Int) -> String {
        String(localized: "\(date) (age \(age))", comment: "Person page: a date in the facts block with the age then, e.g. July 13, 1942 (age 84)")
    }

    /// One person's department as a job title: Actor, Director, Writer.
    package static func department(_ type: String) -> String {
        switch type.lowercased() {
        case "actor", "acting", "cast": String(localized: "Actor", comment: "Person page: the department of someone who acts")
        case "director", "directing": String(localized: "Director", comment: "Crew role label for a film or episode director")
        case "writer", "writing": String(localized: "Writer", comment: "Crew role label for a writer")
        case "producer", "production": String(localized: "Producer", comment: "Person page: the department of someone who produces")
        case "creator": String(localized: "Creator", comment: "Person page: the department of someone who created a show")
        case "composer", "sound", "music": String(localized: "Composer", comment: "Person page: the department of someone who writes music for films")
        case "appeared", "appearances", "self": String(localized: "Personality", comment: "Person page: the department of someone who appears as themself")
        default: type.capitalized
        }
    }

    /// One filmography tab: Acting, Directing, Writing, Production.
    package static func departmentPlural(_ type: String, fallback: String) -> String {
        switch type.lowercased() {
        case "actor", "acting", "cast": String(localized: "Acting", comment: "Person page: filmography tab of the titles the person acted in")
        case "director", "directing": String(localized: "Directing", comment: "Person page: filmography tab of the titles the person directed")
        case "writer", "writing": String(localized: "Writing", comment: "Person page: filmography tab of the titles the person wrote")
        case "producer", "production": String(localized: "Production", comment: "Person page: filmography tab of the titles the person produced")
        case "creator": String(localized: "Created", comment: "Person page: filmography tab of the shows the person created")
        case "composer", "sound", "music": String(localized: "Music", comment: "Person page: filmography tab of the titles the person wrote music for")
        case "appeared", "appearances", "self": String(localized: "Appearances", comment: "Person page: filmography tab of the titles the person appears in as themself")
        default: fallback
        }
    }

    package static func linkTitle(_ kind: PlexPersonLink.Kind) -> String {
        switch kind {
        case .instagram: "Instagram"
        case .x: "X"
        case .facebook: "Facebook"
        case .tiktok: "TikTok"
        case .youtube: "YouTube"
        case .imdb: "IMDb"
        case .tmdb: "TMDB"
        case .grokipedia: "Grokipedia"
        case .wikipedia: "Wikipedia"
        case .website: String(localized: "Website", comment: "Person page: link to the person's official site")
        }
    }

    /// The symbol a link button wears where no brand mark is drawn.
    package static func linkSymbol(_ kind: PlexPersonLink.Kind) -> String {
        switch kind {
        case .instagram: "camera"
        case .x: "at"
        case .facebook: "f.cursive"
        case .tiktok: "music.note"
        case .youtube: "play.rectangle"
        case .imdb, .tmdb: "film"
        case .grokipedia, .wikipedia: "book"
        case .website: "globe"
        }
    }

    /// The brand mark a link button wears in place of its symbol (`brand-grokipedia` in the design bundle on Apple
    /// platforms, the `brand.grokipedia` symbol on Linux), for the encyclopedias whose letter is their mark.
    package static func linkMark(_ kind: PlexPersonLink.Kind) -> String? {
        switch kind {
        case .grokipedia: "grokipedia"
        case .wikipedia: "wikipedia"
        default: nil
        }
    }
}
