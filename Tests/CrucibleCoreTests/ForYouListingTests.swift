import Foundation
import Testing
@testable import CrucibleCore

/// The For You order through a library's grid, against a stub server; part of the grid's suite, which owns that server.
extension LibraryGridModelTests {
    /// A server's library that the test can change: `ids` in the server's order, each rated so the first is the best.
    private final class Shelf: @unchecked Sendable {
        private let lock = NSLock()
        private var ids: [Int]
        private var unwatched: Set<Int> = []
        private var history = ""

        init(_ ids: [Int]) { self.ids = ids }

        func set(_ ids: [Int]) { lock.withLock { self.ids = ids } }
        func set(unwatched: Set<Int>) { lock.withLock { self.unwatched = unwatched } }

        func serve() {
            LibraryStubProtocol.route("/library/sections/1/all") { [self] request in
                let all = lock.withLock { request.query("unwatched") == "1" ? ids.filter(unwatched.contains) : ids }
                let wanted = request.query("id").map { Set($0.split(separator: ",").compactMap { Int($0) }) }
                let start = Int(request.query("X-Plex-Container-Start") ?? "") ?? 0, size = Int(request.query("X-Plex-Container-Size") ?? "") ?? 50
                let matching = wanted.map { wanted in all.filter(wanted.contains) } ?? all
                let items = matching.dropFirst(start).prefix(size).map { #"{"ratingKey":"\#($0)","type":"movie","title":"Film \#($0)","rating":\#(max(0.1, 9.9 - Double($0) / 100))}"# }
                return .init(body: #"{"MediaContainer":{"totalSize":\#(matching.count),"Metadata":[\#(items.joined(separator: ","))]}}"#)
            }
        }
    }

    private final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_790_000_000)
    }

