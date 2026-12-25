import Foundation
import Testing
@testable import CrucibleCore

struct GrokipediaTests {
    @Test(arguments: [
        ("https://en.wikipedia.org/wiki/Bj%C3%B6rk", "Björk", "https://grokipedia.com/page/Bj%C3%B6rk"),
        ("https://en.wikipedia.org/wiki/AC%2FDC", "AC/DC", "https://grokipedia.com/page/AC%2FDC"),
        ("https://en.wikipedia.org/wiki/Guns_N%27_Roses", "Guns N' Roses", "https://grokipedia.com/page/Guns_N%27_Roses"),
        ("https://en.wikipedia.org/wiki/Guns_N'_Roses", "Guns N' Roses", "https://grokipedia.com/page/Guns_N%27_Roses"),
        ("https://en.m.wikipedia.org/wiki/Nirvana_(band)", "Nirvana (band)", "https://grokipedia.com/page/Nirvana_(band)"),
        ("https://en.wikipedia.org/wiki/Harrison_Ford#Early_life", "Harrison Ford", "https://grokipedia.com/page/Harrison_Ford"),
    ])
    func anEnglishArticleNamesItsGrokipediaPage(wikipedia: String, title: String, grokipedia: String) throws {
        let url = try #require(URL(string: wikipedia))
        #expect(Grokipedia.title(fromWikipedia: url) == title)
        #expect(Grokipedia.pageURL(forWikipedia: url)?.absoluteString == grokipedia)
    }

    @Test(arguments: [
        "https://fi.wikipedia.org/wiki/Bj%C3%B6rk",
        "https://en.wikipedia.org/w/index.php?title=Bj%C3%B6rk",
        "https://en.wikipedia.org/wiki/",
        "https://www.imdb.com/name/nm0000148",
    ])
    func anythingButAnEnglishArticleHasNoGrokipediaPage(wikipedia: String) throws {
        #expect(Grokipedia.pageURL(forWikipedia: try #require(URL(string: wikipedia))) == nil)
    }

    @Test func aTitleIsEncodedForGrokipediasPath() {
        #expect(Grokipedia.pageURL(title: "Sigur Rós")?.absoluteString == "https://grokipedia.com/page/Sigur_R%C3%B3s")
        #expect(Grokipedia.pageURL(title: "  ") == nil)
    }

    @Test func grokipediasLinkTakesWikipediasPlaceOnceFound() throws {
        let wikipedia = try #require(URL(string: "https://en.wikipedia.org/wiki/Bj%C3%B6rk"))
        let imdb = try #require(URL(string: "https://www.imdb.com/name/nm0001941"))
        let profile = PlexPersonProfile(tagKey: "b", name: "Björk", links: [PlexPersonLink(kind: .imdb, url: imdb), PlexPersonLink(kind: .wikipedia, url: wikipedia)])
        var page = PersonPage(seed: PersonSeed(role: PlexRole(id: 1, tag: "Björk", role: nil, thumb: nil, tagKey: "b")), profile: profile)
        #expect(page.links.map(\.kind) == [.imdb, .wikipedia], "no Grokipedia link until Grokipedia answers")
        page.grokipedia = page.grokipediaCandidate
        #expect(page.links.map(\.kind) == [.imdb, .grokipedia])
        #expect(page.biographyArticle == wikipedia, "the biography's credit still leads to its article")
        #expect(page.links[1].url.absoluteString == "https://grokipedia.com/page/Bj%C3%B6rk")
        page.grokipedia = URL(string: "https://grokipedia.com/page/Someone_else")
        #expect(page.links.map(\.kind) == [.imdb, .wikipedia], "an answer about another article adds nothing")
    }

    @Test func aGrokipediaLinkFromPlexLeavesWikipediaOut() throws {
        let links = try [
            PlexPersonLink(kind: .wikipedia, url: #require(URL(string: "https://en.wikipedia.org/wiki/Bj%C3%B6rk"))),
            PlexPersonLink(kind: .grokipedia, url: #require(URL(string: "https://grokipedia.com/page/Bj%C3%B6rk"))),
        ]
        let page = PersonPage(seed: PersonSeed(role: PlexRole(id: 1, tag: "Björk", role: nil, thumb: nil, tagKey: "b")),
                              profile: PlexPersonProfile(tagKey: "b", name: "Björk", links: links))
        #expect(page.links.map(\.kind) == [.grokipedia])
    }
}

@MainActor
struct GrokipediaPageLoaderTests {
    private static func pages(grokipedia: @escaping @Sendable (URL) async -> Bool) async -> [PersonPage] {
        let store = PersonProfileStore(
            fetch: { endpoint, _ in
                let path = try endpoint.urlRequest(baseURL: URL(string: "http://h")!, token: nil).url!.path
                let answer: [String: Any] = path.hasSuffix("/credits") || path.hasSuffix("/person_known_for")
                    ? ["MediaContainer": ["size": 0]] : grokipediaProfileAnswer()
                return try JSONSerialization.data(withJSONObject: answer)
            },
            token: { "tok" },
            directory: nil
        )
        let seed = PersonSeed(role: PlexRole(id: 7, tag: "Björk", role: nil, thumb: nil, tagKey: "b"))
        var pages: [PersonPage] = []
        for await page in PersonPageLoader.pages(seed, api: APIClient(baseURL: URL(string: "http://h")!, token: "t"), store: store,
                                                library: { _, _ in [] }, grokipedia: grokipedia) {
            pages.append(page)
        }
        return pages
    }

    @Test func aPageGrokipediaHoldsIsLinkedInWikipediasPlace() async throws {
        let asked = Asked()
        let pages = await Self.pages { await asked.record($0); return true }
        let last = try #require(pages.last)
        #expect(last.links.map(\.kind) == [.grokipedia])
        #expect(last.links.first?.url.absoluteString == "https://grokipedia.com/page/Bj%C3%B6rk")
        #expect(await asked.urls.count == 1, "Grokipedia is asked once per article")
    }

    @Test func aPageGrokipediaLacksKeepsWikipediaAlone() async throws {
        let pages = await Self.pages { _ in false }
        #expect(try #require(pages.last).links.map(\.kind) == [.wikipedia])
    }
}

/// Plex's profile of a person whose only link is their English Wikipedia article.
private func grokipediaProfileAnswer() -> [String: Any] {
    ["MediaContainer": ["size": 1, "Metadata": [[
        "type": "person", "title": "Björk",
        "External": [["type": "wikipedia", "url": "https://en.wikipedia.org/wiki/Bj%C3%B6rk"]],
    ]]]]
}

private actor Asked {
    var urls: [URL] = []
    func record(_ url: URL) { urls.append(url) }
}
