@testable import CrucibleCore
import Foundation
import Testing

private typealias F = HomeFixtures

/// A preview index with a still every ten seconds, each as many bytes as `sizes` says, filled with its own number.
private func previewIndex(_ sizes: [Int]) -> Data {
    func word(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) } }
    var file = Data([0x89, 0x42, 0x49, 0x46, 0x0D, 0x0A, 0x1A, 0x0A]) + word(0) + word(sizes.count) + word(10_000) + Data(count: 44)
    var offset = 64 + (sizes.count + 1) * 8
    for (number, size) in sizes.enumerated() {
        file += word(number) + word(offset)
        offset += size
    }
    file += word(0xFFFF_FFFF) + word(offset)
    for (number, size) in sizes.enumerated() { file += Data(repeating: UInt8(number % 251), count: size) }
    return file
}

private func title(_ key: String, type: String = "movie", minutes: Int = 100, fields: [String: Any] = [:]) -> PlexMetadata {
    F.item(key, type: type, fields: titleFields(key, type: type, minutes: minutes, fields: fields))
}

private func titleFields(_ key: String, type: String = "movie", minutes: Int = 100, fields: [String: Any] = [:]) -> [String: Any] {
    var all: [String: Any] = ["duration": minutes * 60_000, "guid": "plex://\(type)/\(key)",
                              "Media": [["id": 1, "Part": [["id": 9, "key": "/library/parts/9/file.mkv", "indexes": "sd"]]]]]
    all.merge(fields) { _, new in new }
    return all
}

struct MontagePlanTests {
    @Test func anUnseenTitleShowsItsOpeningAlone() throws {
        let reach = try #require(MontagePlan.reach(into: title("1")))
        #expect(reach.lowerBound == 120)
        #expect(reach.upperBound == 1800)
    }

    @Test func aStartedTitleReachesWhereTheViewerStoppedAndNoFurther() throws {
        let reach = try #require(MontagePlan.reach(into: title("1", fields: ["viewOffset": 50 * 60_000])))
        #expect(reach.upperBound == 3000)
        let early = try #require(MontagePlan.reach(into: title("1", fields: ["viewOffset": 60_000])))
        #expect(early.upperBound == 1800)
    }

    @Test func aWatchedTitleStopsAtItsCredits() throws {
        let watched = title("1", fields: ["viewCount": 1, "Marker": [["type": "credits", "startTimeOffset": 5_400_000, "endTimeOffset": 6_000_000]]])
        #expect(try #require(MontagePlan.reach(into: watched)).upperBound == 5400)
        #expect(try #require(MontagePlan.reach(into: title("1", fields: ["viewCount": 1]))).upperBound == 5640)
    }

    @Test func aRecordingNobodyMatchedShowsMoreOfItself() throws {
        #expect(try #require(MontagePlan.reach(into: title("1", fields: ["guid": "local://1"]))).upperBound == 4200)
    }

    @Test func aTitleTooShortHasNoScenes() {
        #expect(MontagePlan.reach(into: F.item("1", fields: ["duration": 9_000])) == nil)
        #expect(MontagePlan.scenes(of: F.item("1"), index: nil, count: 8).isEmpty)
    }

