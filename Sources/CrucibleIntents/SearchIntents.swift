import AppIntents
import CrucibleCore
import CrucibleShelf

/// "Search Crucible for rain": shows the results in the app.
@available(iOS, introduced: 17.4, obsoleted: 27.0)
@available(tvOS, introduced: 17.4)
struct SearchLibraryIntent: ShowInAppSearchResultsIntent {
    static let title: LocalizedStringResource = "Search Your Library"
    static let description = IntentDescription("Shows what your library has for these words.")
    static let searchScopes: [StringSearchScope] = [.movies, .tv, .general]

    @Parameter(title: "Words") var criteria: StringSearchCriteria

    @MainActor
    func perform() async throws -> some IntentResult {
        OutsideDesk.shared.open(OutsideAsk.search(criteria.term).url)
        return .result()
    }
}

#if os(iOS)
/// The same in the form iOS 27's Siri asks for.
@available(iOS 27.0, *)
@AppIntent(schema: .system.searchInApp)
struct SearchInAppIntent: ShowInAppSearchResultsIntent {
    static let searchScopes: [StringSearchScope] = [.movies, .tv, .general]

    var criteria: StringSearchCriteria

    @MainActor
    func perform() async throws -> some IntentResult {
        OutsideDesk.shared.open(OutsideAsk.search(criteria.term).url)
        return .result()
    }
}
#endif

/// "Find a scene with Crucible": say what happens in it, and the search names the film or the episode.
struct FindSceneIntent: AppIntent {
    static let title: LocalizedStringResource = "Find a Scene"
    static let description = IntentDescription("Say what happens in a scene, and Crucible finds the movie or the episode.")
    static let openAppWhenRun = true

    @Parameter(title: "What Happens", requestValueDialog: "What happens in the scene?") var words: String

    static var parameterSummary: some ParameterSummary { Summary("Find the scene where \(\.$words)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        OutsideDesk.shared.open(OutsideAsk.scene(words).url)
        return .result()
    }
}
