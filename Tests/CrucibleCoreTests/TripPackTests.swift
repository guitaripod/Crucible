import Foundation
import Testing
@testable import CrucibleCore

@Suite struct TripPackTests {
    private static let minute = 60_000
    private static let plenty: Int64 = 500_000_000_000

    private static func movie(_ key: String, minutes: Int, at offsetMinutes: Int = 0, fields: HomeFixtures.JSON = [:]) -> PlexMetadata {
        var all: HomeFixtures.JSON = ["duration": minutes * minute, "viewOffset": offsetMinutes * minute]
        all.merge(fields) { _, new in new }
        return HomeFixtures.item(key, fields: all)
    }

    private static func episode(_ key: String, show: String, season: Int = 1, index: Int, minutes: Int = 45, at offsetMinutes: Int = 0) -> PlexMetadata {
        HomeFixtures.item(key, type: "episode", title: "Episode \(index)", fields: [
            "duration": minutes * minute, "viewOffset": offsetMinutes * minute, "grandparentRatingKey": show,
            "grandparentTitle": "Show \(show)", "parentIndex": season, "index": index,
        ])
    }

    private static func ids(_ plan: TripPack.Plan) -> [String] { plan.picks.map(\.id) }

    @Test func whatIsStartedComesFirstThenShowsTakeTurnsWithANewTitleBetweenRounds() {
        let candidates = TripPack.Candidates(
            continuing: [Self.movie("m1", minutes: 120, at: 60)],
            shows: [
                [Self.episode("a1", show: "A", index: 1), Self.episode("a2", show: "A", index: 2)],
                [Self.episode("b1", show: "B", index: 1), Self.episode("b2", show: "B", index: 2)],
            ],
            fresh: [Self.movie("f1", minutes: 100), Self.movie("f2", minutes: 100), Self.movie("f3", minutes: 100)]
        )
        let plan = TripPack.plan(candidates, length: .twelve, quality: .medium, freeBytes: Self.plenty, inDownloads: [])
        #expect(Self.ids(plan) == ["m1", "a1", "b1", "f1", "a2", "b2", "f2", "f3"])
        #expect(plan.picks.first?.reason == .continuing)
        #expect(plan.picks.first?.seconds == 3600, "a started film counts what is left of it")
        #expect(!plan.reachesLength, "eleven hours is short of twelve")
        #expect(TripPackCopy.shortfall(plan, quality: .high) != nil)
    }

    @Test func packingStopsOnceTheTimeIsFilled() {
        let episodes = (1...12).map { Self.episode("e\($0)", show: "A", index: $0, minutes: 50) }
        let plan = TripPack.plan(TripPack.Candidates(shows: [episodes]), length: .three, quality: .medium, freeBytes: Self.plenty, inDownloads: [])
        #expect(plan.picks.count == 4, "three 50-minute episodes leave 30 minutes, so a fourth fills it")
        #expect(plan.reachesLength)
        #expect(TripPackCopy.shortfall(plan, quality: .high) == nil)
    }

    @Test func whatIsAlreadyInDownloadsCountsTowardTheTimeButTakesNoSpace() {
        let episodes = (1...4).map { Self.episode("e\($0)", show: "A", index: $0, minutes: 60) }
        let plan = TripPack.plan(TripPack.Candidates(shows: [episodes]), length: .three, quality: .medium, freeBytes: Self.plenty, inDownloads: ["e1"])
        #expect(Self.ids(plan) == ["e1", "e2", "e3"])
        #expect(plan.picks[0].isInDownloads)
        #expect(plan.toDownload.map(\.id) == ["e2", "e3"])
        #expect(plan.downloadBytes == DownloadQuality.medium.estimatedBytes(durationMs: 60 * Self.minute) * 2)
        #expect(TripPackCopy.pack(plan) == "Pack 2 Titles")
    }

    @Test func aPackAlreadyInDownloadsHasNothingLeftToDownload() {
        let episodes = (1...3).map { Self.episode("e\($0)", show: "A", index: $0, minutes: 60) }
        let plan = TripPack.plan(TripPack.Candidates(shows: [episodes]), length: .three, quality: .medium, freeBytes: Self.plenty, inDownloads: ["e1", "e2", "e3"])
        #expect(plan.toDownload.isEmpty)
        #expect(TripPackCopy.pack(plan) == TripPackCopy.allPacked)
    }

