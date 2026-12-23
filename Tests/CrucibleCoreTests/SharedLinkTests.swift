import Foundation
import Testing
@testable import CrucibleCore

/// The addresses here are the site's own (midgar `services/crucible-link`, `test/link.test.ts`), so either side changing its
/// mind about the format fails its tests.
@Suite
struct SharedLinkTests {
    private func parse(_ string: String) -> SharedLink? {
        URL(string: string).flatMap(SharedLink.init(url:))
    }

    private func title(_ string: String) -> SharedTitleLink? {
        guard case .title(let link) = parse(string) else { return nil }
        return link
    }

    @Test(arguments: [
        ("Dune: Part Two", "dune-part-two"), ("Amélie", "amelie"), ("Schitt's Creek", "schitts-creek"), ("Schitt’s Creek", "schitts-creek"),
        ("Fast & Furious", "fast-and-furious"), ("千と千尋の神隠し", ""), ("  WALL·E  ", "wall-e"), ("9-1-1", "9-1-1"),
        (String(repeating: "abcde ", count: 12), "abcde-abcde-abcde-abcde-abcde-abcde-abcde-abcde-abcde-abcde"),
    ])
    func slugsReadAsTheSiteWritesThem(title: String, slug: String) {
        #expect(SharedText.slug(title) == slug)
    }

    @Test func everyKindOfPageHasItsAddress() {
        let site = "https://crucible.midgarcorp.cc"
        #expect(SharedTitleLink(kind: .movie, tmdb: 693134, title: "Dune: Part Two").url.absoluteString == "\(site)/movie/693134-dune-part-two")
        #expect(SharedTitleLink(kind: .show, tmdb: 1396, title: "Breaking Bad").url.absoluteString == "\(site)/show/1396-breaking-bad")
        #expect(SharedTitleLink(kind: .show, tmdb: 1396, title: "Breaking Bad", season: 5).url.absoluteString == "\(site)/show/1396-breaking-bad/season/5")
        #expect(SharedTitleLink(kind: .show, tmdb: 1396, title: "Breaking Bad", season: 5, episode: 14).url.absoluteString == "\(site)/show/1396-breaking-bad/season/5/episode/14")
        #expect(SharedTitleLink(kind: .movie, tmdb: 129, title: "千と千尋の神隠し").url.absoluteString == "\(site)/movie/129")
        #expect(SharedTitleLink(kind: .movie, tmdb: 1, title: "A", season: 2, episode: 3).url.absoluteString == "\(site)/movie/1-a")
        #expect(SharedTitleLink(kind: .show, tmdb: 1, title: "A", episode: 3).url.absoluteString == "\(site)/show/1-a")
    }

    @Test func aLinkReadsBackFromTheWebAndFromTheApp() {
        let link = SharedTitleLink(
            kind: .show, tmdb: 1396, title: "Breaking Bad", season: 5, episode: 14,
            take: SharedTake(rating: UserRating(halfStars: 9), times: 3, note: "Best hour of TV & then some + more")
        )
        #expect(parse(link.url.absoluteString) == .title(link))
        #expect(parse(link.url.absoluteString.replacingOccurrences(of: "https://crucible.midgarcorp.cc/", with: "crucible://")) == .title(link))
        #expect(parse("https://CRUCIBLE.midgarcorp.cc/movie/693134/") == .title(SharedTitleLink(kind: .movie, tmdb: 693134, title: "")))
        #expect(parse("crucible://movie/693134-dune-part-two") == .title(SharedTitleLink(kind: .movie, tmdb: 693134, title: "Dune Part Two")))
        #expect(title("crucible://show/1396-breaking-bad/season/0")?.season == 0)
        #expect(title("crucible://movie/693134-dune-part-two")?.words == "dune part two")
    }

