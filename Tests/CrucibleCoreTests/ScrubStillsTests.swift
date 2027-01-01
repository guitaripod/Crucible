@testable import CrucibleCore
import Foundation
import Testing

struct ScrubStillsTests {
    private func media(indexes: String?) throws -> PlexMedia {
        let indexes = indexes.map { #", "indexes": "\#($0)""# } ?? ""
        let json = #"{"id": 7, "Part": [{"id": 42, "key": "/library/parts/42/file.mkv"\#(indexes)}]}"#
        return try JSONDecoder().decode(PlexMedia.self, from: Data(json.utf8))
    }

    @Test func aPartWithStillsIsFoundAndOneWithoutIsNot() throws {
        #expect(ScrubStills.part(of: try media(indexes: "sd"))?.id == 42)
        #expect(ScrubStills.part(of: try media(indexes: nil)) == nil)
        #expect(ScrubStills.part(of: nil) == nil)
    }

    @Test func aStillIsAskedForToTheSecondInMilliseconds() {
        #expect(ScrubStills.second(61.4) == 61)
        #expect(ScrubStills.second(61.6) == 62)
        #expect(ScrubStills.second(-3) == 0)
        #expect(ScrubStills.second(.nan) == 0)
        #expect(ScrubStills.path(in: ScrubStills.indexPath(partID: 42), second: 62) == "/library/parts/42/indexes/sd/62000")
    }

    @Test func onlyOneRequestRunsAndTheNewestTargetFollowsIt() {
        var queue = ScrubStillQueue()
        #expect(queue.want(10, held: false) == 10)
        #expect(queue.want(11, held: false) == nil)
        #expect(queue.want(12, held: false) == nil)
        #expect(queue.inFlight == 10)
        #expect(queue.landed(true) == 12)
        #expect(queue.landed(true) == nil)
        #expect(queue.inFlight == nil)
    }

    @Test func aTargetThatLandedIsNotAskedForAgain() {
        var queue = ScrubStillQueue()
        #expect(queue.want(10, held: false) == 10)
        #expect(queue.want(10, held: false) == nil)
        #expect(queue.landed(true) == nil)
    }

    @Test func aHeldStillAsksNothingAndCancelsTheWaitingTarget() {
        var queue = ScrubStillQueue()
        #expect(queue.want(10, held: false) == 10)
        #expect(queue.want(20, held: false) == nil)
        #expect(queue.want(5, held: true) == nil)
        #expect(queue.landed(true) == nil)
    }

    @Test func aFirstMissMeansTheFileHasNoStills() {
        var queue = ScrubStillQueue()
        #expect(queue.want(10, held: false) == 10)
        #expect(queue.want(20, held: false) == nil)
        #expect(queue.landed(false) == nil)
        #expect(queue.isUnavailable)
        #expect(queue.want(30, held: false) == nil)
    }

    @Test func aMissAfterAStillArrivedKeepsAsking() {
        var queue = ScrubStillQueue()
        #expect(queue.want(10, held: false) == 10)
        #expect(queue.landed(true) == nil)
        #expect(queue.want(20, held: false) == 20)
        #expect(queue.want(25, held: false) == nil)
        #expect(queue.landed(false) == 25)
        #expect(!queue.isUnavailable)
    }

    @Test func theNearestHeldStillStandsInWithinReach() {
        #expect(ScrubStillQueue.standIn(for: 100, among: [10, 90, 104, 300]) == 104)
        #expect(ScrubStillQueue.standIn(for: 100, among: [10, 300]) == nil)
        #expect(ScrubStillQueue.standIn(for: 100, among: [Int]()) == nil)
    }

    private func bif(stamps: [UInt32], unit: UInt32, stills: [[UInt8]]) -> Data {
        var bytes: [UInt8] = [0x89, 0x42, 0x49, 0x46, 0x0D, 0x0A, 0x1A, 0x0A]
        func word(_ value: UInt32) { bytes += [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 24)] }
        word(0)
        word(UInt32(stamps.count))
        word(unit)
        bytes += [UInt8](repeating: 0, count: 44)
        var offset = UInt32(64 + (stamps.count + 1) * 8)
        for (stamp, still) in zip(stamps, stills) {
            word(stamp)
            word(offset)
            offset += UInt32(still.count)
        }
        word(0xFFFF_FFFF)
        word(offset)
        stills.forEach { bytes += $0 }
        return Data(bytes)
    }

