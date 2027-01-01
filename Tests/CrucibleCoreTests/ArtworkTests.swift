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

@MainActor
struct ArtworkOriginalTests {
    private static let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0] + Array(repeating: 7, count: 40))

    private func chooser(_ choices: [[String: Any]], _ server: DetailStubServer) async throws -> ArtworkChooser {
        server.reply(path: "/library/metadata/1/posters", body: ["MediaContainer": ["Metadata": choices]])
        let chooser = try #require(ArtworkChooser(item: F.item("1", type: "movie"), api: server.client, isOwner: true))
        chooser.load()
        for _ in 0..<400 where chooser.phase == .loading { try? await Task.sleep(for: .milliseconds(5)) }
        return chooser
    }

    @Test func whatIsSavedIsTheWholeFileAndNotTheSmallCopy() async throws {
        let server = DetailStubServer()
        server.reply(path: "/library/metadata/1/file", file: Self.jpeg)
        let choice: [String: Any] = ["key": "/library/metadata/1/file?url=metadata%3A%2F%2Fposters%2Fa", "ratingKey": "metadata://posters/a", "thumb": "/small"]
        let chooser = try await chooser([choice], server)
        let original = try await chooser.original(of: chooser.choices[0])
        #expect(original.data == Self.jpeg)
        #expect(original.format == .jpeg)
        #expect(server.requestedURLs.last?.hasSuffix("/library/metadata/1/file?url=metadata%3A%2F%2Fposters%2Fa") == true)
    }

    @Test func aPictureKeptUnderTheServersOwnNameIsAskedForThroughItsTitle() async throws {
        let server = DetailStubServer()
        server.reply(path: "/library/metadata/1/file", file: Self.jpeg)
        let chooser = try await chooser([["key": "upload://posters/a&b", "ratingKey": "upload://posters/a&b"]], server)
        _ = try await chooser.original(of: chooser.choices[0])
        #expect(server.requestedURLs.last?.hasSuffix("/library/metadata/1/file?url=upload%3A%2F%2Fposters%2Fa%26b") == true)
    }

    @Test func aPictureIsAskedForThroughThePlaceItWasPickedInThoughAnotherIsShownNow() async throws {
        let server = DetailStubServer()
        server.reply(path: "/library/metadata/7/file", file: Self.jpeg)
        let chooser = try await chooser([["key": "upload://posters/a", "ratingKey": "upload://posters/a"]], server)
        _ = try await chooser.original(of: chooser.choices[0], in: ArtworkPlace(ratingKey: "7", role: .season))
        #expect(server.requestedURLs.last?.contains("/library/metadata/7/file?") == true)
    }

    @Test func anAnswerThatIsNoPictureIsAFailure() async throws {
        let server = DetailStubServer()
        server.reply(path: "/page", file: Data("<html>sign in</html>".utf8))
        let chooser = try await chooser([["key": "/page", "ratingKey": "a"], ["key": "/gone", "ratingKey": "b"]], server)
        await #expect(throws: (any Error).self) { try await chooser.original(of: chooser.choices[0]) }
        await #expect(throws: (any Error).self) { try await chooser.original(of: chooser.choices[1]) }
    }

    @Test func aFileIsNamedAfterItsTitleAndWhatItIs() throws {
        let place = ArtworkPlace(ratingKey: "1", role: .background)
        let png = try ArtworkOriginal(data: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]))
        #expect(png.fileName(title: "Face/Off", place: place, number: 3) == "Face Off Background 3.png")
        #expect(try ArtworkOriginal(data: Data("RIFF1234WEBPVP8 ".utf8)).format == .webp)
        #expect(try ArtworkOriginal(data: Self.jpeg).fileName(title: String(repeating: "a", count: 300), place: place, number: 1).count == 84)
    }
}