    @Test func aTitleThatDoesNotFitTheSpaceIsSkippedForASmallerOne() {
        let candidates = TripPack.Candidates(fresh: [Self.movie("long", minutes: 180), Self.movie("short", minutes: 30)])
        let shortBytes = DownloadQuality.high.estimatedBytes(durationMs: 30 * Self.minute)
        let free = TripPack.reserveBytes + shortBytes + 1
        let plan = TripPack.plan(candidates, length: .six, quality: .high, freeBytes: free, inDownloads: [])
        #expect(Self.ids(plan) == ["short"])
        #expect(plan.leftForSpace == 1)
        #expect(TripPackCopy.shortfall(plan, quality: .high)?.contains("1") == true)
        #expect(TripPackCopy.shortfall(plan, quality: .high)?.contains("lower quality") == true)
        #expect(TripPackCopy.shortfall(plan, quality: .saver)?.contains("lower quality") == false)
    }

    @Test func theReserveIsNeverPacked() {
        let plan = TripPack.plan(
            TripPack.Candidates(fresh: [Self.movie("m", minutes: 1)]), length: .three, quality: .saver,
            freeBytes: TripPack.reserveBytes, inDownloads: []
        )
        #expect(plan.picks.isEmpty)
        #expect(plan.leftForSpace == 1)
    }

    @Test func aTitleTakenOutIsReplacedByTheNextInLine() {
        let episodes = (1...6).map { Self.episode("e\($0)", show: "A", index: $0, minutes: 60) }
        let plan = TripPack.plan(TripPack.Candidates(shows: [episodes]), length: .three, quality: .medium, freeBytes: Self.plenty, inDownloads: [], leftOut: ["e2"])
        #expect(Self.ids(plan) == ["e1", "e3", "e4"])
    }

    @Test func aStartedEpisodeIsPackedOnceThoughItsShowListsItToo() {
        let started = Self.episode("a1", show: "A", index: 1, minutes: 40, at: 10)
        let candidates = TripPack.Candidates(continuing: [started], shows: [[started, Self.episode("a2", show: "A", index: 2)]])
        let plan = TripPack.plan(candidates, length: .three, quality: .medium, freeBytes: Self.plenty, inDownloads: [])
        #expect(Self.ids(plan) == ["a1", "a2"])
        #expect(plan.picks[0].seconds == 30 * 60)
    }

    @Test func aTitleWithNoRuntimeIsLeftOutSinceItCannotBeCounted() {
        let plan = TripPack.plan(
            TripPack.Candidates(fresh: [HomeFixtures.item("x"), Self.movie("m", minutes: 90)]), length: .three, quality: .medium,
            freeBytes: Self.plenty, inDownloads: []
        )
        #expect(Self.ids(plan) == ["m"])
    }

    @Test func theOriginalTakesTheFilesOwnSizeOrItsBitrate() {
        let sized = Self.movie("s", minutes: 100, fields: ["Media": [["bitrate": 9_000, "Part": [["id": 1, "key": "/p/1", "size": 4_000_000_000]]]]])
        #expect(TripPack.bytes(of: sized, quality: .original) == 4_000_000_000)
        let rated = Self.movie("r", minutes: 10, fields: ["Media": [["bitrate": 8_000, "Part": [["id": 1, "key": "/p/1"]]]]])
        #expect(TripPack.bytes(of: rated, quality: .original) == 8_000 * 1000 / 8 * 600)
        #expect(TripPack.bytes(of: rated, quality: .low) == DownloadQuality.low.estimatedBytes(durationMs: 10 * Self.minute))
    }

    @Test func theRowsSayWhyEachTitleIsThere() {
        let candidates = TripPack.Candidates(
            continuing: [Self.movie("m", minutes: 100, at: 40)],
            shows: [[Self.episode("a2", show: "A", season: 2, index: 4, minutes: 52)]],
            fresh: [Self.movie("f", minutes: 112)]
        )
        let plan = TripPack.plan(candidates, length: .six, quality: .medium, freeBytes: Self.plenty, inDownloads: ["f"])
        #expect(TripPackCopy.detail(plan.picks[0]).hasPrefix("1 h left"), "\(TripPackCopy.detail(plan.picks[0]))")
        #expect(TripPackCopy.detail(plan.picks[1]).hasPrefix("S02E04 · 52 min · "), "\(TripPackCopy.detail(plan.picks[1]))")
        #expect(TripPackCopy.title(plan.picks[1]) == "Show A")
        #expect(TripPackCopy.detail(plan.picks[2]) == "New to you · 1 h 52 m · In Downloads")
        #expect(TripPackCopy.spoken(plan.picks[1]).hasPrefix("Show A, Episode 4, S02E04"))
    }

    @Test func nothingToChooseFromIsAnEmptyPack() {
        let plan = TripPack.plan(TripPack.Candidates(), length: .twelve, quality: .medium, freeBytes: Self.plenty, inDownloads: [])
        #expect(plan.picks.isEmpty)
        #expect(TripPackCopy.shortfall(plan, quality: .high) == nil)
        #expect(TripPack.Candidates().isEmpty)
    }
}
