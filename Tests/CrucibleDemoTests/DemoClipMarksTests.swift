@testable import CrucibleCore
import Foundation
import Testing

/// Marks put down by one device and picked up by another, over a whole server: the demo's always, and a real Plex Media Server when
/// `CRUCIBLE_LIVE_PLEX` names one that may be written to.
@MainActor
struct DemoClipMarksTests {
    @Test func aMomentMarkedOnOneDeviceWaitsOnAnother() async throws {
        let demo = try await DemoHarness.start()
        try await exchange(over: demo.api, films: ["1003", "1005"])
        await demo.stop()
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CRUCIBLE_LIVE_PLEX"] != nil))
    func aRealServerCarriesTheMarks() async throws {
        let address = try #require(ProcessInfo.processInfo.environment["CRUCIBLE_LIVE_PLEX"].flatMap(URL.init(string:)))
        let api = APIClient(baseURL: address, token: "none")
        let films = try await api.requestContainer(.sectionItems(sectionId: "1", size: 2)).Metadata ?? []
        try await exchange(over: api, films: films.compactMap(\.ratingKey))
    }

    private func exchange(over api: APIClient, films: [String]) async throws {
        try #require(films.count == 2)
        let (television, phone) = (ClipMarkDesk(), ClipMarkDesk())
        let own = try await PlaylistsFeed.playlists(api: api).map(\.id)
        #expect(try await phone.waiting(api: api).isEmpty)

        try await television.add(ClipMark(ratingKey: films[0], seconds: 61.26), api: api)
        async let second: Void = television.add(ClipMark(ratingKey: films[1], seconds: 90), api: api)
        async let third: Void = television.add(ClipMark(ratingKey: films[0], seconds: 120), api: api)
        _ = try await (second, third)
        let waiting = try await phone.waiting(api: api)
        #expect(Set(waiting.map(\.id)) == ["\(films[0])@61.3", "\(films[1])@90.0", "\(films[0])@120.0"], "presses in quick succession all land")
        #expect(waiting.allSatisfy { $0.item.ratingKey == $0.mark.ratingKey && !$0.title.isEmpty })
        #expect(try await PlaylistsFeed.playlists(api: api).map(\.id) == own, "the playlist behind the marks is not among the viewer's own")

        try await phone.remove("\(films[1])@90.0", api: api)
        #expect(try await television.waiting(api: api).map(\.mark.ratingKey) == [films[0], films[0]])
        let sheet = try #require(try await PlaylistsFeed.all(api: api).first { ClipMarkList(playlist: $0) != nil })
        #expect(try await PlaylistsFeed.items(inPlaylist: sheet.id, api: api).map(\.ratingKey) == [films[0]], "a title leaves with its last moment")

        for clip in waiting { try await phone.remove(clip.id, api: api) }
        #expect(try await PlaylistsFeed.all(api: api).allSatisfy { ClipMarkList(playlist: $0) == nil }, "the playlist goes with the last mark")
    }
}
