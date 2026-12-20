import Testing
@testable import CrucibleCore

struct SidebarOutlineTests {
    private let libraries = [LibrarySection(id: "1", title: "Films", kind: .movie), LibrarySection(id: "2", title: "Series", kind: .show)]

    @Test func listsThePlacesThenLibrariesThenYou() {
        let outline = SidebarOutline(.init(libraries: libraries))
        #expect(outline.sections.map(\.kind) == [.places, .library, .you])
        #expect(outline.sections[0].title == nil)
        #expect(outline.sections[0].rows.map(\.destination) == [.home, .discover, .search, .downloads])
        #expect(outline.sections[1].rows.map(\.destination) == [.library("1"), .library("2")])
        #expect(outline.sections[1].rows.map(\.symbol) == ["film", "tv"])
        #expect(outline.sections[2].rows.map(\.destination) == YouShortcut.allCases.map { .you($0) } + [.settings])
    }

    @Test func thePlexServersCardStandsBetweenTheLibrariesAndYouAndRedrawsAsItChanges() {
        var server = PlexServerStatus(name: "arch", reach: .online, version: "1.41.4")
        let calm = SidebarOutline(.init(libraries: libraries, plexServer: PlexServerCard(server)))
        #expect(calm.sections.map(\.kind) == [.places, .library, .plexServer, .you])
        #expect(calm.row("plexServer")?.title == "arch")
        #expect(calm.row("plexServer")?.badge == nil)
        server.reach = .unreachable
        let away = SidebarOutline(.init(libraries: libraries, plexServer: PlexServerCard(server)))
        #expect(away.row("plexServer")?.badge == "!")
        #expect(away.redrawn(since: calm) == [.plexServer])
        server.reach = .online
        server.owner = .init(update: "1.42.0")
        let waiting = SidebarOutline(.init(libraries: libraries, plexServer: PlexServerCard(server)))
        #expect(waiting.redrawn(since: away) == [.plexServer])
        #expect(!waiting.row("plexServer")!.destination.isShortcut, "how the server is stays open to everyone")
    }

    @Test func aConnectedSeerrAddsItsRequestQueueAfterDownloads() {
        let outline = SidebarOutline(.init(libraries: libraries, showsRequests: true))
        #expect(outline.sections[0].rows.map(\.destination) == [.home, .discover, .search, .downloads, .requests])
        #expect(outline.row("seerr.requests")?.brand == .seerr)
    }

    @Test func aServerWithoutLibrariesKeepsOneLibraryRow() {
        let outline = SidebarOutline(.init())
        #expect(outline.sections.map(\.kind) == [.places, .you])
        #expect(outline.sections[0].rows.map(\.destination) == [.home, .allLibraries, .discover, .search, .downloads])
    }

    @Test func showsLiveTVAndThePairedServerOnlyWhenThereAreAny() {
        let outline = SidebarOutline(.init(libraries: libraries, showsLiveTV: true, server: .paired(ServerCard(name: "arch"))))
        #expect(outline.sections[0].rows.last?.destination == .liveTV)
        #expect(outline.sections[0].rows.last?.badge == LiveTVCopy.beta)
        #expect(outline.sections.last?.kind == .server)
        #expect(outline.sections.last?.rows.map(\.destination) == [.server, .research])
        #expect(outline.sections.last?.rows.first?.title == "arch")
        #expect(SidebarOutline(.init(server: .paired(ServerCard(name: "")))).sections.last?.rows.first?.title == CompanionCopy.title)
        #expect(SidebarOutline(.init(libraries: libraries)).sections.last?.kind == .you)
    }

    @Test func aServerWithNoResearchToOpenListsOnlyItself() {
        let outline = SidebarOutline(.init(libraries: libraries, server: .paired(ServerCard(name: "Crucible Demo")), offersResearch: false))
        #expect(outline.sections.last?.rows.map(\.destination) == [.server])
        #expect(outline.server == .paired(ServerCard(name: "Crucible Demo")))
    }

