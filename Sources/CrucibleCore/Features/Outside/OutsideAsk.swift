import CrucibleShelf
import Foundation

/// What somebody asks of Crucible without opening it first: of Siri, a shortcut, a widget, the Control Center or the menu of a
/// desktop's launcher. Each of them makes one of these links and the app's router does it, so a wish means the same wherever it
/// is spoken. `DeepLink` names a title by its number; here the title is named as somebody would say it.
package enum OutsideAsk: Equatable, Sendable {
    /// Go on with what was watched last.
    case resume
    /// Play the title these words name.
    case play(named: String)
    /// Search the library for these words, or open an empty search field.
    case search(String?)
    /// Find the film or episode where this happens.
    case scene(String)
    case page(OutsidePage)
    /// What a locked widget leads to.
    case pro

    package init?(url: URL) {
        guard url.scheme?.lowercased() == DeepLink.scheme, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let words = SearchQuery.normalized(parts.queryItems?.first { $0.name == "q" }?.value)
        let name = parts.path.split(separator: "/").first.map(String.init)
        switch parts.host?.lowercased() {
        case "resume": self = .resume
        case "play" where name == nil && !words.isEmpty: self = .play(named: words)
        case "search": self = .search(words.isEmpty ? nil : words)
        case "scene" where !words.isEmpty: self = .scene(words)
        case "page":
            guard let page = name.flatMap(OutsidePage.init(rawValue:)) else { return nil }
            self = .page(page)
        case "pro": self = .pro
        default: return nil
        }
    }

    package var url: URL {
        switch self {
        case .resume: OutsideLinks.resume
        case .play(let name): Self.link("play", words: name)
        case .search(let words): Self.link("search", words: words)
        case .scene(let words): Self.link("scene", words: words)
        case .page(let page): URL(string: "\(DeepLink.scheme)://page/\(page.rawValue)")!
        case .pro: OutsideLinks.widgets
        }
    }

    private static func link(_ host: String, words: String?) -> URL {
        var parts = URLComponents()
        parts.scheme = DeepLink.scheme
        parts.host = host
        parts.queryItems = words.map { [URLQueryItem(name: "q", value: $0)] }
        return parts.url ?? OutsideLinks.resume
    }
}

/// The pages a shortcut can open.
package enum OutsidePage: String, CaseIterable, Sendable {
    case home
    case library
    case guide
    case downloads
    case statistics
    case search
}
