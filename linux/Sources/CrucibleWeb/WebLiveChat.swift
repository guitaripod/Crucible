import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One message in a live broadcast's chat, as the site's own chat lists it: a viewer's message, a paid message, a
/// membership announcement or a note from the site.
package struct WebLiveChatMessage: Sendable, Equatable, Identifiable {
    /// What a message is, which decides how the chat room draws it.
    package enum Kind: String, Sendable, Equatable {
        case message, superchat, membership, system
    }

    /// The site's identifier for the message, which a removal names.
    package let id: String
    package let kind: Kind
    package let author: String?
    package let authorID: String?
    /// The largest picture the site offered for the author.
    package let avatar: String?
    package let text: String
    package let published: Date?
    /// What a paid message cost, as the site writes it, with its currency.
    package let amount: String?
    /// The colour a paid message is painted in, as the site gives it.
    package let accent: Int?
    package let isOwner: Bool
    package let isModerator: Bool
    package let isMember: Bool
    package let isVerified: Bool
}

/// The live chat page of a broadcast: the keys its calls need, the continuation that begins the stream, the messages
/// already on the page, and how long to wait before asking for more.
package struct WebLiveChatPage: Sendable, Equatable {
    package let apiKey: String
    package let clientVersion: String
    package let continuation: String?
    package let messages: [WebLiveChatMessage]
    package let isAvailable: Bool
    package let timeout: TimeInterval

    package init(apiKey: String, clientVersion: String, continuation: String?, messages: [WebLiveChatMessage],
                 isAvailable: Bool, timeout: TimeInterval) {
        self.apiKey = apiKey
        self.clientVersion = clientVersion
        self.continuation = continuation
        self.messages = messages
        self.isAvailable = isAvailable
        self.timeout = timeout
    }
}

/// One read of a live broadcast's chat: the messages it added or changed, the messages it took away, where the next
/// read starts, and how long to wait for it.
package struct WebLiveChatBatch: Sendable, Equatable {
    package let messages: [WebLiveChatMessage]
    package let removed: [String]
    package let continuation: String?
    package let timeout: TimeInterval
    package let isEnded: Bool

    package init(messages: [WebLiveChatMessage], removed: [String], continuation: String?, timeout: TimeInterval, isEnded: Bool) {
        self.messages = messages
        self.removed = removed
        self.continuation = continuation
        self.timeout = timeout
        self.isEnded = isEnded
    }
}

/// Why reading a live broadcast's chat failed.
package enum WebLiveChatError: Error, Equatable, Sendable {
    case unavailable
    case unreadable
    case http(Int)
    case network(String)
}

