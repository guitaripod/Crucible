import Foundation
import Testing

@testable import CrucibleCore

/// Deleting a film's file can take its whole folder, so what would go is found out first.
@Suite("Deleting from a server that deletes folders")
struct DeletingTests {
    private static let views = #"{"items":[{"id":"00000000000000000000000000000003","name":"Movies","collectionType":"movies"}]}"#
    private static func id(_ number: Int) -> String { String(repeating: "0", count: 30) + String(format: "%02d", number) }

    /// A Jellyfin with one film in two files, in `first` and `second`, whose folder above is at `above`.
    private func server(_ first: String, _ second: String, above: String) -> RecordedJellyfin {
        func film(_ own: Int) -> String {
            let files = [(7, first), (8, second)].map { #"{"id":"\#(Self.id($0.0))","path":"\#($0.1)","container":"mkv"}"# }.joined(separator: ",")
            return #"{"id":"\#(Self.id(own))","name":"Tide","type":"Movie","parentId":"\#(Self.id(1))","mediaSources":[\#(files)]}"#
        }
        return RecordedJellyfin([
            "/base/UserViews": Self.views, "/base/Items/\(Self.id(7))": film(7), "/base/Items/\(Self.id(8))": film(8), "/base/Items": #"{"items":[\#(film(7))]}"#,
            "/base/Items/\(Self.id(1))": #"{"id":"\#(Self.id(1))","type":"Folder","path":"\#(above)"}"#,
        ])
    }

    private func dropSecond(on server: RecordedJellyfin) async throws {
        let translator = server.translator
        _ = try await translator.answer(JellyfinQuestion(method: "GET", path: "/library/metadata/\(Self.id(7))", query: [:]))
        _ = try await translator.answer(JellyfinQuestion(method: "DELETE", path: "/library/metadata/\(Self.id(7))/media/\(JellyfinNumber.of(Self.id(8)))", query: [:]))
    }

    private func deleted(on server: RecordedJellyfin) -> [String] { server.asked.filter { $0.hasPrefix("DELETE") } }

    @Test func aVersionInTheFilmsOwnFolderStays() async throws {
        let server = server("/m/Tide (1999)/Tide (1999) - 4K.mkv", "/m/Tide (1999)/Tide (1999) - 1080p.mkv", above: "/m")
        await #expect(throws: DeletingError.sharedFolder) { try await dropSecond(on: server) }
        #expect(deleted(on: server).isEmpty)
    }

    @Test(arguments: [("/m/Tide/Tide.mkv", "/m/Tide HD/Tide HD.mkv", "/m"), ("/m/Tide.mkv", "/m/Tide HD.mkv", "/m"), (#"D:\\m\\Tide.mkv"#, #"D:\\m\\Tide HD.mkv"#, #"D:\\m"#)])
    func aVersionWithAFolderOfItsOwnOrInACommonOneGoes(first: String, second: String, above: String) async throws {
        let server = server(first, second, above: above)
        try await dropSecond(on: server)
        #expect(deleted(on: server) == ["DELETE /base/Items/\(Self.id(8))"])
    }

    @Test func aTitleGoesWithAllItsFilesAndItselfLast() async throws {
        let server = server("/m/Tide/Tide.mkv", "/m/Tide HD/Tide HD.mkv", above: "/m")
        _ = try await server.translator.answer(JellyfinQuestion(method: "DELETE", path: "/library/metadata/\(Self.id(7))", query: [:]))
        #expect(deleted(on: server) == ["DELETE /base/Items/\(Self.id(8))", "DELETE /base/Items/\(Self.id(7))"])
    }

    @Test func aTitleSplitFromAnotherInTheSameFolderStays() async throws {
        let one = #"{"Id":"7","Name":"Tide","Type":"Movie","MediaSources":[{"Id":"mediasource_7","ItemId":"7","Path":"/m/Tide/Tide - 4K.mkv"}]}"#
        let other = #"{"Id":"8","Name":"Tide","Type":"Movie","MediaSources":[{"Id":"mediasource_8","ItemId":"8","Path":"/m/Tide/Tide - SD.mkv"}]}"#
        let server = RecordedJellyfin(["/base/Users/u/Items/7": one, "/base/Users/u/Items": #"{"Items":[\#(one),\#(other)]}"#, "/base/Items/7/DeleteInfo": #"{"Paths":["/m/Tide"]}"#], kind: .emby)
        await #expect(throws: DeletingError.sharedFolder) { _ = try await server.translator.answer(JellyfinQuestion(method: "DELETE", path: "/library/metadata/7", query: [:])) }
        #expect(deleted(on: server).isEmpty)
    }

    @Test func placesAreReadWhicheverWayTheirStrokesLean() {
        #expect(FilePlace.folder(of: #"D:\Films\Tide\Tide.mkv"#) == #"D:\Films\Tide"# && FilePlace.name(of: #"D:\Films\Tide\Tide.mkv"#) == "Tide.mkv")
        #expect(FilePlace.folder(of: "Tide.mkv").isEmpty && FilePlace.name(of: "Tide.mkv") == "Tide.mkv")
        #expect(FilePlace.holds("/m/Tide", "/m/Tide/a.mkv") && !FilePlace.holds("/m/Tide", "/m/Tide 2/a.mkv") && FilePlace.holds("/m/a.mkv", "/m/a.mkv"))
    }
}