    /// The rest of Continue Watching stands after the places as posters, four at most and never the lead again, each
    /// playing its own title.
    @Test func continueWatchingStandsAsPostersAfterThePlaces() {
        let cards = (1...6).map { index in
            SidebarOutline.Poster(item: HomeFixtures.item("\(index)", type: "episode", title: "Episode \(index)", fields: [
                "grandparentTitle": "Show \(index)", "grandparentThumb": "/poster/\(index)", "parentIndex": 1, "index": index,
            ]))
        }
        let lead = SidebarOutline.Lead(id: "1", action: "Resume", title: "Show 1")
        let outline = SidebarOutline(.init(lead: lead, continuing: cards, libraries: libraries))
        #expect(outline.sections.map(\.kind) == [.resume, .places, .continuing, .library, .you])
        let posters = outline.sections[2].rows
        #expect(posters.map(\.destination) == ["2", "3", "4", "5"].map { .play($0) })
        #expect(posters.map(\.destination.identifier) == ["continue.2", "continue.3", "continue.4", "continue.5"])
        #expect(posters.first?.artPath == "/poster/2")
        #expect(posters.first?.subtitle == HomeFormat.episodeLine(season: 1, episode: 2, tail: nil), "the episode alone fits a quarter of the panel")
        #expect(SidebarOutline.Poster(item: HomeFixtures.item("m", fields: ["year": 2021])).subtitle == "2021")
        #expect(SidebarOutline(.init(lead: lead, continuing: [cards[0]], libraries: libraries)).sections.map(\.kind) == [.resume, .places, .library, .you])
    }

    @Test func downloadsUnderWayMove() {
        #expect(SidebarOutline(.init(activeDownloads: 2)).row("downloads")?.isLive == true)
        #expect(SidebarOutline(.init()).row("downloads")?.isLive == false)
    }

    @Test func badgesWhatWaits() {
        let quiet = SidebarOutline(.init(libraries: libraries))
        #expect(quiet.row("downloads")?.badge == nil)
        #expect(quiet.row("you.watchlist")?.badge == nil)
        let busy = SidebarOutline(.init(libraries: libraries, activeDownloads: 3, newOnWatchlist: 2))
        #expect(busy.row("downloads")?.badge == "3")
        #expect(busy.row("you.watchlist")?.badge == WatchlistReleaseCopy.newCount(2))
    }

    @Test func leadsWithWhatHomeLeadsWith() {
        let lead = SidebarOutline.Lead(id: "5", action: "Resume", title: "The Show", detail: "S2 · E4 · 33 min left", progress: 0.25)
        let outline = SidebarOutline(.init(lead: lead, libraries: libraries))
        #expect(outline.sections.map(\.kind) == [.resume, .places, .library, .you])
        #expect(outline.sections[0].title == nil)
        #expect(outline.sections[0].rows.map(\.destination) == [.resume("5")])
        #expect(outline.row("resume")?.title == "The Show")
        #expect(outline.lead == lead)
        #expect(lead.spokenLabel == "Resume The Show")
        #expect(SidebarOutline(.init(libraries: libraries)).row("resume") == nil)
        #expect(outline != SidebarOutline(.init(lead: SidebarOutline.Lead(id: "5", action: "Resume", title: "The Show", detail: "S2 · E4 · 31 min left", progress: 0.3), libraries: libraries)))
    }

    @Test func aLeadSaysWhereAnEpisodeOrAFilmIsAndWhatIsLeft() {
        let episode = HomeFixtures.item("5", type: "episode", title: "Low Tide", fields: [
            "grandparentTitle": "The Show", "parentIndex": 2, "index": 4,
            "duration": 2_640_000, "viewOffset": 660_000, "art": "/ep/art", "grandparentArt": "/show/art",
        ])
        let resumed = SidebarOutline.Lead(item: episode, hero: HomeHeroModel(item: episode, eyebrow: "Continue Watching"))
        #expect(resumed.id == "5")
        #expect(resumed.action == "Resume")
        #expect(resumed.title == "The Show")
        #expect(resumed.detail == "S2 · E4 · 33 min left")
        #expect(resumed.progress == 0.25)
        #expect(resumed.artPath == "/show/art")
        #expect(resumed.spokenLabel.hasPrefix("Resume The Show"))

        let film = HomeFixtures.item("9", title: "The Film", fields: ["year": 2021, "duration": 7_200_000, "art": "/film/art"])
        let fresh = SidebarOutline.Lead(item: film, hero: HomeHeroModel(item: film, eyebrow: "Recently Added"))
        #expect(fresh.action == "Play")
        #expect(fresh.detail == "2021 · 2 h 00 m")
        #expect(fresh.progress == nil)
    }