    @Test func aBIFIndexReadsEveryStillWithItsTimeAndBytes() throws {
        let data = bif(stamps: [0, 1, 2], unit: 2000, stills: [[1, 2], [3, 4, 5], [6]])
        let index = try #require(BIFIndex(data))
        #expect(index.frames.map(\.seconds) == [0, 2, 4])
        #expect(index.frames.map { [UInt8](data[$0.bytes]) } == [[1, 2], [3, 4, 5], [6]])
    }

    @Test func aBIFIndexFindsTheStillShowingAMoment() throws {
        let index = try #require(BIFIndex(bif(stamps: [0, 1, 2, 3], unit: 0, stills: [[1], [2], [3], [4]])))
        #expect(index.frame(at: -5) == 0)
        #expect(index.frame(at: 0.5) == 0)
        #expect(index.frame(at: 1) == 1)
        #expect(index.frame(at: 2.9) == 2)
        #expect(index.frame(at: 99) == 3)
    }

    @Test func somethingElseIsNotABIFIndex() {
        #expect(BIFIndex(Data("<html>not found</html>".utf8)) == nil)
        var truncated = [UInt8](bif(stamps: [0, 1], unit: 1000, stills: [[1, 2, 3], [4, 5, 6]]))
        truncated.removeLast(4)
        #expect(BIFIndex(Data(truncated)) == nil)
    }

    @Test func theHeaderAndTableAloneGiveTheWholeIndex() throws {
        let data = bif(stamps: [0, 1, 2], unit: 2000, stills: [[1, 2], [3, 4, 5], [6]])
        let length = try #require(BIFIndex.tableLength(header: data.prefix(BIFIndex.headerSize)))
        #expect(length == 64 + 4 * 8)
        let index = try #require(BIFIndex(table: data.prefix(length)))
        #expect(index == BIFIndex(data))
        #expect(index.length == data.count)
        #expect(BIFIndex(table: data.prefix(length - 1)) == nil)
        #expect(BIFIndex.tableLength(header: Data(repeating: 0, count: 64)) == nil)
        #expect(BIFIndex.tableLength(header: data.prefix(20)) == nil)
    }

    @Test func aTableWhoseStillsRunBackwardsIsRefused() {
        var bytes = [UInt8](bif(stamps: [0, 1], unit: 1000, stills: [[1, 2, 3], [4, 5, 6]]))
        bytes[64 + 12] = 64 + 24
        #expect(BIFIndex(Data(bytes)) == nil)
    }

    @Test func stillsTravelInSpansFetchedOutwardFromWhereTheScrubberIs() throws {
        let stills = (0..<10).map { [UInt8](repeating: UInt8($0), count: $0 + 1) }
        let data = bif(stamps: Array(0..<10), unit: 1000, stills: stills)
        let index = try #require(BIFIndex(data))
        #expect(index.interval == 1)
        #expect(index.spanCount(size: 4) == 3)
        let middle = try #require(index.span(1, size: 4))
        #expect(middle.frames == 4..<8)
        #expect([UInt8](data[middle.bytes]) == stills[4..<8].flatMap { $0 })
        #expect(index.span(2, size: 4)?.frames == 8..<10)
        #expect(index.span(2, size: 4)?.bytes.upperBound == data.count)
        #expect(index.span(3, size: 4) == nil)
        #expect(index.spansOutward(from: 5, size: 4) == [1, 2, 0])
        #expect(index.spansOutward(from: 0, size: 4) == [0, 1, 2])
        #expect(index.spansOutward(from: 99, size: 4) == [2, 1, 0])
    }

    @Test func aTitleIsDividedIntoAtMostAThousandSlotsOfAtLeastTwoSeconds() {
        let film = LocalStillPlan(duration: 7200)
        #expect(film.count == 1000)
        #expect(film.interval == 7.2)
        #expect(film.slot(at: 3600) == 500)
        #expect(film.moment(of: 500) == 3603.6)
        let clip = LocalStillPlan(duration: 61)
        #expect(clip.interval == 2)
        #expect(clip.count == 31)
        #expect(clip.slot(at: 500) == 30)
        #expect(LocalStillPlan(duration: 0).count == 1)
    }

