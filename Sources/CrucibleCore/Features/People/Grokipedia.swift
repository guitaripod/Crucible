import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Grokipedia's page for a person, worked out from the English Wikipedia article Plex links them to: Grokipedia names
/// its pages after Wikipedia's titles, so `Guns_N'_Roses` on one is `Guns_N%27_Roses` on the other.
package enum Grokipedia {
    /// The title of the English Wikipedia article `url` opens ("AC/DC" for `https://en.wikipedia.org/wiki/AC%2FDC`), or nil
    /// for another language's Wikipedia or a page that is not an article.
    package static func title(fromWikipedia url: URL) -> String? {
        guard let host = url.host?.lowercased(), ["en.wikipedia.org", "en.m.wikipedia.org"].contains(host) else { return nil }
        let path = url.path
        guard path.hasPrefix("/wiki/") else { return nil }
        let title = String(path.dropFirst("/wiki/".count)).replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : title
    }

    /// Grokipedia's address for the article titled `title`: spaces become underscores and everything but plain ASCII
    /// letters, digits and `-._~()` is percent-encoded, a slash included, which Grokipedia reads as part of the title.
    package static func pageURL(title: String) -> URL? {
        let slug = title.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "_")
        guard !slug.isEmpty, let encoded = slug.addingPercentEncoding(withAllowedCharacters: slugAllowed) else { return nil }
        return URL(string: "https://grokipedia.com/page/" + encoded)
    }

    /// Grokipedia's address for the English Wikipedia article `url` opens, or nil when it opens no such article.
    package static func pageURL(forWikipedia url: URL) -> URL? {
        title(fromWikipedia: url).flatMap(pageURL(title:))
    }

    private static let slugAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~()")
}

/// Asks Grokipedia whether it holds a page, with a HEAD request, and remembers a yes or a no for the life of the app so
/// a person's page asks once; a request that fails is not remembered and is asked again next time.
package actor GrokipediaLookup {
    package static let shared = GrokipediaLookup()

    private var answers: [URL: Bool] = [:]

    package init() {}

    /// Whether `url` answers 200. A 404, any other status or no answer at all counts as no page.
    package func hasPage(_ url: URL) async -> Bool {
        if let known = answers[url] { return known }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await HTTPSession.current.data(for: request),
              let status = (response as? HTTPURLResponse)?.statusCode else { return false }
        if status == 200 || status == 404 { answers[url] = status == 200 }
        return status == 200
    }
}