    @Test func invitesToSetCrucibleServerUpUntilOneIsPaired() {
        let invited = SidebarOutline(.init(libraries: libraries, server: .invitation))
        #expect(invited.sections.last?.kind == .server)
        #expect(invited.sections.last?.title == CompanionCopy.title)
        #expect(invited.sections.last?.rows.map(\.destination) == [.serverSetup])
        #expect(invited.row("crucibleServer.setup")?.isLocked == false)
        #expect(invited.server == .invitation)
    }

    @Test func locksTheShortcutsWithoutPro() {
        let free = SidebarOutline(.init(lead: .init(id: "5", action: "Resume", title: "The Show"), libraries: libraries, showsLiveTV: true,
                                        server: .paired(ServerCard(name: "arch")), hasShortcuts: false))
        let locked = free.sections.flatMap(\.rows).filter(\.isLocked).map(\.destination)
        #expect(locked == [.library("1"), .library("2")] + YouShortcut.allCases.map { .you($0) })
        let open = SidebarOutline(.init(libraries: libraries, showsLiveTV: true, server: .invitation))
        #expect(open.sections.flatMap(\.rows).allSatisfy { !$0.isLocked })
        #expect(SidebarOutline(.init(hasShortcuts: false)).row("library")?.isLocked == false)
    }

    @Test func namesTheRowsThatShowSomethingElse() {
        let lead = SidebarOutline.Lead(id: "5", action: "Resume", title: "The Show", detail: "33 min left", progress: 0.25)
        let before = SidebarOutline(.init(lead: lead, libraries: libraries, server: .paired(ServerCard(name: "arch")), hasShortcuts: false))
        #expect(before.redrawn(since: before).isEmpty)

        var further = lead
        further.progress = 0.5
        let after = SidebarOutline(.init(lead: further, libraries: libraries, server: .paired(ServerCard(name: "arch", health: .ready, status: "Ready")),
                                         activeDownloads: 2))
        let redrawn = after.redrawn(since: before)
        #expect(redrawn.contains(.resume("5")) && redrawn.contains(.server) && redrawn.contains(.downloads))
        #expect(redrawn.contains(.library("1")) && redrawn.contains(.you(.watchlist)))
        #expect(!redrawn.contains(.home) && !redrawn.contains(.settings) && !redrawn.contains(.research))

        let other = SidebarOutline(.init(lead: .init(id: "6", action: "Play", title: "Another"), libraries: libraries))
        #expect(!other.redrawn(since: before).contains(.resume("6")))
    }

    @Test func namesEachDestinationOnce() {
        let outline = SidebarOutline(.init(lead: .init(id: "5", action: "Play", title: "The Show"), libraries: libraries, showsLiveTV: true, server: .paired(ServerCard(name: "arch"))))
        let identifiers = outline.sections.flatMap(\.rows).map(\.destination.identifier)
        #expect(Set(identifiers).count == identifiers.count)
        #expect(outline.row("library.2")?.title == "Series")
        #expect(outline.row("crucibleServer.sports")?.destination == .research)
        #expect(outline.row("nowhere") == nil)
    }

    @Test func theShortcutsAreListedOnlyWhereTheAppHasItsOwnSidebar() {
        #expect(!ProFeature.listed(isTV: false).contains(.shortcuts))
        #expect(ProFeature.listed(isTV: false, includingShortcuts: true).contains(.shortcuts))
        #expect(!ProFeature.listed(isTV: true, includingShortcuts: true).contains(.shortcuts))
    }
}
