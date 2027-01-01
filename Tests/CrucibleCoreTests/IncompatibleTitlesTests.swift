import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import CrucibleCore

extension SavedSessionSuites {
    /// The rules that take a title the app cannot play out of every device: what a mark hides, and what the label write
    /// through the server carries. The server's own answers are exercised against a stub in the app's UI tests; here nothing
    /// touches the network, so these run beside every other suite, and each forgets its marks before it ends: another suite's
    /// library would leave the same titles out.
    @Suite(.serialized)
    @MainActor
    final class IncompatibleTitlesTests {
        init() {
            IncompatibleTitles.forgetServer()
        }

        private static func item(
            _ ratingKey: String,
            type: String = "movie",
            series: String? = nil,
            season: String? = nil,
            section: Int = 1
        ) -> PlexMetadata {
            PlexMetadata(
                ratingKey: ratingKey,
                key: "/library/metadata/\(ratingKey)",
                type: type,
                title: "Title \(ratingKey)",
                grandparentTitle: series == nil ? nil : "Show",
                grandparentRatingKey: series,
                grandparentThumb: nil,
                grandparentArt: nil,
                parentTitle: season == nil ? nil : "Season 1",
                parentRatingKey: season,
                parentThumb: nil,
                parentIndex: nil,
                index: nil,
                year: 2001,
                summary: nil,
                tagline: nil,
                contentRating: nil,
                studio: nil,
                rating: nil,
                audienceRating: nil,
                duration: nil,
                viewOffset: nil,
                viewCount: nil,
                lastViewedAt: nil,
                viewedAt: nil,
                accountID: nil,
                deviceID: nil,
                addedAt: nil,
                originallyAvailableAt: nil,
                thumb: nil,
                art: nil,
                leafCount: nil,
                viewedLeafCount: nil,
                childCount: nil,
                librarySectionID: section,
                librarySectionTitle: "Library",
                Genre: nil,
                Role: nil,
                Director: nil,
                Writer: nil,
                Media: nil,
                Marker: nil,
                Related: nil
            )
        }

        private static func mark(_ ratingKey: String, type: String = "movie", reason: IncompatibleTitles.Reason = .manual) -> IncompatibleTitles.Mark {
            .init(ratingKey: ratingKey, title: "Title \(ratingKey)", type: type, thumb: nil, sectionId: "1", reason: reason, markedAt: Date(), shared: true)
        }

        @Test func aMarkLeavesItsTitleOutAndStaysOutUntilItIsForgotten() {
            defer { IncompatibleTitles.forgetServer() }
            IncompatibleTitles.restore([Self.mark("42")])
            #expect(IncompatibleTitles.isHidden("42"))
            #expect(IncompatibleTitles.shown([Self.item("42"), Self.item("43")]).map(\.id) == ["43"])

            IncompatibleTitles.forgetServer()
            #expect(!IncompatibleTitles.isHidden("42"))
            #expect(IncompatibleTitles.count == 0)
        }

        @Test func aMarkedSeriesTakesItsSeasonsAndEpisodesWithIt() {
            defer { IncompatibleTitles.forgetServer() }
            IncompatibleTitles.restore([Self.mark("7", type: "show")])
            let episode = Self.item("8", type: "episode", series: "7", season: "6")
            let season = Self.item("6", type: "season", series: "7")
            #expect(IncompatibleTitles.hides(episode))
            #expect(IncompatibleTitles.hides(season))
            #expect(!IncompatibleTitles.hides(Self.item("9", type: "movie")))
            #expect(IncompatibleTitles.shown([Self.item("9"), episode]).count == 1)
        }

        @Test func aMarkedEpisodeLeavesItsShowAlone() {
            defer { IncompatibleTitles.forgetServer() }
            IncompatibleTitles.restore([Self.mark("8", type: "episode")])
            let show = Self.item("7", type: "show")
            let other = Self.item("8", type: "episode", series: "7")
            #expect(!IncompatibleTitles.hides(show))
            #expect(IncompatibleTitles.hides(other))
        }

        @Test func theMarksOfOneServerAreNotTheMarksOfAnother() {
            let original = ServerBootstrap.savedMachineIdentifier
            defer {
                IncompatibleTitles.forgetServer()
                if let original {
                    ServerBootstrap.saveServer(uri: URL(string: "http://plex.test:32400")!, name: "Test", machineIdentifier: original)
                }
            }
            let first = UUID().uuidString
            let second = UUID().uuidString
            ServerBootstrap.saveServer(uri: URL(string: "http://plex.test:32400")!, name: "Test", machineIdentifier: first)
            IncompatibleTitles.restore([Self.mark("42")])
            #expect(IncompatibleTitles.isHidden("42"))

            ServerBootstrap.saveServer(uri: URL(string: "http://plex.test:32400")!, name: "Test", machineIdentifier: second)
            #expect(!IncompatibleTitles.isHidden("42"), "a rating key means nothing against another server")
        }

        @Test func writingLabelsSendsEveryOneAndLocksThem() throws {
            let endpoint = PlexEndpoint.setLabels(sectionId: "1", ratingKey: "42", type: 1, labels: ["Holiday", IncompatibleTitles.label])
            #expect(endpoint.method == "PUT")
            #expect(endpoint.path == "/library/sections/1/all")
            let request = try endpoint.urlRequest(baseURL: URL(string: "http://plex.test:32400")!, token: "token")
            let query = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
            #expect(value("id") == "42")
            #expect(value("type") == "1")
            #expect(value("label[0].tag.tag") == "Holiday")
            #expect(value("label[1].tag.tag") == IncompatibleTitles.label)
            #expect(value("label.locked") == "1")
        }

        /// A server of one show library, whose label is on `labelled`, or which fails whoever asks for `broken`.
        private func server(labelled: [PlexMetadata], broken: String? = nil) -> DetailStubServer {
            let server = DetailStubServer()
            server.reply(path: "/library/sections/1/label", body: ["MediaContainer": ["Directory": [["key": "77", "title": IncompatibleTitles.label]]]])
            if let broken {
                server.failTransport(path: broken)
            } else {
                server.reply(path: "/library/sections/1/all", query: "type=1,2,3,4", items: labelled.map(DetailFixtures.json))
            }
            return server
        }

        @Test func aMarkedEpisodeIsStillMarkedAfterTheServerWasAsked() async throws {
            let server = server(labelled: [Self.item("8", type: "episode", series: "7"), Self.item("10", type: "episode", series: "7")])
            let labelled = try #require(await IncompatibleTitles.labelled(in: ["1"], api: server.client))
            let marks = IncompatibleTitles.agreed([Self.mark("8", type: "episode", reason: .failedPlayback), Self.mark("9", type: "episode")], with: labelled)
            #expect(marks.map(\.ratingKey) == ["8", "10"], "nine lost its label on another device and ten got one there")
            #expect(marks.first?.reason == .failedPlayback)
        }

        @Test(arguments: ["/library/sections/1/label", "/library/sections/1/all"])
        func aLibraryThatDoesNotAnswerForgetsNoMark(path: String) async throws {
            let labelled = try #require(await IncompatibleTitles.labelled(in: ["1"], api: server(labelled: [], broken: path).client))
            #expect(IncompatibleTitles.agreed([Self.mark("8", type: "episode")], with: labelled).map(\.ratingKey) == ["8"])
        }

        @Test func aServerThatDoesNotSayWhatItHasIsNotAsked() async {
            #expect(await IncompatibleTitles.labelled(in: [], api: server(labelled: []).client) == nil)
        }
    }
}
