import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// How the signed-in account rated a video, in the site's own words.
package enum WebRating: String, Sendable, Equatable {
    case like = "LIKE"
    case dislike = "DISLIKE"
    case none = "INDIFFERENT"

    /// The endpoint that leaves a video rated this way.
    var endpoint: String {
        switch self {
        case .like: "like/like"
        case .dislike: "like/dislike"
        case .none: "like/removelike"
        }
    }

    /// The rating a press on `pressed` leaves: the same press again takes it back.
    package func pressing(_ pressed: WebRating) -> WebRating {
        self == pressed ? .none : pressed
    }
}

/// A video's likes and dislikes. YouTube shows only the likes; the dislikes are the Return YouTube Dislike estimate.
package struct WebVotes: Equatable, Sendable {
    package var likes: Int?
    package var dislikes: Int?

    package init(likes: Int?, dislikes: Int?) {
        self.likes = likes
        self.dislikes = dislikes
    }

    /// The counts after the viewer's own rating moved from `old` to `new`, so a press shows at once.
    package func rerated(from old: WebRating, to new: WebRating) -> WebVotes {
        func step(_ count: Int?, _ rating: WebRating) -> Int? {
            guard let count else { return nil }
            let delta = (new == rating ? 1 : 0) - (old == rating ? 1 : 0)
            return max(count + delta, 0)
        }
        return WebVotes(likes: step(likes, .like), dislikes: step(dislikes, .dislike))
    }
}

/// The signed-in account's rating of videos: reading it from the watch page's data and changing it through the same
/// endpoints the site's like and dislike buttons call.
package struct YouTubeRatings: Sendable {
    private let client: YouTubeClient

    package init(cookies: YouTubeCookies) {
        client = YouTubeClient(cookies: cookies)
    }

    package func rating(of videoID: String) async throws -> WebRating {
        try Self.rating(in: try await client.call("next", ["videoId": videoID]))
    }

    package func rate(_ videoID: String, _ rating: WebRating) async throws {
        let data = try await client.call(rating.endpoint, ["target": ["videoId": videoID]])
        if Self.isSignedOut(data) { throw YouTubeError.signedOut }
    }

    /// Rates a video through an account's calls.
    package static func rate(_ videoID: String, _ rating: WebRating, with account: YouTubeAccount) async throws {
        try await account.rate(videoID, rating)
    }

    /// The account's rating in a `next` answer: the first `likeStatus` it carries, which is the video's own.
    package static func rating(in data: Data) throws -> WebRating {
        if isSignedOut(data) { throw YouTubeError.signedOut }
        let text = String(decoding: data, as: UTF8.self)
        guard let range = text.range(of: #""likeStatus":"([A-Z]+)""#, options: .regularExpression) else { throw YouTubeError.unreadable }
        let status = text[range].dropFirst(#""likeStatus":""#.count).dropLast()
        return WebRating(rawValue: String(status)) ?? .none
    }

    private static func isSignedOut(_ data: Data) -> Bool {
        String(decoding: data, as: UTF8.self).contains(#""loggedOut":true"#)
    }
}

/// The Return YouTube Dislike archive's counts for a video.
package enum ReturnYouTubeDislike {
    package static func votes(of videoID: String) async throws -> WebVotes {
        var components = URLComponents(string: "https://returnyoutubedislikeapi.com/votes")!
        components.queryItems = [URLQueryItem(name: "videoId", value: videoID)]
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 15
        request.setValue(YouTubeClient.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw YouTubeError.unreadable }
        guard http.statusCode == 200 else { throw YouTubeError.http(http.statusCode) }
        return try votes(in: data)
    }

    package static func votes(in data: Data) throws -> WebVotes {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw YouTubeError.unreadable }
        func count(_ key: String) -> Int? { (root[key] as? NSNumber)?.intValue }
        return WebVotes(likes: count("likes"), dislikes: count("dislikes"))
    }
}
