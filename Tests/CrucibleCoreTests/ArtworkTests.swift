@testable import CrucibleCore
import Foundation
import Testing

private typealias F = HomeFixtures

private func choice(_ key: String, selected: Bool = false) -> [String: Any] {
    ["key": "https://image.example\(key)", "ratingKey": "https://image.example\(key)", "thumb": "https://small.example\(key)",
     "selected": selected, "provider": "com.plexapp.agents.themoviedb"]
}

@MainActor
struct ArtworkPlaceTests {
    private func roles(_ item: PlexMetadata, isOwner: Bool = true) -> [String] {
        ArtworkPlace.places(of: item, isOwner: isOwner).map { "\($0.role.rawValue):\($0.ratingKey)" }
    }

    @Test func everyKindOfTitleOffersThePicturesItsCardMayShow() {
        #expect(roles(F.item("1", type: "movie")) == ["poster:1", "background:1"])
        #expect(roles(F.item("2", type: "show")) == ["poster:2", "background:2"])
        #expect(roles(F.item("3", type: "season", fields: ["parentRatingKey": "2"])) == ["season:3", "show:2", "background:2"])
        let episode = F.item("4", type: "episode", fields: ["parentRatingKey": "3", "grandparentRatingKey": "2", "viewCount": 1])
        #expect(roles(episode) == ["episode:4", "season:3", "show:2", "background:2"])
        #expect(roles(F.item("5", type: "collection")).isEmpty)
    }

    @Test func nobodyButTheOwnerIsOfferedAny() {
        #expect(roles(F.item("1", type: "movie"), isOwner: false).isEmpty)
    }
}

@MainActor
struct ArtworkChooserTests {
    private func settled(_ chooser: ArtworkChooser) async {
        for _ in 0..<400 where chooser.phase == .loading { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func thePictureInUseComesFirstAndEachOnlyOnce() async throws {
        let server = DetailStubServer()
        server.reply(path: "/library/metadata/1/posters", body: ["MediaContainer": ["Metadata": [choice("/a"), choice("/b", selected: true), choice("/a"), choice("/c")]]])
        let chooser = try #require(ArtworkChooser(item: F.item("1", type: "movie"), api: server.client, isOwner: true))
        chooser.load()
        await settled(chooser)
        #expect(chooser.choices.map(\.id) == ["https://image.example/b", "https://image.example/a", "https://image.example/c"])
        #expect(chooser.looked?.id == "https://image.example/b")
        #expect(!chooser.canUse)
    }

    @Test func lookingChangesNothingUntilThePictureIsUsed() async throws {
        let server = DetailStubServer()
        server.reply(path: "/library/metadata/1/posters", body: ["MediaContainer": ["Metadata": [choice("/a", selected: true), choice("/b")]]])
        server.reply(path: "/library/metadata/1/arts", body: ["MediaContainer": ["Metadata": [choice("/z", selected: true)]]])
        server.reply(path: "/library/metadata/1/poster")
        let chooser = try #require(ArtworkChooser(item: F.item("1", type: "movie"), api: server.client, isOwner: true))
        chooser.load()
        await settled(chooser)
        chooser.look(at: "https://image.example/b")
        #expect(chooser.canUse)
        #expect(!server.requestedURLs.contains { $0.contains("/poster?") })
        chooser.show(chooser.places[1])
        await settled(chooser)
        #expect(chooser.looked?.id == "https://image.example/z")
        chooser.show(chooser.places[0])
        #expect(chooser.looked?.id == "https://image.example/b")
        try await chooser.use()
        let sent = try #require(server.requestedURLs.first { $0.contains("/library/metadata/1/poster?") })
        #expect(sent.removingPercentEncoding?.contains("url=https://image.example/b") == true)
    }

    @Test func aRefusedListCanBeAskedForAgain() async throws {
        let server = DetailStubServer()
        server.reply(path: "/library/metadata/1/posters", status: 403)
        let chooser = try #require(ArtworkChooser(item: F.item("1", type: "movie"), api: server.client, isOwner: true))
        chooser.load()
        await settled(chooser)
        guard case .failed = chooser.phase else { return #expect(Bool(false), "the refusal was not told") }
        server.reply(path: "/library/metadata/1/posters", body: ["MediaContainer": ["Metadata": [choice("/a", selected: true)]]])
        chooser.load()
        #expect(chooser.phase == .loading)
        await settled(chooser)
        #expect(chooser.choices.count == 1)
    }

    @Test func aCardThatStandsForItsShowOpensOnTheShowsPoster() throws {
        let episode = F.item("4", type: "episode", fields: ["parentRatingKey": "3", "grandparentRatingKey": "2", "viewCount": 1])
        let api = DetailStubServer().client
        #expect(try #require(ArtworkChooser(item: episode, asPoster: true, api: api, isOwner: true)).place.role == .show)
        #expect(try #require(ArtworkChooser(item: episode, api: api, isOwner: true)).place.role == .episode)
        #expect(ArtworkChooser(item: episode, api: api, isOwner: false) == nil)
    }
}
