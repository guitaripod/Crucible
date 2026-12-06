import Testing
@testable import CrucibleCore

struct SidebarOutlineTests {
    private let libraries = [LibrarySection(id: "1", title: "Films", kind: .movie), LibrarySection(id: "2", title: "Series", kind: .show)]

    @Test func listsThePlacesThenLibrariesThenYou() {
        let outline = SidebarOutline(.init(libraries: libraries))
        #expect(outline.sections.map(\.kind) == [.places, .library, .you])
        #expect(outline.sections[0].title == nil)
        #expect(outline.sections[0].rows.map(\.destination) == [.home, .search, .downloads])
        #expect(outline.sections[1].rows.map(\.destination) == [.library("1"), .library("2")])
        #expect(outline.sections[1].rows.map(\.symbol) == ["film", "tv"])
        #expect(outline.sections[2].rows.map(\.destination) == YouShortcut.allCases.map { .you($0) } + [.settings])
    }

    @Test func aServerWithoutLibrariesKeepsOneLibraryRow() {
        let outline = SidebarOutline(.init())
        #expect(outline.sections.map(\.kind) == [.places, .you])
        #expect(outline.sections[0].rows.map(\.destination) == [.home, .allLibraries, .search, .downloads])
    }

    @Test func showsLiveTVAndThePairedServerOnlyWhenThereAreAny() {
        let outline = SidebarOutline(.init(libraries: libraries, showsLiveTV: true, serverName: "arch"))
        #expect(outline.sections[0].rows.last?.destination == .liveTV)
        #expect(outline.sections[0].rows.last?.badge == LiveTVCopy.beta)
        #expect(outline.sections.last?.kind == .server)
        #expect(outline.sections.last?.rows.map(\.destination) == [.server, .research])
        #expect(outline.sections.last?.rows.first?.title == "arch")
        #expect(SidebarOutline(.init(serverName: "")).sections.last?.rows.first?.title == CompanionCopy.title)
    }

    @Test func badgesWhatWaits() {
        let quiet = SidebarOutline(.init(libraries: libraries))
        #expect(quiet.row("downloads")?.badge == nil)
        #expect(quiet.row("you.watchlist")?.badge == nil)
        let busy = SidebarOutline(.init(libraries: libraries, activeDownloads: 3, newOnWatchlist: 2))
        #expect(busy.row("downloads")?.badge == "3")
        #expect(busy.row("you.watchlist")?.badge == WatchlistReleaseCopy.newCount(2))
    }

    @Test func namesEachDestinationOnce() {
        let outline = SidebarOutline(.init(libraries: libraries, showsLiveTV: true, serverName: "arch"))
        let identifiers = outline.sections.flatMap(\.rows).map(\.destination.identifier)
        #expect(Set(identifiers).count == identifiers.count)
        #expect(outline.row("library.2")?.title == "Series")
        #expect(outline.row("crucibleServer.sports")?.destination == .research)
        #expect(outline.row("nowhere") == nil)
    }
}
