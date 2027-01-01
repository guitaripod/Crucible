import Foundation
import Testing

@testable import CrucibleCore

@Suite("Names of Jellyfin's tracks")
struct JellyfinTrackNameTests {
    private func name(_ json: String) throws -> String? {
        try JellyfinTrackName.of(stream(json))
    }

    private func stream(_ json: String) throws -> JellyfinStream {
        try JSONDecoder().decode(JellyfinStream.self, from: Data(#"{"index":1,\#(json)}"#.utf8))
    }

    @Test("a track is named by its language, then its format", arguments: [
        (#""type":"Audio","codec":"aac","channels":2,"language":"eng","displayTitle":"English - AAC - Stereo - Default""#, "English (AAC Stereo)"),
        (#""type":"Audio","codec":"aac","channels":2,"displayTitle":"AAC - Stereo - Default""#, "Unknown (AAC Stereo)"),
        (#""type":"Audio","codec":"aac","channels":2,"language":"und""#, "Unknown (AAC Stereo)"),
        (#""type":"Audio","codec":"truehd","channels":8,"language":"fre","profile":"Dolby TrueHD + Dolby Atmos""#, "French (TrueHD 7.1 Atmos)"),
        (#""type":"Subtitle","codec":"subrip","language":"fin""#, "Finnish (SRT)"),
        (#""type":"Subtitle","codec":"PGSSUB","language":"eng","isForced":true"#, "English Forced (PGS)"),
        (#""type":"Subtitle","codec":"ass","language":"eng","isHearingImpaired":true"#, "English SDH (ASS)"),
    ])
    func namedLikePlex(json: String, expected: String) throws {
        #expect(try name(json) == expected)
    }

    @Test("what the file's maker called a track leads, unless it says nothing new", arguments: [
        (#""type":"Audio","codec":"aac","channels":2,"language":"eng","title":"Commentary""#, "Commentary (English AAC Stereo)"),
        (#""type":"Audio","codec":"aac","channels":2,"language":"eng","title":"English Stereo""#, "English (AAC Stereo)"),
        (#""type":"Audio","codec":"ac3","channels":6,"language":"ger","title":"Deutsch 5.1""#, "German (Dolby Digital 5.1)"),
        (#""type":"Subtitle","codec":"subrip","language":"eng","title":" ""#, "English (SRT)"),
    ])
    func ownTitles(json: String, expected: String) throws {
        #expect(try name(json) == expected)
    }

    @Test("an older language code becomes the one a player compares", arguments: [("fre", "fr"), ("ger", "de"), ("eng", "en"), ("nob", "nb"), ("fi", "fi")])
    func tags(code: String, expected: String) throws {
        #expect(try JellyfinTrackName.tag(stream(#""type":"Audio","language":"\#(code)""#)) == expected)
    }

    @Test("a picture keeps the name that tells its range")
    func picture() throws {
        #expect(try name(#""type":"Video","codec":"hevc","displayTitle":"4K HEVC Dolby Vision Profile 8.1 (HDR10)""#) == "4K HEVC Dolby Vision Profile 8.1 (HDR10)")
    }

    @Test("the button names a track of no known language once")
    func button() throws {
        let track = try JSONDecoder().decode(PlexStream.self, from: Data(#"{"id":1,"streamType":2,"codec":"aac","channels":2,"displayTitle":"Unknown (AAC Stereo)"}"#.utf8))
        #expect(DetailFormat.audioValue(track) == "Unknown (AAC Stereo)")
    }
}
