import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import CrucibleCore

@Suite("Library clean-up")
struct LibraryCleanupTests {
    private static func media(_ id: Int, container: String, height: Int, bitrate: Int = 1000, video: String = "h264", audio: String = "aac", size: Int64 = 1_000_000, file: String? = nil) -> [String: Any] {
        ["id": id, "container": container, "height": height, "bitrate": bitrate, "videoCodec": video, "audioCodec": audio,
         "Part": [["id": id * 10, "key": "/library/parts/\(id * 10)/file.\(container)", "size": size, "file": file ?? "/m/\(id).\(container)"]]]
    }

    private static func video(_ id: String, _ title: String, seconds: Int, media: [[String: Any]]? = nil, guid: String? = nil, type: String = "movie",
                              viewCount: Int? = nil) -> PlexMetadata {
        var fields: [String: Any] = [
            "ratingKey": id, "title": title, "duration": seconds * 1000, "type": type,
            "guid": guid ?? "local://\(id)",
            "Media": media ?? [Self.media(Int(id) ?? 1, container: "mp4", height: 480)],
        ]
        if let viewCount { fields["viewCount"] = viewCount }
        return DetailFixtures.item(fields)
    }

    private static func versions(_ media: [[String: Any]]) -> [PlexMedia] {
        video("1", "A", seconds: 600, media: media).Media ?? []
    }

    private let phone = PlaybackCapabilities(decodesHEVC: true, decodesAV1: false, showsHDR: true)
    private let mpv = PlaybackCapabilities(decodesHEVC: true, decodesAV1: true, showsHDR: true, playsEveryFile: true)

    @Test func playbackPrefersAVersionTheDevicePlaysAsItIsThenTheSharperOne() {
        let media = Self.versions([
            Self.media(1, container: "mkv", height: 2160, bitrate: 20000),
            Self.media(2, container: "mp4", height: 720),
            Self.media(3, container: "mp4", height: 1080),
        ])
        #expect(MediaVersions.preferredIndex(media, capabilities: phone) == 2)
        #expect(MediaVersions.preferredIndex(media, capabilities: mpv) == 0)
        #expect(MediaVersions.preferredIndex(Self.versions([Self.media(1, container: "avi", height: 480), Self.media(2, container: "avi", height: 480)]), capabilities: phone) == 0)
        #expect(MediaVersions.preferredIndex([], capabilities: phone) == nil)
    }