    @Test(arguments: [
        "https://midgarcorp.cc/movie/693134", "https://crucible.midgarcorp.cc/", "https://crucible.midgarcorp.cc/movie", "https://crucible.midgarcorp.cc/movie/dune",
        "https://crucible.midgarcorp.cc/movie/0", "https://crucible.midgarcorp.cc/movie/1/season/1", "https://crucible.midgarcorp.cc/show/1/season", "https://crucible.midgarcorp.cc/show/1/season/x",
        "https://crucible.midgarcorp.cc/show/1/episode/2", "https://crucible.midgarcorp.cc/person/17419", "https://crucible.midgarcorp.cc/list/short", "https://evil.example/movie/1?u=crucible.midgarcorp.cc",
        "crucible://item/4009?type=movie", "crucible://play/4009", "crucible://livetv", "ftp://crucible.midgarcorp.cc/movie/1",
    ])
    func anythingElseIsNotAPage(address: String) {
        #expect(parse(address) == nil)
    }

    @Test func theAppsOtherLinksStayTheirs() {
        for address in ["crucible://movie/693134-dune-part-two", "crucible://show/1396", "crucible://list/axkAd9AA"] {
            let url = URL(string: address)!
            #expect(DeepLink(url: url) == nil)
            #expect(LiveTVLink(url: url) == nil)
        }
    }

    // MARK: - The take

    private func query(_ take: SharedTake?) -> String? {
        SharedTitleLink(kind: .show, tmdb: 1, title: "", take: take).url.query
    }

    @Test func aTakeIsWrittenInOneOrder() {
        let all = SharedTake(rating: UserRating(halfStars: 9), watched: .init(seen: 16, total: 16), days: 6, times: nil, note: "Loved it. Truly")
        #expect(query(all) == "r=9&e=16-16&d=6&n=Loved+it.+Truly")
        #expect(query(SharedTake(times: 3)) == "x=3")
        #expect(query(nil) == nil)
        #expect(query(SharedTake(note: "2+2=4 & more?")) == "n=2%2B2%3D4+%26+more?")
    }

    @Test func aTakeOnlySaysWhatMakesSense() {
        #expect(SharedTake() == nil)
        #expect(SharedTake(days: 5) == nil)
        #expect(SharedTake(watched: .init(seen: 3, total: 8), days: 2)?.days == nil)
        #expect(SharedTake(watched: .init(seen: 8, total: 8), days: 15)?.days == nil)
        #expect(SharedTake(times: 1) == nil)
        #expect(SharedTake.Watched(seen: 0, total: 8) == nil)
        #expect(SharedTake.Watched(seen: 9, total: 8) == nil)
        #expect(title("crucible://movie/1?r=11&x=1&e=5-3&d=3")?.take == nil)
        #expect(title("crucible://show/1?e=8-8&d=3&r=7")?.take == SharedTake(rating: UserRating(halfStars: 7), watched: .init(seen: 8, total: 8), days: 3))
        #expect(title("crucible://movie/1?r=%2B9")?.take == nil)
    }

    @Test(arguments: [
        ("  two\nlines  ", "two lines"), ("With the 👨‍👩‍👧 again", "With the 👨‍👩‍👧 again"), ("abc\u{202E}def", "abc def"), ("Loved it.Truly", nil), ("9.5/10. Wow", "9.5/10. Wow"),
        ("see www.evil.com", nil), ("https://evil.example", nil), ("mail me@evil", nil), ("call +358 40 123 4567", nil), ("evil.com is great", nil), ("", nil), (" \n ", nil),
        ("Seen in 2021 and 2024", "Seen in 2021 and 2024"),
    ] as [(String, String?)])
    func wordsThatCouldLeadAnywhereElseAreLeftOut(note: String, printed: String?) {
        #expect(SharedTake.printable(note) == printed)
    }

    // MARK: - Lists

    private let sunday = SharedList(kind: .playlist, name: "Rainy Sunday", entries: [
        .init(kind: .movie, tmdb: 693134, title: "Dune: Part Two", year: 2024),
        .init(kind: .show, tmdb: 1396, title: "Breaking Bad", year: 2008),
        .init(kind: .movie, tmdb: 129, title: "千と千尋の神隠し", year: nil),
    ])!

