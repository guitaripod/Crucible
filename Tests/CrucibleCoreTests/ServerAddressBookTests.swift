@testable import CrucibleCore
import Foundation
import Testing

@Suite("Server address book")
struct ServerAddressBookTests {
    private let book = ServerAddressBook(baseURL: URL(string: "http://192.168.1.5:32400/")!, token: "tok")
    private let shelf = ServerAddressBook.Device(identifier: "c", platform: "tvOS")
    private let root = "http://192.168.1.5:32400"

    private func fields(_ url: URL?) -> [String: String] {
        let items = url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }) { first, _ in first }
    }

    @Test func picturesSayNothingSecretUnlessTheirReaderSendsNoHeaders() {
        let path = "/library/metadata/9/thumb/17"
        #expect(book.picture(path, width: 400, height: 600)?.absoluteString == root + "/photo/:/transcode?url=/library/metadata/9/thumb/17&width=400&height=600&minSize=1")
        #expect(book.picture(path, width: 40, height: 20, keepsClear: true)?.absoluteString
            == root + "/photo/:/transcode?url=/library/metadata/9/thumb/17&width=40&height=20&format=png")
        #expect(fields(book.picture(path, width: 400, height: 600, carriesToken: true))["X-Plex-Token"] == "tok")
    }

    @Test func filesKeepTheirOwnNamesAndQuestions() {
        #expect(book.file("/library/parts/5/17/file name [x] é.mkv", for: shelf)?.absoluteString
            == root + "/library/parts/5/17/file%20name%20%5Bx%5D%20%C3%A9.mkv?X-Plex-Token=tok&X-Plex-Client-Identifier=c&X-Plex-Platform=tvOS&X-Plex-Product=Crucible")
        #expect(book.file("/library/parts/5/file.mkv?download=1", for: .init(identifier: "c"))?.absoluteString
            == root + "/library/parts/5/file.mkv?download=1&X-Plex-Token=tok&X-Plex-Client-Identifier=c")
    }

    @Test func aStreamAsksForWhatItsOrderSays() {
        var order = StreamOrder(title: "9", session: "S", device: .init(identifier: "c", platform: "tvOS", profileName: "Chrome"))
        order.mediaIndex = 2
        order.namesPlayer = true
        order.start = 312.7
        order.subtitles = "burn"
        order.subtitleSize = 120
        order.profile = "add-limitation(scope=videoCodec&scopeName=hevc)+add-settings(a=b)"
        order.maxBitrate = 8000
        let url = book.stream(order)
        #expect(url?.path == "/video/:/transcode/universal/start.m3u8")
        #expect(fields(url) == [
            "path": "/library/metadata/9", "mediaIndex": "2", "partIndex": "0", "protocol": "hls", "fastSeek": "1", "directPlay": "0", "directStream": "1",
            "directStreamAudio": "1", "session": "S", "X-Plex-Session-Identifier": "S", "subtitles": "burn", "subtitleSize": "120", "audioBoost": "100",
            "location": "lan", "autoAdjustQuality": "0", "X-Plex-Client-Profile-Extra": "add-limitation(scope=videoCodec&scopeName=hevc)+add-settings(a=b)",
            "offset": "312", "maxVideoBitrate": "8000", "videoQuality": "100", "X-Plex-Token": "tok", "X-Plex-Client-Identifier": "c",
            "X-Plex-Platform": "tvOS", "X-Plex-Product": "Crucible", "X-Plex-Client-Profile-Name": "Chrome",
        ])
        #expect(url?.absoluteString.contains("+") == false)
    }

    @Test func anOrderLeavesOutWhatItDoesNotSay() {
        let asked = Set(fields(book.stream(StreamOrder(path: "/livetv/sessions/abc", session: "S", device: shelf))).keys)
        #expect(asked.isDisjoint(with: ["offset", "subtitles", "subtitleSize", "maxVideoBitrate", "X-Plex-Session-Identifier", "X-Plex-Client-Profile-Extra", "X-Plex-Client-Profile-Name"]))
        #expect(fields(book.stream(StreamOrder(path: "/livetv/sessions/abc", session: "S")))["path"] == "/livetv/sessions/abc")
    }

    @Test func whatIsAskedWithHeadersKeepsTheTokenOutOfItsAddress() {
        let request = book.request("/library/parts/5/indexes/sd")
        #expect(request?.url?.absoluteString == root + "/library/parts/5/indexes/sd")
        #expect(request?.value(forHTTPHeaderField: "X-Plex-Token") == "tok")
    }

    @Test func choosingStreamsNamesThePartAndNoSubtitleAsZero() throws {
        let none = try PlexEndpoint.selectStreams(partID: 5, audio: nil, subtitle: 0).urlRequest(baseURL: book.baseURL, token: "tok")
        #expect(none.httpMethod == "PUT")
        #expect(none.url?.path == "/library/parts/5")
        #expect(fields(none.url) == ["allParts": "1", "subtitleStreamID": "0"])
        #expect(fields(try PlexEndpoint.selectStreams(partID: 5, audio: 7, subtitle: 8).urlRequest(baseURL: book.baseURL, token: nil).url)["audioStreamID"] == "7")
    }
}
