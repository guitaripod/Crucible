@testable import CrucibleCore
import Foundation
import Testing

@Suite("Server seats")
struct ServerSeatTests {
    private let second = ServerSeat(rawValue: 2)

    @Test func theFirstServersNamesStayAsTheyAre() {
        #expect(ServerSeat.first.marked(id: "42") == "42")
        #expect(ServerSeat.first.marked(number: 42) == 42)
        #expect(ServerSeat.first.marked(path: "/library/metadata/42") == "/library/metadata/42")
        for text in ["42", "", "/library/metadata/42/thumb/1700000000", "/", "server://abc/com.plexapp.plugins.library/library/metadata/1,2"] {
            #expect(ServerSeat.of(text) == .first)
            #expect(ServerSeat.bare(text) == text)
        }
    }

    @Test(arguments: [
        ("2~42", "42"), ("2~f27caa37e5142225cceded48f6553502", "f27caa37e5142225cceded48f6553502"), ("20000000000000042", "42"),
        ("/2~/library/metadata/42/thumb/7", "/library/metadata/42/thumb/7"), ("/library/metadata/2~42", "/library/metadata/42"),
        ("/library/metadata/2~42,2~43/children", "/library/metadata/42,43/children"), ("/library/parts/20000000000000005/indexes/sd", "/library/parts/5/indexes/sd"),
        ("2~1,2~2,2~3", "1,2,3"), ("/2~/library/sections/20000000000000003/all?genre=20000000000000009&sort=a", "/library/sections/3/all?genre=9&sort=a"),
        ("/2~/", "/"), ("server://abc/com.plexapp.plugins.library/library/metadata/2~1,2~2", "server://abc/com.plexapp.plugins.library/library/metadata/1,2"),
    ])
    func whatIsMarkedIsReadBack(marked: String, bare: String) {
        #expect(ServerSeat.of(marked) == second)
        #expect(ServerSeat.bare(marked) == bare)
    }

    @Test func markingAndReadingBackAreOpposites() {
        for seat in [second, ServerSeat(rawValue: 99)] {
            for id in ["1", "42", "a~b", "c0ffee"] {
                #expect(ServerSeat.of(seat.marked(id: id)) == seat)
                #expect(ServerSeat.bare(seat.marked(id: id)) == id)
            }
            for number in [1, 42, 4_503_599_627_370_495] {
                #expect(ServerSeat.of(number: seat.marked(number: number)) == seat)
                #expect(ServerSeat.bare(String(seat.marked(number: number))) == String(number))
            }
            let path = "/library/metadata/42/thumb/1700000000"
            #expect(ServerSeat.bare(seat.marked(path: path)) == path)
        }
    }

    @Test func nothingIsMarkedTwiceOrWithoutAName() {
        #expect(second.marked(number: second.marked(number: 7)) == second.marked(number: 7))
        #expect(second.marked(number: 0) == 0)
        #expect(second.marked(id: "") == "")
        #expect(second.marked(path: "https://metadata-static.plex.tv/a.jpg") == "https://metadata-static.plex.tv/a.jpg")
    }

    @Test func idsAreSortedByTheirServerInTheOrderTheyCome() {
        let sorted = ServerSeat.sorted(["5", "2~1", "6", "3~9", "2~2"])
        #expect(sorted.map(\.seat.rawValue) == [1, 2, 3])
        #expect(sorted.map(\.ids) == [["5", "6"], ["2~1", "2~2"], ["3~9"]])
    }

    @Test func aTitleIsNamedByANumberOrAJellyfinIdAndByNothingElse() {
        for name in ["4009", "2~42", "98bf52a8c900deca4085473a81c97b4f", "3~98bf52a8c900deca4085473a81c97b4f"] { #expect(ServerSeat.isTitle(name), "\(name)") }
        for name in ["", "2~", "5d776b59ad5437001f79c6f8", "../../etc", "42?x=1", "98bf52a8c900deca4085473a81c97b4g", "tmdb-603"] { #expect(!ServerSeat.isTitle(name), "\(name)") }
    }

    @Test func wordsThatOnlyLookMarkedAreLeftAlone() {
        for text in ["~", "1~2", "100~5", "a~b", "/home/user/~backup/film.mkv"] {
            #expect(ServerSeat.of(text) == .first)
            #expect(ServerSeat.bare(text) == text)
        }
    }
}