    @Test func theTranscoderIsToldWhichVersionToConvert() throws {
        let url = try #require(StreamResolver.transcodeURL(from: ServerAddressBook(baseURL: URL(string: "http://h:32400")!, token: "t"), ratingKey: "9", mediaIndex: 2, session: "s",
                                                          startSecs: nil, subtitlesMode: "none"))
        #expect(url.absoluteString.contains("&mediaIndex=2&partIndex=0&"))
    }

    @Test func groupsCopiesBestFirstAndLeavesDifferentVideosApart() {
        let items = [
            Self.video("1", "Scene", seconds: 600, media: [Self.media(1, container: "avi", height: 480, size: 700)]),
            Self.video("2", "Scene", seconds: 600, media: [Self.media(2, container: "mp4", height: 1080, size: 2000)]),
            Self.video("3", "Scene", seconds: 900),
            Self.video("4", "Other", seconds: 60),
            Self.video("5", "Scene", seconds: 601, media: [Self.media(5, container: "mkv", height: 480, size: 300)]),
        ]
        let groups = LibraryCleanup.duplicateGroups(items)
        #expect(groups.map { $0.copies.map(\.id) } == [["2", "5", "1"]])
        #expect(groups[0].spareBytes == 1000)
    }

    @Test func aMergeKeepsTheWatchedCopysStateElseTheBestCopy() {
        let unwatched = DuplicateGroup(copies: [Self.video("2", "A", seconds: 60), Self.video("1", "A", seconds: 60)])
        #expect(unwatched.mergeTarget.id == "2")
        let watched = DuplicateGroup(copies: [Self.video("2", "A", seconds: 60), Self.video("1", "A", seconds: 60, viewCount: 3)])
        #expect(watched.mergeTarget.id == "1")
    }

    @Test func theReportFindsVersionsShortVideosUnmatchedTitlesAndWhatResearchLeft() {
        let items = [
            Self.video("1", "Long", seconds: 3000, guid: "plex://movie/1"),
            Self.video("2", "Sample", seconds: 12, guid: "plex://movie/2"),
            Self.video("3", "Two Files", seconds: 3000, media: [Self.media(31, container: "avi", height: 480), Self.media(32, container: "mp4", height: 1080)], guid: "plex://movie/3"),
            Self.video("4", "Unknown", seconds: 3000),
            Self.video("5", "Young?", seconds: 3000, guid: "plex://movie/5"),
        ]
        let states = [
            ResearchState(ratingKey: "4", state: "attention", note: "The model could not identify it"),
            ResearchState(ratingKey: "5", state: "refused", note: "Not researched"),
            ResearchState(ratingKey: "1", state: "matched", note: nil),
            ResearchState(ratingKey: "99", state: "attention", note: "gone from Plex"),
        ]
        let report = LibraryCleanup.report(items: items, states: states, matchesTitles: true)
        #expect(report.total == 5)
        #expect(report.versions.map(\.id) == ["3"])
        #expect(report.short.map(\.id) == ["2"])
        #expect(report.unmatched.map(\.id) == ["4"])
        #expect(report.needsLook.map(\.id) == ["4"])
        #expect(report.refused.map(\.id) == ["5"])
        #expect(report.notes == ["4": "The model could not identify it", "5": "Not researched"])
        #expect(report.kinds == [.versions, .unmatched, .needsLook, .refused, .short])
        #expect(LibraryCleanup.spareVersions(of: items[2]).map(\.id) == [31])

        let agentless = LibraryCleanup.report(items: items, states: nil, matchesTitles: false)
        #expect(agentless.unmatched.isEmpty && !agentless.hasResearch && agentless.needsLook.isEmpty)
    }

    @Test func mergeSplitAndVersionDeletionHitThePlexRoutes() throws {
        let server = URL(string: "http://192.168.1.5:32400")!
        let merge = try PlexEndpoint.mergeItems(ratingKey: "7", others: ["8", "9"]).urlRequest(baseURL: server, token: "tok")
        #expect(merge.httpMethod == "PUT")
        #expect(merge.url?.path == "/library/metadata/7/merge")
        #expect(URLComponents(url: merge.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "ids" }?.value == "8,9")
        let split = try PlexEndpoint.splitItem(ratingKey: "7").urlRequest(baseURL: server, token: "tok")
        #expect(split.httpMethod == "PUT" && split.url?.path == "/library/metadata/7/split")
        let version = try PlexEndpoint.deleteMedia(ratingKey: "7", mediaId: 31).urlRequest(baseURL: server, token: "tok")
        #expect(version.httpMethod == "DELETE" && version.url?.path == "/library/metadata/7/media/31")
    }

    @Test func aSelectionOffersOwnerToolsToTheOwnerAndMergesOnlyVideos() {
        let films = [Self.video("1", "A", seconds: 60), Self.video("2", "A", seconds: 60, viewCount: 1)]
        #expect(LibraryBatchAction.offered(for: films, tools: [], hasResearch: true) == [.markWatched, .markUnwatched, .addToPlaylist])
        #expect(LibraryBatchAction.offered(for: films, tools: Set(OwnerTool.allCases), hasResearch: false) == [.markWatched, .markUnwatched, .addToPlaylist, .merge, .refresh, .analyze, .delete])
        #expect(LibraryBatchAction.offered(for: [films[0]], tools: [], hasResearch: false) == [.markWatched, .addToPlaylist])
        #expect(LibraryBatchAction.offered(for: [films[1]], tools: [], hasResearch: false) == [.markUnwatched, .addToPlaylist])
        #expect(LibraryBatchAction.offered(for: [films[0]], tools: Set(OwnerTool.allCases), hasResearch: true).contains(.researchAgain))
        #expect(!LibraryBatchAction.offered(for: [films[0]], tools: Set(OwnerTool.allCases), hasResearch: true).contains(.merge))
        let shows = [Self.video("3", "S", seconds: 0, type: "show"), Self.video("4", "T", seconds: 0, type: "show")]
        #expect(!LibraryBatchAction.offered(for: shows, tools: Set(OwnerTool.allCases), hasResearch: false).contains(.merge))
        #expect(LibraryBatchAction.offered(for: [], tools: Set(OwnerTool.allCases), hasResearch: true).isEmpty)
    }

    @Test func aBatchCountsWhatWentThroughAndKeepsTheFirstRefusal() async {
        struct Refused: Error {}
        let seen = Counter()
        let outcome = await LibraryBatch.each(Array(1...10), progress: { await seen.set($0) }) { number in
            if number % 4 == 0 { throw CompanionError.refused("no \(number)") }
        }
        #expect(outcome.done == 8)
        #expect(outcome.failed == 2)
        #expect(outcome.firstError?.hasPrefix("no ") == true)
        #expect(await seen.value == 10)
    }

    @Test func anActionShowsInTheReportBeforeTheLibraryIsReadAgain() {
        let items = [
            Self.video("1", "Pair", seconds: 600, media: [Self.media(1, container: "avi", height: 480, size: 700)], guid: "plex://movie/1"),
            Self.video("2", "Pair", seconds: 600, media: [Self.media(2, container: "mp4", height: 1080, size: 2000)], guid: "plex://movie/1"),
            Self.video("3", "Trio", seconds: 900, media: [Self.media(3, container: "mp4", height: 480, size: 5000)], guid: "plex://movie/3"),
            Self.video("4", "Trio", seconds: 900, media: [Self.media(4, container: "mp4", height: 720, size: 6000)], guid: "plex://movie/3"),
            Self.video("5", "Trio", seconds: 900, media: [Self.media(5, container: "mp4", height: 1080, size: 7000)], guid: "plex://movie/3"),
            Self.video("6", "Two Files", seconds: 3000, media: [Self.media(61, container: "avi", height: 480), Self.media(62, container: "mp4", height: 1080)], guid: "plex://movie/6"),
            Self.video("7", "Odd", seconds: 3000, guid: "plex://movie/7"),
        ]
        let states = [ResearchState(ratingKey: "7", state: "attention", note: "Could not tell")]
        let report = LibraryCleanup.report(items: items, states: states, matchesTitles: true)
        #expect(report.duplicates.map { $0.copies.map(\.id) } == [["5", "4", "3"], ["2", "1"]])

        var merged = report
        merged.apply(LibraryCleanup.mergeChange(report.duplicates[1]))
        #expect(merged.total == 6)
        #expect(merged.duplicates.map(\.id) == ["5"])

        var trimmed = report
        trimmed.apply(LibraryBatchAction.delete.cleanupChange(for: [items[2]])!)
        #expect(trimmed.duplicates.map { $0.copies.map(\.id) } == [["5", "4"], ["2", "1"]])
        trimmed.apply(.gone(["4"]))
        #expect(trimmed.duplicates.map(\.id) == ["2"])

        var settled = report
        settled.apply(LibraryBatchAction.takeBack.cleanupChange(for: [items[6]])!)
        #expect(settled.needsLook.isEmpty && settled.notes.isEmpty && settled.total == 7)
        settled.apply(.oneVersion(["6"]))
        #expect(settled.versions.isEmpty)

        let pair = [items[0], items[1]]
        #expect(LibraryBatchAction.merge.cleanupChange(for: pair) == .gone(["1"]))
        #expect(LibraryBatchAction.markWatched.cleanupChange(for: pair) == nil)
    }

    private actor Counter {
        var value = 0
        func set(_ new: Int) { value = max(value, new) }
    }
}