/// An anonymous reader of a YouTube broadcast's live chat: the page that starts it and the batches that follow, asked
/// for as the site's own chat asks for them and without the viewer's account.
package struct YouTubeLiveChat: Sendable {
    private static let userAgent = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36"
    private static let requestTimeout: TimeInterval = 20
    private static let pollDefault: TimeInterval = 3
    private static let pollBounds: ClosedRange<TimeInterval> = 1...10
    private static let textLimit = 2000

    private let videoID: String
    private let liveChatURL: String?

    package init(videoID: String, liveChatURL: String? = nil) {
        self.videoID = videoID
        self.liveChatURL = liveChatURL
    }

    /// The page that starts the broadcast's chat. A broadcast whose chat is turned off answers with an unavailable
    /// page rather than a failure.
    package func open() async throws -> WebLiveChatPage {
        let address = liveChatURL.flatMap { $0.isEmpty ? nil : $0 }
            ?? "https://www.youtube.com/live_chat?v=\(videoID)&embed_domain=www.youtube.com"
        guard let url = URL(string: address) else { throw WebLiveChatError.unreadable }
        var request = URLRequest(url: url)
        request.timeoutInterval = Self.requestTimeout
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
        return try Self.page(inHTML: try await fetch(request))
    }

    /// The messages that arrived since `page`, or an ended batch when the broadcast's chat has no continuation left.
    package func read(_ page: WebLiveChatPage) async throws -> WebLiveChatBatch {
        guard page.isAvailable, let continuation = page.continuation, !continuation.isEmpty else {
            return WebLiveChatBatch(messages: [], removed: [], continuation: nil, timeout: page.timeout, isEnded: true)
        }
        guard var components = URLComponents(string: "https://www.youtube.com/youtubei/v1/live_chat/get_live_chat") else {
            throw WebLiveChatError.unreadable
        }
        components.queryItems = [URLQueryItem(name: "prettyPrint", value: "false"), URLQueryItem(name: "key", value: page.apiKey)]
        guard let url = components.url else { throw WebLiveChatError.unreadable }
        let body: [String: Any] = [
            "context": ["client": ["clientName": "WEB", "clientVersion": page.clientVersion, "hl": "en", "gl": "US"]],
            "continuation": continuation
        ]
        guard let payload = try? JSONSerialization.data(withJSONObject: body) else { throw WebLiveChatError.unreadable }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.requestTimeout
        request.httpBody = payload
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
        return try Self.batch(inJSON: try await fetch(request))
    }

    /// Reads the page's initial data, its keys and the continuation that begins its chat.
    package static func page(inHTML data: Data) throws -> WebLiveChatPage {
        let html = String(decoding: data, as: UTF8.self)
        let root = try dictionary(initialData(in: html))
        guard let live = (root["contents"] as? [String: Any])?["liveChatRenderer"] as? [String: Any] else {
            return WebLiveChatPage(apiKey: "", clientVersion: "", continuation: nil, messages: [], isAvailable: false, timeout: pollDefault)
        }
        guard let apiKey = value(of: "INNERTUBE_API_KEY", in: html),
              let clientVersion = value(of: "INNERTUBE_CLIENT_VERSION", in: html) else {
            throw WebLiveChatError.unreadable
        }
        let next = continuation(in: live["continuations"])
        let actions = live["actions"] as? [[String: Any]] ?? []
        return WebLiveChatPage(apiKey: apiKey, clientVersion: clientVersion, continuation: next.token,
                               messages: parse(actions: actions, now: Date()).messages, isAvailable: true, timeout: next.timeout)
    }

    /// Reads one answer to a chat call: the messages and removals it holds, where the next read starts, and whether the
    /// broadcast's chat is over.
    package static func batch(inJSON data: Data, now: Date = Date()) throws -> WebLiveChatBatch {
        let root = try dictionary(data)
        guard let contents = root["continuationContents"] as? [String: Any],
              let live = contents["liveChatContinuation"] as? [String: Any] else {
            throw WebLiveChatError.unreadable
        }
        let actions = live["actions"] as? [[String: Any]] ?? []
        let parsed = parse(actions: actions, now: now)
        let next = continuation(in: live["continuations"])
        return WebLiveChatBatch(messages: parsed.messages, removed: parsed.removed, continuation: next.token,
                                timeout: next.timeout, isEnded: next.token == nil)
    }

    private func fetch(_ request: URLRequest) async throws -> Data {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw WebLiveChatError.unreadable }
            guard http.statusCode == 200 else { throw WebLiveChatError.http(http.statusCode) }
            return data
        } catch let error as WebLiveChatError {
            throw error
        } catch {
            throw WebLiveChatError.network(error.localizedDescription)
        }
    }

    private static func initialData(in html: String) throws -> Data {
        let pattern = #"window\s*\[\s*["']ytInitialData["']\s*\]\s*=\s*"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range, in: html) else { throw WebLiveChatError.unreadable }
        return try balancedObject(in: html, from: range.upperBound)
    }

    private static func balancedObject(in text: String, from start: String.Index) throws -> Data {
        var index = start
        while index < text.endIndex, text[index].isWhitespace { index = text.index(after: index) }
        guard index < text.endIndex, text[index] == "{" else { throw WebLiveChatError.unreadable }
        let begin = index
        var depth = 0
        var inString = false
        var escaped = false
        while index < text.endIndex {
            let character = text[index]
            if inString {
                if escaped {
                    escaped = false
                } else if character == "\\" {
                    escaped = true
                } else if character == "\"" {
                    inString = false
                }
            } else if character == "\"" {
                inString = true
            } else if character == "{" {
                depth += 1
            } else if character == "}" {
                depth -= 1
                if depth == 0 {
                    guard let data = String(text[begin...index]).data(using: .utf8) else { throw WebLiveChatError.unreadable }
                    return data
                }
            }
            index = text.index(after: index)
        }
        throw WebLiveChatError.unreadable
    }

    private static func value(of key: String, in html: String) -> String? {
        let pattern = "[\"']\(key)[\"']\\s*:\\s*[\"']([^\"']+)[\"']"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 1), in: html) else { return nil }
        return String(html[range])
    }

    private static func dictionary(_ data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data), let root = object as? [String: Any] else {
            throw WebLiveChatError.unreadable
        }
        return root
    }

    private struct Route {
        let token: String?
        let timeout: TimeInterval
    }

    private static func continuation(in value: Any?) -> Route {
        guard let entries = value as? [[String: Any]], let first = entries.first else {
            return Route(token: nil, timeout: pollDefault)
        }
        for key in ["invalidationContinuationData", "timedContinuationData", "reloadContinuationData"] {
            if let data = first[key] as? [String: Any] {
                let token = (data["continuation"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                return Route(token: token, timeout: pollTimeout(data["timeoutMs"]))
            }
        }
        return Route(token: nil, timeout: pollDefault)
    }

    private static func pollTimeout(_ value: Any?) -> TimeInterval {
        let seconds = (number(value) ?? pollDefault * 1000) / 1000
        return min(max(seconds, pollBounds.lowerBound), pollBounds.upperBound)
    }

    private struct ParsedActions {
        var messages: [WebLiveChatMessage] = []
        var removed: [String] = []
        private var seen: Set<String> = []

        mutating func add(_ message: WebLiveChatMessage) {
            guard seen.insert(message.id).inserted else { return }
            messages.append(message)
        }

        mutating func remove(_ id: String) {
            if !removed.contains(id) { removed.append(id) }
            messages.removeAll { $0.id == id }
            seen.remove(id)
        }
    }

    private static func parse(actions: [[String: Any]], now: Date) -> ParsedActions {
        var parsed = ParsedActions()
        for action in actions {
            if let remove = action["removeChatItemAction"] as? [String: Any],
               let target = remove["targetItemId"] as? String {
                parsed.remove(target)
                continue
            }
            if let replace = action["replaceChatItemAction"] as? [String: Any] {
                if let target = replace["targetItemId"] as? String { parsed.remove(target) }
                if let item = replace["replacementItem"] as? [String: Any],
                   let message = message(from: (item["item"] as? [String: Any]) ?? item, now: now) {
                    parsed.add(message)
                }
                continue
            }
            if let add = action["addChatItemAction"] as? [String: Any],
               let item = add["item"] as? [String: Any],
               let message = message(from: item, now: now) {
                parsed.add(message)
            }
        }
        return parsed
    }

    private static func message(from item: [String: Any], now: Date) -> WebLiveChatMessage? {
        if let renderer = item["liveChatTextMessageRenderer"] as? [String: Any] {
            return make(renderer, kind: .message, text: text(renderer["message"]), amount: nil, accent: nil, now: now)
        }
        if let renderer = item["liveChatPaidMessageRenderer"] as? [String: Any] {
            let paid = text(renderer["purchaseAmountText"])
            return make(renderer, kind: .superchat, text: text(renderer["message"]), amount: paid.isEmpty ? nil : paid,
                        accent: integer(renderer["bodyBackgroundColor"]), now: now)
        }
        if let renderer = item["liveChatMembershipItemRenderer"] as? [String: Any] {
            let body = firstText([renderer["message"], renderer["headerSubtext"]])
            return make(renderer, kind: .membership, text: body, amount: nil, accent: nil, now: now)
        }
        if let renderer = item["liveChatSponsorshipsGiftPurchaseAnnouncementRenderer"] as? [String: Any] {
            return gift(renderer, now: now)
        }
        if let renderer = item["liveChatSponsorshipsGiftRedemptionAnnouncementRenderer"] as? [String: Any] {
            return gift(renderer, now: now)
        }
        if let renderer = item["liveChatViewerEngagementMessageRenderer"] as? [String: Any] {
            return make(renderer, kind: .system, text: text(renderer["message"]), amount: nil, accent: nil, now: now)
        }
        return nil
    }

    private static func gift(_ renderer: [String: Any], now: Date) -> WebLiveChatMessage? {
        let header = (renderer["header"] as? [String: Any])?["liveChatSponsorshipsHeaderRenderer"] as? [String: Any] ?? [:]
        var merged = renderer
        for (key, value) in header where merged[key] == nil { merged[key] = value }
        let body = firstText([merged["message"], merged["primaryText"], merged["headerPrimaryText"], merged["headerSubtext"]])
        return make(merged, kind: .membership, text: body, amount: nil, accent: nil, now: now)
    }

    private static func make(_ renderer: [String: Any], kind: WebLiveChatMessage.Kind, text body: String, amount: String?,
                             accent: Int?, now: Date) -> WebLiveChatMessage? {
        guard let id = renderer["id"] as? String else { return nil }
        let roles = badges(renderer)
        return WebLiveChatMessage(id: id, kind: kind, author: author(renderer),
                                  authorID: renderer["authorExternalChannelId"] as? String,
                                  avatar: avatar(renderer["authorPhoto"]), text: clamp(body),
                                  published: published(renderer["timestampUsec"], now: now), amount: amount, accent: accent,
                                  isOwner: roles.owner, isModerator: roles.moderator, isMember: roles.member,
                                  isVerified: roles.verified)
    }

    private static func text(_ value: Any?) -> String {
        if let string = value as? String { return string }
        guard let dictionary = value as? [String: Any] else { return "" }
        if let simple = dictionary["simpleText"] as? String { return simple }
        if let plain = dictionary["text"] as? String { return plain }
        guard let runs = dictionary["runs"] as? [[String: Any]] else { return "" }
        return runs.map(run).joined()
    }

    private static func run(_ run: [String: Any]) -> String {
        if let text = run["text"] as? String { return text }
        guard let emoji = run["emoji"] as? [String: Any] else { return "" }
        return emojiText(emoji)
    }

    /// An emoji as text: a standard one as the character itself, whose id it is, and a channel's own picture, whose id
    /// names the channel and the image, as its first shortcut (`:wave:`).
    private static func emojiText(_ emoji: [String: Any]) -> String {
        let id = emoji["emojiId"] as? String ?? ""
        let shortcut = (emoji["shortcuts"] as? [Any])?.compactMap { $0 as? String }.first
        let isCustom = emoji["isCustomEmoji"] as? Bool == true || id.contains("/") || id.unicodeScalars.allSatisfy(\.isASCII)
        if !isCustom, !id.isEmpty { return id }
        return shortcut ?? id
    }

    private static func firstText(_ values: [Any?]) -> String {
        for value in values {
            let body = text(value)
            if !body.isEmpty { return body }
        }
        return ""
    }

    private static func author(_ renderer: [String: Any]) -> String? {
        let name = text(renderer["authorName"])
        return name.isEmpty ? nil : name
    }

    private static func avatar(_ value: Any?) -> String? {
        guard let photo = value as? [String: Any], let thumbnails = photo["thumbnails"] as? [[String: Any]],
              !thumbnails.isEmpty else { return nil }
        let largest = thumbnails.max { pictureSize($0) < pictureSize($1) }
        if let largest, pictureSize(largest) > 0 { return largest["url"] as? String }
        return thumbnails.last?["url"] as? String
    }

    private static func pictureSize(_ thumbnail: [String: Any]) -> Double {
        let width = number(thumbnail["width"])
        let height = number(thumbnail["height"])
        let side = width ?? height ?? 0
        return (width ?? side) * (height ?? side)
    }

    private struct Roles {
        var owner = false
        var moderator = false
        var member = false
        var verified = false
    }

    private static func badges(_ renderer: [String: Any]) -> Roles {
        var roles = Roles()
        for badge in renderer["authorBadges"] as? [[String: Any]] ?? [] {
            guard let style = badge["liveChatAuthorBadgeRenderer"] as? [String: Any] else { continue }
            let icon = (style["icon"] as? [String: Any])?["iconType"] as? String ?? ""
            let label = ((style["accessibility"] as? [String: Any])?["accessibilityData"] as? [String: Any])?["label"] as? String
                ?? style["tooltip"] as? String ?? ""
            let marker = (icon + " " + label).lowercased()
            if marker.contains("owner") { roles.owner = true }
            if marker.contains("moderator") { roles.moderator = true }
            if marker.contains("member") { roles.member = true }
            if marker.contains("sponsor") { roles.member = true }
            if marker.contains("verified") { roles.verified = true }
        }
        if let name = renderer["authorName"] as? [String: Any] {
            if name["isVerified"] as? Bool == true || name["verified"] as? Bool == true { roles.verified = true }
            let icon = (name["icon"] as? [String: Any])?["iconType"] as? String ?? ""
            if icon.lowercased().contains("verified") { roles.verified = true }
        }
        if renderer["isVerified"] as? Bool == true { roles.verified = true }
        return roles
    }

    private static func published(_ value: Any?, now: Date) -> Date? {
        guard let usec = number(value), usec > 0 else { return now }
        return Date(timeIntervalSince1970: usec / 1_000_000)
    }

    private static func integer(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        guard let text = value as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("#") { return Int(trimmed.dropFirst(), radix: 16) }
        if trimmed.lowercased().hasPrefix("0x") { return Int(trimmed.dropFirst(2), radix: 16) }
        if let decimal = Int(trimmed) { return decimal }
        return Int(trimmed, radix: 16)
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let text = value as? String { return Double(text) }
        return nil
    }

    private static func clamp(_ text: String) -> String {
        text.count > textLimit ? String(text.prefix(textLimit)) : text
    }
}