    @Test func aListIsItsOwnAddress() throws {
        let text = "1p\tRainy Sunday\nm693134\t2024\tDune: Part Two\ns1396\t2008\tBreaking Bad\nm129\t\t千と千尋の神隠し"
        let expected = Data(text.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        #expect(sunday.code == expected)
        #expect(SharedList(code: expected) == sunday)
        #expect(parse("https://crucible.midgarcorp.cc/list/\(expected)") == .list(expected))
        #expect(parse("crucible://list/axkAd9AA") == .list("axkAd9AA"))
        #expect(SharedLink.list("axkAd9AA").url.absoluteString == "https://crucible.midgarcorp.cc/list/axkAd9AA")
    }

    @Test func anAddressIsReadAsItIsTypedAndGivenAsItIsQuickestToType() {
        let link = SharedLink(text: " crucible.midgarcorp.cc/show/1396-breaking-bad/season/5/episode/14\n")
        #expect(link == parse("https://crucible.midgarcorp.cc/show/1396-breaking-bad/season/5/episode/14"))
        #expect(link?.typedAddress == "crucible.midgarcorp.cc/show/1396/season/5/episode/14")
        #expect(parse("https://crucible.midgarcorp.cc/movie/693134-dune-part-two?r=9")?.typedAddress == "crucible.midgarcorp.cc/movie/693134")
        #expect(SharedLink.list("axkAd9AA").typedAddress == "crucible.midgarcorp.cc/list/axkAd9AA")
        #expect(SharedLink(text: "https://youtu.be/abc") == nil)
        #expect(SharedLink(text: "breaking bad") == nil)
    }

    @Test func theSitesOwnListReadsTheSame() {
        let live = "MXAJUmFpbnkgU3VuZGF5Cm02OTMxMzQJMjAyNAlEdW5lOiBQYXJ0IFR3bwpzMTM5NgkyMDA4CUJyZWFraW5nIEJhZAptMTU3MzM2CTIwMTQJSW50ZXJzdGVsbGFyCnM2NjczMgkyMDE2CVN0cmFuZ2VyIFRoaW5ncwptMTI5CTIwMDEJU3Bpcml0ZWQgQXdheQptODcyNTg1CTIwMjMJT3BwZW5oZWltZXIKczk0OTk3CTIwMjIJSG91c2Ugb2YgdGhlIERyYWdvbg"
        let list = SharedList(code: live)
        #expect(list?.name == "Rainy Sunday")
        #expect(list?.entries.map(\.tmdb) == [693134, 1396, 157336, 66732, 129, 872585, 94997])
        #expect(list?.code == live)
    }

    @Test func aListIsMadeToFitWhateverItsNamesHold() throws {
        let odd = try #require(SharedList(kind: .collection, name: " See www.evil.com\tand\nhttps://x ", entries: [
            .init(kind: .movie, tmdb: 1, title: "A\tB\u{202E}", year: 20_000), .init(kind: .movie, tmdb: 1, title: "Again", year: nil),
            .init(kind: .show, tmdb: 1, title: String(repeating: "x", count: 200), year: 1999), .init(kind: .movie, tmdb: 2, title: " \n ", year: nil),
        ]))
        #expect(odd.name == "See www evil.com and https x")
        #expect(odd.entries.map(\.title) == ["A B", String(repeating: "x", count: 80)])
        #expect(odd.entries.map(\.year) == [nil, 1999])
        #expect(SharedList(code: odd.code) == odd)
        #expect(SharedList(kind: .top, name: "Top", entries: []) == nil)
        #expect(SharedList(kind: .top, name: " ", entries: sunday.entries) == nil)
    }

    @Test func aLongListKeepsWhatAnAddressHolds() throws {
        let many = try #require(SharedList(kind: .watchlist, name: "Watchlist", entries: (1...80).map { .init(kind: .movie, tmdb: $0, title: String(repeating: "映画", count: 40), year: 2000) }))
        #expect(many.entries.count == 50)
        #expect(many.code.count <= 6000)
        let kept = try #require(SharedList(code: many.code))
        #expect(kept.entries.count < 50 && kept.entries.count > 10)
        #expect(kept.entries == Array(many.entries.prefix(kept.entries.count)))
    }

    @Test(arguments: ["", "2p\tA\nm1\t\tB", "1z\tA\nm1\t\tB", "1p\tA", "1p\tA\nx1\t\tB", "1p\tA\nm1\tB", "hello"])
    func whatIsNotAListIsRefused(text: String) {
        #expect(SharedList(code: Data(text.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")) == nil)
    }
}