    private func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("foryou-\(UUID().uuidString)", isDirectory: true)
    }

    private func listing(_ folder: URL, clock: Clock, lastWatched: Date? = nil) -> ForYouListing {
        let api = APIClient(baseURL: URL(string: "http://plex.test:32400")!, token: "token")
        let store = ForYouStore(directory: folder, server: { "machine" }, now: { clock.now })
        return ForYouListing(api: api, sectionId: "1", kind: .movie, store: store, now: { clock.now }, lastWatched: { lastWatched })
    }

    private func requestsForWholeLibrary() -> Int {
        LibraryStubProtocol.requests(to: all).filter { $0.query("excludeElements") != nil && $0.query("unwatched") == nil }.count
    }

    @Test func aGridStartsInTheForYouOrderAndPagesThroughIt() async throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        Shelf(Array((1...320).reversed())).serve()
        let grid = LibraryGridModel(api: APIClient(baseURL: URL(string: "http://plex.test:32400")!, token: "token"), sectionId: "1", kind: .movie,
                                    forYou: ForYouStore(directory: folder, server: { "machine" }))
        grid.appear()
        try await until { grid.contentState == .content && grid.pager.hasLoaded }
        #expect(grid.gridIds == (1...50).map(String.init))
        #expect(grid.pager.totalSize == 320)
        #expect(!grid.offersAlphabetJump)
        #expect(LibraryStubProtocol.requests(to: all).allSatisfy { $0.query("sort") == nil })

        grid.loadNextPageIfNeeded(near: 49)
        try await until { grid.gridIds.count == 250 }
        grid.loadNextPageIfNeeded(near: 249)
        try await until { grid.gridIds.count == 320 }
        #expect(grid.gridIds == (1...320).map(String.init))
        #expect(requestsForWholeLibrary() == 1)

        grid.setSort(LibraryGridOptions.titleAscending)
        try await until { LibraryStubProtocol.requests(to: self.all).last?.query("sort") == "titleSort:asc" }
    }

    @Test func filtersKeepTheOrder() async throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let shelf = Shelf([5, 4, 3, 2, 1])
        shelf.set(unwatched: [5, 2])
        shelf.serve()
        let listing = listing(folder, clock: Clock())
        let page = try await listing.page([URLQueryItem(name: "unwatched", value: "1")], offset: 0, size: 50)
        #expect(page.items.map(\.id) == ["2", "5"])
        #expect(page.total == 2)
        #expect(try await listing.page([], offset: 0, size: 50).items.count == 5)
    }

    @Test func aLibraryOpensOnTheKeptOrderAndNewTitlesTakeTheirPlaces() async throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = Clock()
        let shelf = Shelf([2, 4, 6])
        shelf.serve()
        #expect(try await listing(folder, clock: clock).page([], offset: 0, size: 50).items.map(\.id) == ["2", "4", "6"])

        shelf.set([1, 2, 6])
        clock.now += 3600
        let again = listing(folder, clock: clock)
        var arrived = false
        again.onNewTitles = { arrived = true }
        let opened = try await again.page([], offset: 0, size: 50)
        #expect(opened.items.map(\.id) == ["2", "6"], "the title that left goes, and nothing waits for the new one")
        #expect(opened.total == 2)
        try await until { arrived }
        #expect(try await again.page([], offset: 0, size: 50).items.map(\.id) == ["1", "2", "6"])
    }

    @Test func anOldOrderOrAPlaySinceIsNotOpenedOn() async throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = Clock()
        let shelf = Shelf([2, 3])
        shelf.serve()
        _ = try await listing(folder, clock: clock).page([], offset: 0, size: 50)
        shelf.set([1, 2, 3])
        clock.now += 60
        let played = listing(folder, clock: clock, lastWatched: clock.now - 10)
        #expect(try await played.page([], offset: 0, size: 50).items.map(\.id) == ["1", "2", "3"])
        shelf.set([0, 1, 2, 3])
        clock.now += ForYouListing.freshFor + 1
        #expect(try await listing(folder, clock: clock).page([], offset: 0, size: 50).items.map(\.id) == ["0", "1", "2", "3"])
    }

    @Test func anOldOrderIsOpenedOnWhenTheServerIsSlowOrFails() async throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = Clock()
        Shelf([1, 2, 3]).serve()
        _ = try await listing(folder, clock: clock).page([], offset: 0, size: 50)
        clock.now += 2 * ForYouListing.freshFor
        LibraryStubProtocol.route(all) { request in
            guard let ids = request.query("id") else { return .init(status: 404, body: "", delay: 0) }
            let items = ids.split(separator: ",").map { #"{"ratingKey":"\#($0)","type":"movie","title":"Film"}"# }.joined(separator: ",")
            return .init(body: #"{"MediaContainer":{"Metadata":[\#(items)]}}"#)
        }
        #expect(try await listing(folder, clock: clock).page([], offset: 0, size: 50).items.count == 3)
        #expect(try await listing(folder, clock: clock).page([], offset: 0, size: 50, settling: .renew).items.count == 3)
    }

    @Test func aFirstVisitDoesNotWaitForASlowHistory() async throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        Shelf([1, 2, 3]).serve()
        LibraryStubProtocol.route("/status/sessions/history/all") { _ in .init(delay: 6) }
        let started = ContinuousClock.now
        #expect(try await listing(folder, clock: Clock()).page([], offset: 0, size: 50).items.map(\.id) == ["1", "2", "3"])
        #expect(ContinuousClock.now - started < .seconds(4))
    }

    @Test func anOrderHoldsStillUntilTheLibraryIsOpenedAgainOrRenewed() async throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = Clock()
        let shelf = Shelf([2, 3])
        shelf.serve()
        let listing = listing(folder, clock: clock)
        _ = try await listing.page([], offset: 0, size: 50, settling: .reopen)
        shelf.set([1, 2, 3])
        #expect(try await listing.page([], offset: 0, size: 50, settling: .reopen).items.map(\.id) == ["2", "3"])
        #expect(!listing.isDue)
        #expect(try await listing.page([], offset: 0, size: 50, settling: .renew).items.map(\.id) == ["1", "2", "3"])
        clock.now += ForYouListing.settledFor + 1
        #expect(listing.isDue)
    }

    @Test func newTitlesArePlacedAndTheRestStaysPut() {
        #expect(ForYouListing.placing(["9", "1", "2", "8"], in: ["2", "1", "7"]) == ["9", "2", "1", "8", "7"])
        #expect(ForYouListing.placing([], in: ["2"]) == ["2"])
        #expect(ForYouListing.placing(["3", "2", "1", "4"], in: ["1"]) == ["3", "2", "1", "4"])
    }

    @Test func keptOrdersAreForgottenWithTheViewerAndPrunedByAge() throws {
        let folder = folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = Clock()
        let store = ForYouStore(directory: folder, server: { "machine" }, now: { clock.now })
        var record = ForYouRecord()
        record.order = ["1", "2"]
        store.save(record, for: "1")
        store.save(record, for: "2")
        #expect(ForYouStore(directory: folder, server: { "machine" }, now: { clock.now }).record("1").order == ["1", "2"])
        #expect(ForYouStore(directory: folder, server: { "other" }, now: { clock.now }).record("1").order.isEmpty)
        clock.now += 200 * 24 * 60 * 60
        _ = store.record("1")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count <= 1)
        store.forgetAll()
        #expect(store.record("1").order.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }
}