    @Test func theOverviewCoversTheTitleEvenlyAtEveryStage() {
        let plan = LocalStillPlan(duration: 7200)
        #expect(plan.overview.count == LocalStillPlan.overviewSize)
        #expect(Set(plan.overview).count == plan.overview.count)
        #expect(plan.overview.allSatisfy { (0..<plan.count).contains($0) })
        for stage in [2, 4, 8, 16, 48] {
            let made = plan.overview.prefix(stage).sorted()
            let gaps = zip([0] + made, made + [plan.count]).map { $1 - $0 }
            #expect(gaps.max()! <= 2 * plan.count / stage + 1)
        }
        #expect(LocalStillPlan(duration: 20).overview.sorted() == Array(0..<10))
    }

    @Test func whereTheScrubberPointsComesFirstThenItsNeighboursThenTheOverview() {
        let plan = LocalStillPlan(duration: 7200)
        var held: Set<Int> = []
        #expect(plan.next(pointer: 400, isSettled: held.contains) == 400)
        held.insert(400)
        #expect(plan.next(pointer: 400, isSettled: held.contains) == 401)
        held.insert(401)
        #expect(plan.next(pointer: 400, isSettled: held.contains) == 399)
        held.formUnion(397...403)
        #expect(plan.next(pointer: 400, isSettled: held.contains) == plan.overview[0])
        #expect(plan.next(pointer: nil, isSettled: held.contains) == plan.overview[0])
        held.formUnion(plan.overview)
        #expect(plan.next(pointer: 400, isSettled: held.contains) == nil)
        #expect(plan.next(pointer: 999, isSettled: { _ in false }) == 999)
        held.insert(999)
        #expect(plan.next(pointer: 999, isSettled: held.contains) == 998)
    }

    @Test func aStillFromAsFarAsTheOverviewIsSpacedStandsIn() {
        #expect(LocalStillPlan(duration: 7200).standInReach == 21)
        #expect(LocalStillPlan(duration: 120).standInReach == 15)
    }
}

@Suite("Stills on sheets") struct StillSheetsTests {
    private static let film = #"{"key":"/library/stills/1a/2b/320","width":320,"height":180,"columns":10,"rows":10,"count":694,"interval":10000}"#
    private let sheets: StillSheets

    init() throws { sheets = try JSONDecoder().decode(StillSheets.self, from: Data(Self.film.utf8)) }

    @Test func aMomentFindsItsStillAndItsPlace() {
        #expect(sheets.still(at: 3338) == 333)
        #expect(sheets.place(of: 333) == .init(sheet: 3, column: 3, row: 3))
        #expect(sheets.still(at: -5) == 0 && sheets.still(at: 99_999) == 693 && sheets.still(at: .nan) == 0)
        #expect(sheets.sheetCount == 7 && sheets.standInReach == 3)
    }

    @Test func sheetsAreFetchedOutwardFromTheOneOnScreen() {
        #expect(sheets.outward(from: 2) == [2, 3, 1, 4, 0, 5, 6])
    }

    @Test func everyStillHasAPlaceOfItsOwn() {
        #expect(Set((0..<sheets.count).map(sheets.place)).count == sheets.count)
    }

    @Test func aPartWithSheetsHasStills() throws {
        func part(_ stills: String) throws -> PlexPart? {
            ScrubStills.part(of: try JSONDecoder().decode(PlexMedia.self, from: Data(#"{"id":1,"Part":[{"id":42,"key":"/k","Stills":\#(stills)}]}"#.utf8)))
        }
        #expect(try part(Self.film)?.id == 42)
        #expect(try part(Self.film.replacingOccurrences(of: "694", with: "0")) == nil)
    }

    @Test func aSheetIsReadFromTheServerThatMadeIt() {
        let book = ServerAddressBook(kind: .jellyfin, baseURL: URL(string: "http://jf:8096")!, token: "secret")
        let request = book.request(sheets.path(of: 3))
        #expect(request?.url?.absoluteString == "http://jf:8096/Videos/1a/Trickplay/320/3.jpg?mediaSourceId=2b")
        #expect(request?.value(forHTTPHeaderField: "Authorization")?.contains("secret") == true)
    }
}
