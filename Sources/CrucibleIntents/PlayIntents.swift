import AppIntents
import CrucibleCore
import CrucibleShelf

/// "Play Ember Docks on Crucible", in whatever words: the system hands over what it heard, and the library says what is meant.
/// Words that fit several titles open the search instead of playing the wrong one.
struct PlayByNameIntent: PlayVideoIntent {
    static let title: LocalizedStringResource = "Play by Name"
    static let description = IntentDescription("Plays the movie or show with this name from your server.")
    static let supportedCategories: [VideoCategory] = [.movies, .tv]

    @Parameter(title: "Name") var term: String

    @MainActor
    func perform() async throws -> some IntentResult {
        OutsideDesk.shared.open(OutsideAsk.play(named: term).url)
        return .result()
    }
}

/// Plays a title picked from the library, for a shortcut that always plays the same show.
struct PlayTitleIntent: AppIntent {
    static let title: LocalizedStringResource = "Play a Title"
    static let description = IntentDescription("Plays a movie, or a show from the episode you are on.")
    static let openAppWhenRun = true

    @Parameter(title: "Title", requestValueDialog: "What do you want to watch?") var target: TitleEntity

    static var parameterSummary: some ParameterSummary { Summary("Play \(\.$target)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        OutsideDesk.shared.open(DeepLink.play(ratingKey: target.id).url)
        return .result()
    }
}

/// A film or a show on the viewer's server.
struct TitleEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Title"
    static let defaultQuery = TitleQuery()

    let id: String
    let detail: String?
    @Property(title: "Name") var name: String

    init(_ title: OutsideTitle) {
        id = title.id
        detail = title.detail
        name = title.name
    }

    var displayRepresentation: DisplayRepresentation {
        guard let detail else { return DisplayRepresentation(title: "\(name)") }
        return DisplayRepresentation(title: "\(name)", subtitle: "\(detail)")
    }
}

struct TitleQuery: EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [TitleEntity] {
        try await OutsideLibrary.current()?.titles(keys: identifiers).map { TitleEntity(OutsideTitle($0)) } ?? []
    }

    func entities(matching string: String) async throws -> [TitleEntity] {
        try await OutsideLibrary.current()?.titles(named: string).map { TitleEntity(OutsideTitle($0)) } ?? []
    }

    func suggestedEntities() async throws -> [TitleEntity] {
        try await OutsideTitles.shared.offered().map(TitleEntity.init)
    }
}
