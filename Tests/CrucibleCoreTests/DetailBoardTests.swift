import Foundation
import Testing
@testable import CrucibleCore

struct DetailBoardTests {
    @Test func narrowOrShortPagesKeepOneColumn() {
        #expect(DetailBoard.layout(.show, width: 1099, height: 1000, margin: 48, gutter: 32, seasons: 4) == nil)
        #expect(DetailBoard.layout(.title, width: 744, height: 1133, margin: 20, gutter: 20) == nil)
        #expect(DetailBoard.layout(.title, width: 1600, height: 600, margin: 48, gutter: 32) == nil)
    }

    @Test func anIPadHeldWideGetsTheMainColumnAndTheAside() throws {
        let board = try #require(DetailBoard.layout(.show, width: 1194, height: 834, margin: 20, gutter: 20, seasons: 4))
        #expect(board.lanes.map(\.column) == [.main, .aside])
        #expect(board.column(for: .seasons) == .main)
    }

    @Test func aWideShowGivesItsSeasonsAColumn() throws {
        let board = try #require(DetailBoard.layout(.show, width: 1660, height: 1040, margin: 48, gutter: 32, seasons: 4))
        #expect(board.lanes.map(\.column) == [.seasons, .main, .aside])
        #expect(board.column(for: .seasons) == .seasons)
    }

    @Test func aShowWithOneSeasonHasNoSeasonsColumn() throws {
        let board = try #require(DetailBoard.layout(.show, width: 2300, height: 1300, margin: 48, gutter: 32, seasons: 1))
        #expect(board.lanes.map(\.column) == [.main, .aside])
    }

    @Test func aWideTitleListsItsPeopleInAColumnOfTheirOwn() throws {
        let narrow = try #require(DetailBoard.layout(.title, width: 1699, height: 1000, margin: 48, gutter: 32))
        #expect(narrow.lanes.map(\.column) == [.main, .aside])
        let wide = try #require(DetailBoard.layout(.title, width: 1700, height: 1000, margin: 48, gutter: 32))
        #expect(wide.lanes.map(\.column) == [.main, .people, .aside])
        #expect(try #require(wide.lane(.people)).width >= 280)
        let show = try #require(DetailBoard.layout(.show, width: 2300, height: 1300, margin: 48, gutter: 32, seasons: 3))
        #expect(!show.hasPeopleColumn)
        let person = try #require(DetailBoard.layout(.person, width: 2300, height: 1300, margin: 48, gutter: 32))
        #expect(!person.hasPeopleColumn)
    }

    @Test func lanesFillThePageBetweenItsMarginsWithoutOverlapping() {
        for width in stride(from: 1100.0, through: 3840, by: 37) {
            for page in [DetailBoard.Page.show, .title, .person] {
                guard let board = DetailBoard.layout(page, width: width, height: 1000, margin: 48, gutter: 32, seasons: 3) else {
                    Issue.record("no board at \(width)")
                    continue
                }
                let lanes = board.lanes
                #expect(abs(lanes[0].x - 48) < 0.001)
                #expect(abs((lanes[lanes.count - 1].x + lanes[lanes.count - 1].width) - (width - 48)) < 0.001)
                for (left, right) in zip(lanes, lanes.dropFirst()) {
                    #expect(abs(right.x - (left.x + left.width + 32)) < 0.001)
                }
                let main = board.lane(.main)!.width
                #expect(main >= 560, "main column \(main) at \(width)")
                #expect(board.lane(.aside)!.width <= 620)
            }
        }
    }

    @Test func slotsGoWhereTheirPageReadsThem() throws {
        let show = try #require(DetailBoard.layout(.show, width: 1800, height: 1000, margin: 48, gutter: 32, seasons: 2))
        let placed = show.place([.seasons, .episodes, .inspector, .cast, .community, .related])
        #expect(placed[.seasons] == [.seasons])
        #expect(placed[.main] == [.episodes, .related])
        #expect(placed[.aside] == [.inspector, .cast, .community])

        let title = try #require(DetailBoard.layout(.title, width: 1600, height: 1000, margin: 48, gutter: 32))
        let titlePlaced = title.place([.fightCard, .episodes, .extras, .cast, .community, .related, .information])
        #expect(titlePlaced[.main] == [.fightCard, .episodes, .extras, .cast, .related])
        #expect(titlePlaced[.aside] == [.community, .information])

        let wideTitle = try #require(DetailBoard.layout(.title, width: 2300, height: 1300, margin: 48, gutter: 32))
        let widePlaced = wideTitle.place([.episodes, .extras, .cast, .community, .related, .information])
        #expect(widePlaced[.main] == [.episodes, .extras, .related])
        #expect(widePlaced[.people] == [.cast])
        #expect(widePlaced[.aside] == [.community, .information])

        let person = try #require(DetailBoard.layout(.person, width: 1800, height: 1000, margin: 48, gutter: 32))
        let personPlaced = person.place([.portrait, .knownFor, .filmography, .library, .castmates, .information])
        #expect(personPlaced[.main] == [.knownFor, .filmography, .library])
        #expect(personPlaced[.aside] == [.portrait, .castmates, .information])
    }
}
