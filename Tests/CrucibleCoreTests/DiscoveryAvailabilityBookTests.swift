import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import CrucibleCore

/// A Discover title the library has must be answered with its rating key even when Seerr says it arrived without naming
/// one, as Overseerr does between a finished download and Plex's own scan.
@MainActor
struct DiscoveryAvailabilityBookTests {
    private final class SeerrReplies: @unchecked Sendable {
        private let lock = NSLock()
        private var status = 5
        private var held = false
        private var reached = false

        var movieStatus: Int {
            get { lock.withLock { status } }
            set { lock.withLock { status = newValue } }
        }

        /// Keeps the movie's answer back until it is let go, so a test can act while the lookup is on its way.
        var holding: Bool {
            get { lock.withLock { held } }
            set { lock.withLock { held = newValue } }
        }

        /// Whether the movie was asked for since the test began.
        var asked: Bool {
            get { lock.withLock { reached } }
            set { lock.withLock { reached = newValue } }
        }

        func movie() -> String {
            """
            {"id": 38, "title": "Eternal Sunshine of the Spotless Mind", "releaseDate": "2004-03-19",
             "mediaInfo": {"id": 3, "tmdbId": 38, "mediaType": "movie", "status": \(movieStatus)}}
            """
        }
    }

    @MainActor
    private final class Book {
        let plex: DetailStubServer
        let replies: SeerrReplies
        let account: SeerrAccount
        let book: DiscoveryAvailabilityBook

        init() async {
            plex = DetailStubServer()
            replies = SeerrReplies()
            let replies = replies
            let transport = SeerrTransport { request in
                let path = request.url?.path ?? ""
                let body: String
                switch path {
                case "/api/v1/movie/38":
                    replies.asked = true
                    while replies.holding { await Task.yield() }
                    body = replies.movie()
                case "/api/v1/auth/me": body = #"{"id": 1, "displayName": "Test", "permissions": 2}"#
                default:
                    let response = HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: nil)!
                    return (Data("{}".utf8), response)
                }
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
                return (Data(body.utf8), response)
            }
            let client = SeerrClient(
                transport: transport,
                vault: SeerrVault(load: { _ in nil }, save: { _, _ in }, delete: { _ in }),
                plexToken: { nil },
                isAwayFromHome: { false }
            )
            let defaults = UserDefaults(suiteName: "discovery-book-\(UUID().uuidString)")!
            account = SeerrAccount(
                client: client,
                defaults: defaults,
                server: { "test" },
                owner: { "test" },
                standIn: { nil },
                serverRoutes: { ([], nil) }
            )
            let connection = SeerrConnection(address: URL(string: "http://seerr.test")!, auth: .apiKey, user: SeerrUser(id: 1))
            if let data = try? JSONEncoder().encode(connection) {
                defaults.set(data, forKey: "seerr.connection.test.test")
            }
            await account.load()
            let titles = SeerrTitles(client: client, account: account, catalog: { _ in nil })
            book = DiscoveryAvailabilityBook(client: client, titles: titles, account: account)
        }

        var api: APIClient { plex.client }

        var item: DiscoveryItem {
            DiscoveryItem(kind: .movie, ids: TraktIDs(tmdb: 38), title: "Eternal Sunshine of the Spotless Mind", year: 2004)
        }

        func replyWithTheMovie() {
            plex.reply(path: "/hubs/search", body: [
                "MediaContainer": [
                    "size": 1,
                    "Hub": [[
                        "type": "search", "title": "Movies", "size": 1,
                        "Metadata": [[
                            "ratingKey": "9345", "type": "movie", "year": 2004,
                            "title": "Eternal Sunshine of the Spotless Mind",
                            "Guid": [["id": "tmdb://38"]],
                        ]],
                    ]],
                ],
            ])
        }

        func replyWithoutTheMovie() {
            plex.reply(path: "/hubs/search", body: ["MediaContainer": ["size": 0]])
        }
    }

    @Test func aFreshAskNamesTheServersKeyWhenSeerrNamesNone() async {
        let world = await Book()
        world.replyWithTheMovie()
        #expect(world.account.isConnected)
        let answer = await world.book.availability(for: world.item, api: world.api, fresh: true)
        #expect(answer == .onServer(ratingKey: "9345"))
    }

    @Test func aFreshAskDoesNotInventAKeyTheServerCannotName() async {
        let world = await Book()
        world.replyWithoutTheMovie()
        let answer = await world.book.availability(for: world.item, api: world.api, fresh: true)
        #expect(answer == .inSeerr(.available))
    }

    @Test func aFreshAskDoesNotServeTheStaleStateOfADownload() async {
        let world = await Book()
        world.replyWithTheMovie()
        world.replies.movieStatus = 2
        let stale = await world.book.availability(for: world.item, api: world.api)
        #expect(stale == .inSeerr(.pending))
        #expect(world.book.cached(for: world.item) == .inSeerr(.pending))

        world.replies.movieStatus = 5
        let fresh = await world.book.availability(for: world.item, api: world.api, fresh: true)
        #expect(fresh == .onServer(ratingKey: "9345"))
        #expect(world.book.cached(for: world.item) == .onServer(ratingKey: "9345"))
    }

    @Test func anAnswerOvertakenByAnInvalidationIsNotKept() async {
        let world = await Book()
        world.replyWithTheMovie()
        world.replies.movieStatus = 2
        world.replies.holding = true
        let book = world.book
        let item = world.item
        let api = world.api
        let overtaken = Task { await book.availability(for: item, api: api) }
        while !world.replies.asked { await Task.yield() }
        book.invalidate(item)
        world.replies.movieStatus = 5
        world.replies.holding = false
        _ = await overtaken.value
        #expect(book.cached(for: item) == nil)
    }
}
