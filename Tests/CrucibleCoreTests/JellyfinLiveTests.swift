@testable import CrucibleCore
import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The whole way from a screen's question to a real Jellyfin server and back:
///
///     CRUCIBLE_JELLYFIN=http://127.0.0.1:8096 CRUCIBLE_JELLYFIN_TOKEN=<file with a token> swift test --filter JellyfinLive
@Suite("Jellyfin live", .enabled(if: ProcessInfo.processInfo.environment["CRUCIBLE_JELLYFIN"] != nil), .serialized)
struct JellyfinLiveTests {
    private let second = ServerSeat(rawValue: 2)
    private let api: APIClient
    private let member: ServerMember
    private let token: String

    private struct Me: Decodable { let id: String }

    init() async throws {
        let environment = ProcessInfo.processInfo.environment
        let address = try #require(environment["CRUCIBLE_JELLYFIN"].flatMap(URL.init(string:)))
        token = try String(contentsOfFile: try #require(environment["CRUCIBLE_JELLYFIN_TOKEN"]), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let asker = JellyfinServer(address: address, token: token, userID: "", deviceID: "live") { request in
            let (data, response) = try await APIClient.send(request)
            return (data, response.statusCode)
        }
        let me = try await asker.ask(Me.self, "/Users/Me")
        member = ServerMember(seat: second, kind: .jellyfin, id: "live", name: "Live", addresses: [URL(string: "http://127.0.0.1:9")!, address], userID: me.id)
        api = APIClient(baseURL: URL(string: "http://127.0.0.1:9")!, token: "none")
        let (member, token) = (member, token)
        ServerFleet.install(ServerFleet(
            [.init(member: member, server: JellyfinPost(member: member, token: token) {
                ServerFleet.current?.moved(member.seat, to: ServerAddressBook(kind: .jellyfin, baseURL: $0, token: token))
            })],
            books: [second: ServerAddressBook(kind: .jellyfin, baseURL: member.addresses[0], token: token)]
        ))
    }

    private func status(_ url: URL?, range: String? = nil) async throws -> (Int, String, Int) {
        var request = URLRequest(url: try #require(url))
        request.setValue(range, forHTTPHeaderField: "Range")
        let (data, response) = try await APIClient.send(request)
        return (response.statusCode, response.value(forHTTPHeaderField: "Content-Type") ?? "", data.count)
    }

    @Test func aLibraryIsReadFromTheFirstAddressThatAnswersToTheVideoItself() async throws {
        defer { ServerFleet.install(nil) }
        let sections = try #require(try await api.requestContainer(.sections).Directory)
        #expect(!sections.isEmpty)
        let films = try #require(sections.first { $0.type == "movie" })
        let section = try #require(films.key)
        let titles = try #require(try await api.requestContainer(.sectionItems(sectionId: section, sort: "titleSort", size: 5)).Metadata)
        let film = try #require(titles.first)
        #expect(ServerSeat.of(film.ratingKey ?? "") == second)
        let detail = try #require(try await api.requestContainer(.metadata(ratingKey: film.ratingKey ?? "")).Metadata?.first)
        #expect(detail.title == film.title)

        let book = await api.addresses
        let thumb = try #require(detail.thumb)
        let poster = try await status(book.picture(thumb, width: 300, height: 450, carriesToken: true))
        #expect(poster.0 == 200 && poster.1.hasPrefix("image/") && poster.2 > 1000)
        let part = try #require(detail.Media?.first?.Part?.first)
        let file = try await status(book.file(part.key), range: "bytes=0-999")
        #expect(file.0 == 206 && file.2 == 1000)

        let resolved = try await StreamResolver.resolve(api: api, ratingKey: film.ratingKey ?? "", startSecs: nil, selectedSubtitleId: nil, selectedAudioStreamId: nil, forceTranscode: true)
        #expect(ServerSeat.of(resolved.sessionId) == second)
        let playlist = try await status(resolved.url)
        #expect(playlist.0 == 200 && playlist.1.contains("mpegurl"))
        try await api.requestVoid(.stopTranscode(session: resolved.sessionId))
    }

    @Test func homeAndSearchComeBackInTime() async throws {
        defer { ServerFleet.install(nil) }
        let clock = ContinuousClock()
        _ = try await api.requestContainer(.hubs())
        for endpoint in [PlexEndpoint.hubs(), .recentlyAdded(start: 0, size: 50), .search(query: "the")] {
            let began = clock.now
            let (data, _) = try await ServerFleet.current!.answer(endpoint) { _ in throw URLError(.cannotConnectToHost) }
            print("\(endpoint.path): \(clock.now - began), \(data.count) bytes")
        }
    }
}
