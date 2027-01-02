import AppIntents
import CrucibleCore
import CrucibleShelf

/// Opens one page of the app, for the Action button, an automation or "Open the TV guide in Crucible".
struct OpenPageIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open a Page"
    static let description = IntentDescription("Opens one of Crucible's pages.")

    @Parameter(title: "Page") var target: PageChoice

    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$target)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        if let page = OutsidePage(rawValue: target.rawValue) { OutsideDesk.shared.open(OutsideAsk.page(page).url) }
        return .result()
    }
}

/// `OutsidePage` in the form the system can read from the built app, which takes only literals.
enum PageChoice: String, AppEnum {
    case home
    case library
    case guide
    #if os(iOS)
    case downloads
    #endif
    case statistics
    case search

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Page"
    #if os(iOS)
    static let caseDisplayRepresentations: [PageChoice: DisplayRepresentation] = [
        .home: "Home", .library: "Library", .guide: "TV Guide", .downloads: "Downloads", .statistics: "Statistics", .search: "Search",
    ]
    #else
    static let caseDisplayRepresentations: [PageChoice: DisplayRepresentation] = [
        .home: "Home", .library: "Library", .guide: "TV Guide", .statistics: "Statistics", .search: "Search",
    ]
    #endif
}
