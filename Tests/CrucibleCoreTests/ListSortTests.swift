import Foundation
import Testing
@testable import CrucibleCore

struct ListSortTests {
    private struct Row: ListSortable, Equatable {
        let id: Int
        var title = ""
        var year: Int?
        var episode: Int?

        func sortValue(_ field: ListSortField) -> ListSortValue? {
            switch field {
            case .title, .show: return .name(title)
            case .year: return .count(year)
            case .episode: return .count(episode)
            default: return nil
            }
        }
    }

    private func defaults() -> UserDefaults {
        let name = "ListSortTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func item(_ json: String) throws -> PlexMetadata {
        try JSONDecoder().decode(PlexMetadata.self, from: Data(json.utf8))
    }

    @Test func everySortSurvivesItsKey() {
        for field in ListSortField.allCases {
            for ascending in [true, false] {
                let sort = ListSort(field, ascending: ascending)
                #expect(ListSort(key: sort.key) == sort)
                if let server = sort.serverKey { #expect(ListSort(serverKey: server) == sort) }
            }
        }
        #expect(ListSort(key: "nonsense:asc") == nil)
        #expect(ListSort(key: "title") == nil)
        #expect(ListSort(key: "title:up") == nil)
    }

    @Test func missingValuesGoLastInBothDirectionsAndTiesKeepTheirPlace() {
        let rows = [Row(id: 1), Row(id: 2, year: 2001), Row(id: 3, year: 1999), Row(id: 4, year: 2001), Row(id: 5)]
        #expect(ListSort(.year, ascending: true).sorted(rows).map(\.id) == [3, 2, 4, 1, 5])
        #expect(ListSort(.year, ascending: false).sorted(rows).map(\.id) == [2, 4, 3, 1, 5])
    }

    @Test func sortingIsAPermutationAndRepeatsItself() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let rows = (0..<Int.random(in: 0...40, using: &generator)).map {
                Row(id: $0, title: ["A", "b", "C 10", "C 9", ""].randomElement(using: &generator)!, year: Bool.random(using: &generator) ? Int.random(in: 1990...1995) : nil)
            }
            for field in [ListSortField.standard, .title, .show, .year, .episode] {
                for ascending in [true, false] {
                    let sort = ListSort(field, ascending: ascending)
                    let once = sort.sorted(rows)
                    #expect(Set(once.map(\.id)) == Set(rows.map(\.id)) && once.count == rows.count)
                    if field != .standard { #expect(sort.sorted(once) == once) }
                }
            }
        }
    }

    @Test func namesCompareAsPeopleReadThem() {
        let rows = [Row(id: 1, title: "Part 10"), Row(id: 2, title: "part 9"), Row(id: 3, title: "Älva")]
        #expect(ListSort(.title).sorted(rows).map(\.id) == [3, 2, 1])
    }

    @Test func aShowsEpisodesStayInOrderWhicheverWayTheShowsRun() {
        let rows = [Row(id: 1, title: "B", episode: 2), Row(id: 2, title: "A", episode: 5), Row(id: 3, title: "B", episode: 1)]
        #expect(ListSort(.show, ascending: true).sorted(rows).map(\.id) == [2, 3, 1])
        #expect(ListSort(.show, ascending: false).sorted(rows).map(\.id) == [3, 1, 2])
    }

    @Test func theListsOwnOrderTurnsRound() {
        let rows = [Row(id: 1), Row(id: 2), Row(id: 3)]
        #expect(ListSort(.standard).sorted(rows).map(\.id) == [1, 2, 3])
        #expect(ListSort(.standard, ascending: false).sorted(rows).map(\.id) == [3, 2, 1])
    }

    @Test func eachListRemembersItsOwnOrderAndForgetsTheDefault() {
        let defaults = defaults()
        let first = SortableList.playlist("1")
        let second = SortableList.playlist("2")
        first.select(key: "year:desc", in: defaults)
        #expect(first.current(in: defaults) == ListSort(.year, ascending: false))
        #expect(!first.isStandard(in: defaults))
        #expect(second.isStandard(in: defaults))
        first.select(ListSort(.standard), in: defaults)
        #expect(defaults.object(forKey: first.storageKey) == nil)
        defaults.set("channel:asc", forKey: first.storageKey)
        #expect(first.current(in: defaults) == first.initial)
    }

