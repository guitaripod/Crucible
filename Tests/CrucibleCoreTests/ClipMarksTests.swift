import Foundation
import Testing
@testable import CrucibleCore

@Suite struct ClipMarkListTests {
    private let now = 1_767_312_000

    private func mark(_ key: String, _ seconds: Double, ago: Int = 0) -> ClipMark { ClipMark(ratingKey: key, seconds: seconds, made: now - ago) }

    @Test func aListComesBackFromItsOwnSummary() {
        let list = ClipMarkList(marks: [mark("41", 2530.04), mark("7f3a", 0, ago: 60)])
        #expect(ClipMarkList(summary: list.summary) == list)
        #expect(ClipMarkList(summary: ClipMarkList().summary) == ClipMarkList())
        #expect(list.summary.hasPrefix(ClipMarkCopy.playlistSummary), "another app shows a sentence first")
    }

    @Test func aPlaylistOfSomebodysOwnIsLeftAlone() {
        #expect(ClipMarkList(summary: nil) == nil)
        #expect(ClipMarkList(summary: "") == nil)
        #expect(ClipMarkList(summary: "Clips to Make 41@2530.0@1767312000") == nil)
    }

    /// Another device may have the same server in another seat.
    @Test func aTitleIsWrittenDownAsItsOwnServerNamesIt() {
        let (second, third) = (ServerSeat(rawValue: 2), ServerSeat(rawValue: 3))
        let list = ClipMarkList(marks: [mark(second.marked(id: "7f3a"), 12.5)])
        #expect(!list.summary.contains("~"))
        #expect(ClipMarkList(summary: list.summary, on: second) == list)
        #expect(ClipMarkList(summary: list.summary, on: third)?.marks.map(\.ratingKey) == ["3~7f3a"])
    }

    @Test func wordsThatAreNoMomentAreSkipped() {
        let list = ClipMarkList(summary: "crucible-clips: 41@12.5@1767312000 41@x@1 @4@5 4/1@4@5 41@nan@5 41@1@2@3 hello\n9@3.0@1767312000")
        #expect(list?.marks.map(\.id) == ["41@12.5", "9@3.0"])
    }

    @Test func aSecondPressAtTheSameMomentReplacesTheFirst() {
        var list = ClipMarkList(marks: [mark("41", 100, ago: 5)])
        list.add(mark("41", 102))
        #expect(list.marks.map(\.seconds) == [102])
        list.add(mark("42", 102))
        list.add(mark("41", 130))
        #expect(list.marks.map(\.id) == ["41@130.0", "42@102.0", "41@102.0"])
        list.remove("42@102.0")
        #expect(!list.holds("42") && list.holds("41"))
    }

    @Test func theListStaysShortAndFresh() {
        var list = ClipMarkList(marks: [mark("1", 5, ago: ClipMarkList.lifetime + 1)])
        for index in 0..<(ClipMarkList.most + 10) { list.add(mark("\(100 + index)", 50)) }
        #expect(list.marks.count == ClipMarkList.most)
        #expect(!list.holds("1") && list.marks.first?.ratingKey == "\(100 + ClipMarkList.most + 9)")
        #expect(list.summary.utf8.count < 2_000)
    }

    @Test func momentsReadLikeAClock() {
        #expect(ClipMarkCopy.clock(65.9) == "1:05")
        #expect(ClipMarkCopy.clock(3_725) == "1:02:05")
        #expect(ClipMarkCopy.clock(-4) == "0:00")
    }
}
