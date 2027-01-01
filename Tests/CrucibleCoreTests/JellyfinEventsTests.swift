@testable import CrucibleCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing

struct JellyfinEventsTests {
    private let film = "72a7a0fd1561e3ed7b5a1ca4680accad"
    private let show = "0f6e2a7c9b1d4e3f8a5b6c7d8e9f0a1b"

    private func events(_ type: String, _ data: [String: Any], playing: Set<String> = []) -> [ServerEvent] {
        JellyfinEventDecoder.events(["MessageId": "1", "MessageType": type, "Data": data], playing: playing)
    }

    @Test func aTitleMarkedElsewhereMovesItsWatchStateAndHome() {
        let heard = events("UserDataChanged", ["UserId": "u", "UserDataList": [["ItemId": film, "Played": true], ["ItemId": show]]])
        #expect(heard == [.watchState(ratingKeys: [film, show])])
        #expect(heard[0].changesHome)
        #expect(heard[0].stateChange == .titles([film, show]))
    }

    @Test func whatThisDevicePlaysIsNotNews() {
        #expect(events("UserDataChanged", ["UserDataList": [["ItemId": film], ["ItemId": show]]], playing: [film]).isEmpty)
    }

    @Test func aChangedLibraryNamesItsTitlesAndOneChangedALotDoesNot() {
        let library = "f137a2dd21bbc1b99aa5c0f6bf02a805"
        let few = events("LibraryChanged", ["ItemsAdded": ["72A7A0FD-1561-E3ED-7B5A-1CA4680ACCAD"], "ItemsUpdated": [String](), "CollectionFolders": [library]])
        #expect(few == [.library(sectionID: String(JellyfinNumber.of(library)), ratingKey: nil), .library(sectionID: nil, ratingKey: film)])
        let many = events("LibraryChanged", ["ItemsAdded": (0..<500).map { String(format: "%032x", $0) }, "CollectionFolders": [library]])
        #expect(many == [.library(sectionID: nil, ratingKey: nil)])
        #expect(events("LibraryChanged", ["ItemsAdded": [String]()]).isEmpty)
    }

    @Test func aRefreshIsAJobThatMovesOnAndEnds() {
        #expect(events("RefreshProgress", ["ItemId": film, "Progress": "41.7"]) == [.activity(type: "library.refresh.items", event: "updated", progress: 41)])
        #expect(events("RefreshProgress", ["ItemId": film, "Progress": "100"]) == [.activity(type: "library.refresh.items", event: "ended", progress: 100)])
    }

    @Test func anotherDeviceStartsMovesAndStopsThePlayer() {
        #expect(events("Play", ["ItemIds": [show, film], "StartIndex": 1, "PlayCommand": "PlayNow"]) == [.order(.start(ratingKey: film))])
        #expect(events("Play", ["ItemIds": [film], "PlayCommand": "PlayLast"]).isEmpty)
        #expect(events("Playstate", ["Command": "Seek", "SeekPositionTicks": 615_000_000]) == [.order(.seek(to: 61.5))])
        #expect(events("Playstate", ["Command": "Unpause"]) == [.order(.play)])
        #expect(events("Playstate", ["Command": "Stop"]) == [.order(.stop)])
        #expect(events("GeneralCommand", ["Name": "DisplayMessage"]).isEmpty)
    }

    @Test func anotherServersEventNamesItsOwnTitles() {
        let second = ServerSeat(rawValue: 2)
        #expect(ServerEvent.order(.start(ratingKey: film)).marked(for: second) == .order(.start(ratingKey: "2~" + film)))
        #expect(ServerEvent.watchState(ratingKeys: [film]).marked(for: second) == .watchState(ratingKeys: ["2~" + film]))
        #expect(ServerEvent.library(sectionID: "7", ratingKey: nil).marked(for: second) == .library(sectionID: "20000000000000007", ratingKey: nil))
        #expect(ServerEvent.library(sectionID: "7", ratingKey: "9").marked(for: .first) == .library(sectionID: "7", ratingKey: "9"))
    }

    @Test func aMessageInPiecesIsPutTogether() {
        let whole = #"{"MessageType":"Sessions","Data":{"a":{"b":1},"c":"é"}}"#
        for cut in [1, 20, 38, whole.count - 1] {
            var pieces = MessagePieces()
            #expect(pieces.adding(.string(String(whole.prefix(cut)))) == nil)
            #expect(pieces.adding(.string(String(whole.dropFirst(cut))))?["MessageType"] as? String == "Sessions")
            #expect(pieces.adding(.string(whole))?["MessageType"] as? String == "Sessions")
        }
    }

    @Test func aPieceNeverFinishedDoesNotSpoilTheNextMessage() {
        var pieces = MessagePieces()
        #expect(pieces.adding(.string(#"{"MessageType":"Lost","Data":["#)) == nil)
        #expect(pieces.adding(.string(#"{"MessageType":"Next"}"#))?["MessageType"] as? String == "Next")
    }