    @Test func aMenuOffersOnlyWhatTheTitlesDifferIn() throws {
        let defaults = defaults()
        let items = [
            try item(#"{"ratingKey":"1","type":"movie","title":"A","year":1999,"duration":10}"#),
            try item(#"{"ratingKey":"2","type":"movie","title":"B","year":2001,"duration":10}"#),
        ]
        let list = SortableList.playlist("9")
        #expect(list.menu(for: items, in: defaults).fields.map(\.title) == ["Playlist Order", "Title", "Year", "Release Date"])
        list.select(ListSort(.duration), in: defaults)
        let menu = list.menu(for: items, in: defaults)
        #expect(menu.selectedTitle == "Duration")
        #expect(menu.directions.map(\.title) == ["Longest First", "Shortest First"])
        #expect(menu.spokenValue == "Duration, Longest First")
    }

    @Test func aListThatArrivesNewestFirstSaysSo() {
        let menu = SortableList.history.fullMenu(in: defaults())
        #expect(menu.fields.map(\.title) == ["Last Watched"])
        #expect(menu.directions.map(\.title) == ["Newest First", "Oldest First"])
        #expect(menu.directions.map(\.isSelected) == [true, false])
    }

    @Test func everyListsFieldsAreItsOwnAndStartInOne() {
        let lists: [SortableList] = [
            .collections, .collection("1"), .playlists, .playlist("1"), .watchlist, .homeRow(.recentlyAdded), .homeRow(.continueWatching),
            .homeRow(.upNext), .recentlyWatched(section: "1"), .folders(section: "1"), .genre, .rateWatched, .sharedList, .downloads,
            .downloadedShow, .liveChannels, .recordings, .cleanup, .requests, .incompatibleTitles, .titleRules, .filmography, .history,
        ]
        #expect(Set(lists.map(\.storageKey)).count == lists.count)
        for list in lists {
            #expect(Set(list.fields).count == list.fields.count)
            #expect(list.fields.contains(list.initial.field))
            #expect(Set(list.fullMenu(in: defaults()).fields.map(\.title)).count == list.fields.count, "\(list.scope) names two orders alike")
        }
        #expect(SortableList.genre.fields.allSatisfy { ListSort($0).serverKey != nil })
    }

    @Test func certificatesSortByTheAgeTheyAreFor() {
        #expect(["R", "G", "fi/K-12", "TV-14", "de/16", "PG-13"].sorted { AgeRating.age($0)! < AgeRating.age($1)! } == ["G", "fi/K-12", "PG-13", "TV-14", "de/16", "R"])
        #expect(AgeRating.age("Unrated") == nil)
        #expect(AgeRating.age(nil) == nil)
    }

    @Test func foldersStayAheadOfTitles() throws {
        let listing = LibraryFolderListing(
            folders: [.init(key: "/a", title: "A"), .init(key: "/b", title: "B")],
            media: [try item(#"{"ratingKey":"1","type":"movie","title":"X","year":1999}"#), try item(#"{"ratingKey":"2","type":"movie","title":"Y","year":2001}"#)]
        )
        let byYear = listing.sorted(by: ListSort(.year))
        #expect(byYear.folders.map(\.title) == ["A", "B"])
        #expect(byYear.media.map(\.title) == ["Y", "X"])
        #expect(listing.sorted(by: ListSort(.title, ascending: false)).folders.map(\.title) == ["B", "A"])
    }

    @Test func aGenreAcrossTwoLibrariesMergesInTheChosenOrder() throws {
        let movies = GenreSource(sectionId: "1", key: "a")
        let shows = GenreSource(sectionId: "2", key: "b")
        var pager = GenreMergePager(sources: [movies, shows], sort: ListSort(.year))
        let first = [2020, 2010].map { try! item(#"{"ratingKey":"m\#($0)","type":"movie","title":"M","year":\#($0)}"#) }
        let second = [2015, 2005].map { try! item(#"{"ratingKey":"s\#($0)","type":"show","title":"S","year":\#($0)}"#) }
        pager.apply(page: first, total: 2, start: 0, for: movies)
        pager.apply(page: second, total: 2, start: 0, for: shows)
        pager.release()
        #expect(pager.items.compactMap(\.year) == [2020, 2015, 2010, 2005])
    }
}