    @Test func eachStretchGivesTheStillWithTheMostInIt() throws {
        var sizes = [Int](repeating: 100, count: 600)
        sizes[20] = 900
        sizes[599] = 5000
        let scenes = MontagePlan.scenes(of: title("1"), index: try #require(BIFIndex(previewIndex(sizes))), count: 8)
        #expect(scenes.count == 8)
        #expect(scenes[0].seconds == 200)
        #expect(scenes.allSatisfy { $0.seconds >= 120 && $0.seconds <= 1800 })
        #expect(scenes.map(\.seconds) == scenes.map(\.seconds).sorted())
    }

    @Test func aPictureThatComesRoundAgainIsShownOnce() throws {
        let sizes = (0..<600).map { 100 + $0 % 15 }
        let index = try #require(BIFIndex(previewIndex(sizes)))
        let scenes = MontagePlan.scenes(of: title("1"), index: index, count: 8)
        #expect(Set(scenes.compactMap { if case .bytes(let range, _)? = $0.still { range.count } else { nil } }).count == 8)
    }

    @Test func anIntroGivesNoScene() throws {
        var sizes = [Int](repeating: 100, count: 600)
        sizes[20] = 900
        let item = title("1", fields: ["Marker": [["type": "intro", "startTimeOffset": 190_000, "endTimeOffset": 230_000]]])
        let index = try #require(BIFIndex(previewIndex(sizes)))
        #expect(MontagePlan.scenes(of: item, index: index, count: 8).allSatisfy { !(190...230).contains($0.seconds) })
        #expect(MontagePlan.scenes(of: item, index: nil, count: 8).allSatisfy { !(190...230).contains($0.seconds) && $0.still == nil })
    }

    @Test func aShowNobodyStartedShowsItsFirstEpisode() {
        let leaves = [title("s", type: "episode", fields: ["parentIndex": 0]), title("1", type: "episode"), title("2", type: "episode")]
        #expect(MontagePlan.episodes(of: leaves).map(\.id) == ["1"])
        #expect(MontagePlan.episodes(of: [leaves[0]]).map(\.id) == ["s"])
        #expect(MontagePlan.episodes(of: []).isEmpty)
    }

    @Test func aStartedShowSpreadsOverWhatWasWatchedAndTheNextEpisode() {
        let leaves = (1...20).map { title("\($0)", type: "episode", fields: $0 <= 9 ? ["viewCount": 1] : [:]) }
        #expect(MontagePlan.episodes(of: leaves).map(\.id) == ["1", "4", "7", "10"])
        #expect(MontagePlan.episodes(of: Array(leaves[8...])).map(\.id) == ["9", "10"])
    }

    @Test func scenesAreSharedOutEvenly() {
        #expect(MontagePlan.share(among: 1) == [8])
        #expect(MontagePlan.share(among: 3) == [3, 3, 2])
        #expect(MontagePlan.share(among: 0).isEmpty)
    }

    @Test func onlyWhatHasAPictureIsASubject() {
        #expect(MontageSubject(title("1"))?.kind == .single)
        #expect(MontageSubject(F.item("1", type: "show"))?.kind == .series)
        #expect(MontageSubject(F.item("1", type: "album")) == nil)
        #expect(MontageSubject(F.item("trakt:1")) == nil)
        #expect(MontageSubject(ratingKey: nil, type: "movie") == nil)
    }
}

struct MontageMotionTests {
    @Test func stillsFollowEachOtherAndComeRound() {
        #expect(MontageMotion.pose(at: 0, count: 3) == MontageMotion.Pose(still: 0, next: 1, blend: 0, progress: 0, nextProgress: 0))
        #expect(MontageMotion.pose(at: MontageMotion.hold * 3 + 0.01, count: 3).still == 0)
        #expect(MontageMotion.pose(at: .nan, count: 3).still == 0)
        #expect(MontageMotion.pose(at: 5, count: 0).still == 0)
    }

    @Test func aStillKeepsItsPlaceAsItTakesTheFrame() {
        for turn in 1...5 {
            let before = MontageMotion.pose(at: MontageMotion.hold * Double(turn) - 0.0001, count: 4)
            let after = MontageMotion.pose(at: MontageMotion.hold * Double(turn) + 0.0001, count: 4)
            #expect(before.next == after.still)
            #expect(before.blend > 0.999)
            #expect(after.blend == 0)
            #expect(abs(before.nextProgress - after.progress) < 0.001)
        }
    }

    @Test func barsAreCroppedOnlyWhenEveryStillHasThem() {
        func still(bar: Int) -> MontageBars.Still {
            MontageBars.Still(width: 32, height: 100, brightness: (0..<100).flatMap { [UInt8](repeating: $0 < bar || $0 >= 100 - bar ? 16 : 120, count: 32) })
        }
        #expect(MontageBars.zoom(for: [still(bar: 0)]) == 1)
        #expect(MontageBars.zoom(for: []) == 1)
        #expect(abs(MontageBars.zoom(for: [still(bar: 12), still(bar: 14)]) - 1 / 0.74) < 0.001)
        #expect(MontageBars.zoom(for: [still(bar: 12), still(bar: 0)]) == 1)
        #expect(MontageBars.zoom(for: [still(bar: 1)]) == 1)
        #expect(MontageBars.zoom(for: [MontageBars.Still(width: 4, height: 4, brightness: [])]) == 1)
    }
}

struct MontageFeedTests {
    @Test func aFilmsStillsComeFromItsPreviewIndex() async throws {
        let server = DetailStubServer()
        server.reply(path: "/library/metadata/1", body: ["MediaContainer": ["Metadata": [F.raw("1", fields: titleFields("1"))]]])
        server.reply(path: "/library/parts/9/indexes/sd", file: previewIndex((0..<600).map { 100 + $0 % 7 }))
        let montage = try #require(await MontageFeed(api: server.client).montage(of: MontageSubject(id: "1", kind: .single)))
        #expect(montage.scenes.count == 8)
        #expect(montage.pictures.count == 8)
        for (scene, picture) in zip(montage.scenes, montage.pictures) {
            guard case .still(let still) = picture, case .bytes(let range, _)? = scene.still else { Issue.record("not a still of its own"); return }
            #expect(still.count == range.count)
            #expect(still.first == UInt8(Int(scene.seconds / 10) % 251))
        }
    }