    @Test func theLineLeadsToTheSameServerBehindAPath() throws {
        let (near, far) = (try #require(URL(string: "http://10.0.0.2:8096")), try #require(URL(string: "https://home.example/jellyfin/")))
        let plain = try #require(JellyfinEventLine.request(to: .jellyfin, at: near, token: "t", deviceID: "d"))
        #expect(plain.url?.absoluteString == "ws://10.0.0.2:8096/socket?deviceId=d")
        let proxied = try #require(JellyfinEventLine.request(to: .jellyfin, at: far, token: "t", deviceID: "d"))
        #expect(proxied.url?.absoluteString == "wss://home.example/jellyfin/socket?deviceId=d")
        #expect(proxied.value(forHTTPHeaderField: "Authorization")?.contains("Token=\"t\"") == true)
        #expect(proxied.url?.absoluteString.contains("Token") == false)
    }

    @MainActor
    @Test func theNewestPlayerTakesTheOrders() {
        let orders = PlayerOrders()
        var heard: [String] = []
        orders.onStart = { heard.append("start \($0.ratingKey)") }
        orders.give(.pause)
        let first = orders.take { heard.append("first \($0)") }
        let second = orders.take { heard.append("second \($0)") }
        orders.give(.pause)
        orders.release(second)
        orders.give(.stop)
        orders.release(first)
        orders.give(.stop)
        orders.give(.start(ratingKey: film))
        #expect(heard == ["second pause", "first stop", "start \(film)"])
    }
}

/// What Jellyfin says of a group, as a 12.4 server wrote it.
struct SyncPlayNewsTests {
    private func heard(_ type: String, _ data: [String: Any]) -> SyncPlayNews? {
        guard case .together(let news)? = JellyfinEventDecoder.events(["MessageType": type, "Data": data], playing: []).first else { return nil }
        return news
    }

    private func update(_ type: String, _ data: Any) -> SyncPlayNews? { heard("SyncPlayGroupUpdate", ["GroupId": "g", "Type": type, "Data": data]) }

    @Test func aCommandSaysWhatEveryoneDoesAndWhen() {
        let told = heard("SyncPlayCommand", [
            "GroupId": "g", "PlaylistItemId": "entry", "When": "2027-01-01T05:21:49.7549026Z", "PositionTicks": 6_001_500_000, "Command": "Unpause",
        ])
        guard case .command(.run, let entry, let place, let when)? = told else { return #expect(Bool(false), "\(String(describing: told))") }
        #expect(entry == "entry")
        #expect(place == 600.15)
        #expect(abs(when - 1_798_780_909.7549026) < 0.000_01)
        #expect(heard("SyncPlayCommand", ["Command": "Dance", "When": "2027-01-01T05:21:49Z"]) == nil)
    }

    @Test func aGroupSaysWhoIsInItWhatItWatchesAndWhyItIsClosed() {
        let group = TogetherGroup(id: "g", name: "Evening", people: ["Noor"])
        #expect(update("GroupJoined", ["GroupId": "g", "GroupName": "Evening", "Participants": ["Noor"]]) == .joined(group))
        #expect(update("UserJoined", "Marcus") == .person("Marcus", isHere: true))
        #expect(update("UserLeft", "Marcus") == .person("Marcus", isHere: false))
        #expect(update("GroupDoesNotExist", "") == .out(.gone))
        #expect(update("LibraryAccessDenied", "") == .out(.denied))
        #expect(update("NotInGroup", "") == .out(.left))
        #expect(update("StateUpdate", ["State": "Waiting", "Reason": "Seek"]) == nil)
        let queue: [String: Any] = [
            "Playlist": [["ItemId": "AAAA-1", "PlaylistItemId": "one"], ["ItemId": "BBBB-2", "PlaylistItemId": "two"]], "PlayingItemIndex": 1, "StartPositionTicks": 50_000_000,
        ]
        #expect(update("PlayQueue", queue) == .title(ratingKey: "bbbb2", entry: "two", place: 5))
        #expect(update("PlayQueue", ["Playlist": [[String: Any]](), "PlayingItemIndex": -1]) == nil)
    }

    @Test func theNamesAreThoseOfTheServersSeat() {
        let seat = ServerSeat(rawValue: 2)
        #expect(ServerEvent.together(.title(ratingKey: "ab", entry: "e", place: 1)).marked(for: seat) == .together(.title(ratingKey: "2~ab", entry: "e", place: 1)))
        #expect(ServerEvent.together(.joined(TogetherGroup(id: "g", name: "", people: []))).marked(for: seat) == .together(.joined(TogetherGroup(id: "2~g", name: "", people: []))))
    }
}