    @Test func aFilmsStillsOnSheetsComeFromTwoOfThemAskedForOnce() async throws {
        let server = DetailStubServer()
        server.reply(path: "/library/metadata/1", body: ["MediaContainer": ["Metadata": [F.raw("1", fields: titleFields("1", fields: ["viewCount": 1]).merging(onSheets) { $1 })]]])
        for sheet in 0..<6 { server.reply(path: "/library/stills/1/1/320/\(sheet)", file: Data([UInt8(sheet)])) }
        let montage = try #require(await MontageFeed(api: server.client).montage(of: MontageSubject(id: "1", kind: .single)))
        #expect(montage.scenes.count == 8 && montage.pictures.count == 2)
        #expect(server.requests.filter { $0.hasPrefix("/library/stills") }.count == 2)
        let places = montage.pictures.flatMap { picture -> [StillSheets.Place] in
            guard case .sheet(let data, _, let places) = picture else { return [] }
            #expect(places.allSatisfy { Int(data[0]) == $0.sheet })
            return places
        }
        #expect(places == montage.scenes.compactMap { if case .place(let place, _)? = $0.still { place } else { nil } })
        #expect(places.map(\.sheet) == [1, 1, 1, 1, 4, 4, 4, 4])
    }

    /// A hundred minutes of stills, one every ten seconds and a hundred to a sheet.
    private var onSheets: [String: Any] {
        ["Media": [["id": 1, "Part": [["id": 9, "key": "/library/parts/1/1/file.mkv", "Stills": [
            "key": "/library/stills/1/1/320", "width": 320, "height": 180, "columns": 10, "rows": 10, "count": 600, "interval": 10_000,
        ] as [String: Any]] as [String: Any]]]]]
    }

    @Test func anUnseenFilmShowsTheSheetsOfItsOpeningAlone() {
        let scenes = MontagePlan.scenes(of: title("1", fields: onSheets), index: nil, count: 8)
        #expect(scenes.count == 8 && scenes.allSatisfy { $0.seconds > 120 && $0.seconds <= 1800 })
        #expect(Set(scenes.map(\.seconds)).count == 8 && scenes.map(\.seconds) == scenes.map(\.seconds).sorted())
    }

    @Test func aFilmWithoutAnIndexHasScenesForTheServerToCut() async throws {
        let server = DetailStubServer()
        server.reply(path: "/library/metadata/1", body: ["MediaContainer": ["Metadata": [F.raw("1", fields: titleFields("1"))]]])
        let montage = try #require(await MontageFeed(api: server.client).montage(of: MontageSubject(id: "1", kind: .single)))
        #expect(montage.scenes.count == 8)
        #expect(montage.pictures.isEmpty)
    }

    @Test func aTitleThatIsGoneHasNoMontage() async {
        #expect(await MontageFeed(api: DetailStubServer().client).montage(of: MontageSubject(id: "1", kind: .single)) == nil)
    }
}

struct MontageReelsTests {
    private final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 1_800_000_000) }

    private func scene(_ item: String, _ seconds: Double = 10) -> MontageScene { MontageScene(item: item, part: 1, seconds: seconds, still: nil) }

    @Test func aFilmIsKeptUnderItsScenesAndItsServer() async {
        let reels = MontageReels(directory: FileManager.default.temporaryDirectory)
        let file = await reels.file(for: [scene("1")], server: "a")
        #expect(await reels.file(for: [scene("1")], server: "a") == file)
        #expect(await reels.file(for: [scene("1", 11)], server: "a") != file)
        #expect(await reels.file(for: [scene("1")], server: "b") != file)
    }

    @Test func theFilmsWatchedLongestAgoGoFirstAndOldOnesGoAnyway() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("montages-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = Clock()
        let reels = MontageReels(directory: directory, byteCap: 2500, now: { clock.now })
        var files: [URL] = []
        for number in 0..<3 {
            clock.now += 60
            let file = await reels.file(for: [scene("\(number)")], server: "a")
            #expect(await reels.keep(Data(count: 1000), at: file) != nil)
            files.append(file)
        }
        #expect(await reels.kept(files[0]) != nil)
        clock.now += 2 * 60 * 60
        #expect(await reels.kept(files[2]) != nil)
        #expect(await reels.kept(files[1]) == nil)
        #expect(await reels.kept(files[0]) != nil)
        clock.now += 15 * 24 * 60 * 60
        #expect(await reels.kept(files[0]) == nil)
    }
}
