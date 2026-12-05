import Foundation

/// The protobuf the site's web client hands back to it as opaque `params`: written here for a comment, a reply or a vote
/// on any comment the viewer sees, so acting on one never needs a page of the site's own comments first. The fields are
/// the ones the site's own buttons carry (tests hold the bytes to captured ones).
package enum YouTubeParams {
    package enum CommentAction: Int, Sendable {
        case dislike = 4
        case like = 5
        case delete = 6
    }

    package static func createComment(videoID: String) -> String {
        var message = Protobuf()
        message.string(2, videoID)
        message.message(5) { $0.varint(1, 0) }
        message.varint(10, 7)
        message.varint(45, 1)
        message.varint(53, 0)
        return message.base64
    }

    package static func createReply(videoID: String, commentID: String) -> String {
        var message = Protobuf()
        message.string(2, videoID)
        message.string(4, commentID)
        message.message(5) { $0.varint(1, 0) }
        message.varint(10, 7)
        message.varint(27, 0)
        message.varint(29, 0)
        message.string(43, "")
        message.varint(45, 1)
        message.varint(53, 0)
        return message.base64
    }

    /// A like, a dislike (or, with `undo`, taking either back) or deleting the viewer's own comment.
    package static func commentAction(_ action: CommentAction, undo: Bool = false, commentID: String, videoID: String, channelID: String) -> String {
        var message = Protobuf()
        message.varint(1, UInt64(action.rawValue))
        message.varint(2, 2)
        message.string(3, commentID)
        message.string(5, videoID)
        message.varint(6, 0)
        if action != .delete { message.varint(7, undo ? 1 : 0) }
        message.varint(21, 12)
        message.string(23, channelID)
        message.varint(30, 0)
        message.varint(47, 1)
        message.varint(54, 0)
        if action == .like { message.varint(56, 2) }
        message.varint(57, 0)
        return message.base64
    }

    package static func updateComment(commentID: String, videoID: String) -> String {
        var message = Protobuf()
        message.string(1, commentID)
        message.string(4, videoID)
        message.message(5) { $0.varint(1, 0) }
        message.varint(8, 12)
        message.string(18, "")
        return message.base64
    }
}

/// Just enough of protobuf's wire format to write the site's params: varints, strings and nested messages.
struct Protobuf {
    private(set) var bytes: [UInt8] = []

    mutating func varint(_ field: Int, _ value: UInt64) {
        write(UInt64(field << 3))
        write(value)
    }

    mutating func string(_ field: Int, _ value: String) {
        let data = Array(value.utf8)
        write(UInt64(field << 3 | 2))
        write(UInt64(data.count))
        bytes += data
    }

    mutating func message(_ field: Int, _ build: (inout Protobuf) -> Void) {
        var inner = Protobuf()
        build(&inner)
        write(UInt64(field << 3 | 2))
        write(UInt64(inner.bytes.count))
        bytes += inner.bytes
    }

    /// URL-safe base64 with its padding, as the site writes it.
    var base64: String {
        Data(bytes).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
    }

    private mutating func write(_ value: UInt64) {
        var value = value
        repeat {
            var byte = UInt8(value & 0x7f)
            value >>= 7
            if value != 0 { byte |= 0x80 }
            bytes.append(byte)
        } while value != 0
    }
}

/// The viewer's vote on a comment.
package enum WebCommentVote: String, Sendable, Equatable, Codable {
    case like, dislike, none
}

/// One of the account's playlists a video can be saved to.
package struct WebAccountPlaylist: Sendable, Equatable, Identifiable {
    package let id: String
    package let title: String
    package let isPrivate: Bool

    package init(id: String, title: String, isPrivate: Bool) {
        self.id = id
        self.title = title
        self.isPrivate = isPrivate
    }
}

/// The signed-in account as its comments show it: its channel, its handle and its picture.
package struct WebAccountIdentity: Sendable, Equatable {
    package let channelID: String
    package let handle: String
    package let avatar: String?

    package init(channelID: String, handle: String, avatar: String?) {
        self.channelID = channelID
        self.handle = handle
        self.avatar = avatar
    }

    /// Reads the account menu's header.
    package init(accountMenu data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw YouTubeError.unreadable }
        var header: [String: Any]?
        func walk(_ value: Any) {
            guard header == nil else { return }
            if let dictionary = value as? [String: Any] {
                if let found = dictionary["activeAccountHeaderRenderer"] as? [String: Any] { header = found; return }
                dictionary.values.forEach(walk)
            } else if let array = value as? [Any] {
                array.forEach(walk)
            }
        }
        walk(root)
        guard let header else { throw YouTubeError.signedOut }
        let text = String(decoding: data, as: UTF8.self)
        guard let range = text.range(of: #""browseId":"UC[A-Za-z0-9_-]{22}""#, options: .regularExpression) else { throw YouTubeError.unreadable }
        channelID = String(text[range].dropFirst(#""browseId":""#.count).dropLast())
        let handle = (header["channelHandle"] as? [String: Any])?["simpleText"] as? String
        let name = (header["accountName"] as? [String: Any])?["simpleText"] as? String
        self.handle = handle ?? name ?? ""
        avatar = ((header["accountPhoto"] as? [String: Any])?["thumbnails"] as? [[String: Any]])?.last?["url"] as? String
    }
}

/// What the watch page says of the signed-in account and one video: its rating and whether it follows the channel.
package struct YouTubeWatchState: Sendable, Equatable {
    package var rating: WebRating
    package var subscribed: Bool?

    package init(rating: WebRating, subscribed: Bool?) {
        self.rating = rating
        self.subscribed = subscribed
    }

    package init(next data: Data) throws {
        rating = try YouTubeRatings.rating(in: data)
        let text = String(decoding: data, as: UTF8.self)
        if let range = text.range(of: #""subscriptionStateEntity":\{"key":"[^"]*","subscribed":(true|false)"#, options: .regularExpression) {
            subscribed = text[range].hasSuffix("true")
        } else {
            subscribed = nil
        }
    }
}

/// The comments page's account state: the viewer's votes on the comments it lists, which of them the viewer wrote, and
/// how the site sorts them.
package struct YouTubeCommentStates: Sendable, Equatable {
    package var votes: [String: WebCommentVote]
    package var own: Set<String>

    package init(votes: [String: WebCommentVote] = [:], own: Set<String> = []) {
        self.votes = votes
        self.own = own
    }

    /// Reads the entity mutations of a comments page: each comment's toolbar state, keyed to it through its comment entity.
    package init(page data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw YouTubeError.unreadable }
        let mutations = ((root["frameworkUpdates"] as? [String: Any])?["entityBatchUpdate"] as? [String: Any])?["mutations"] as? [[String: Any]] ?? []
        var states: [String: WebCommentVote] = [:]
        var toolbarOf: [String: String] = [:]
        var own: Set<String> = []
        for mutation in mutations {
            guard let payload = mutation["payload"] as? [String: Any] else { continue }
            if let entity = payload["commentEntityPayload"] as? [String: Any],
               let properties = entity["properties"] as? [String: Any], let id = properties["commentId"] as? String {
                if let key = properties["toolbarStateKey"] as? String { toolbarOf[key] = id }
                if (entity["author"] as? [String: Any])?["isCurrentUser"] as? Bool == true { own.insert(id) }
            }
            if let state = payload["engagementToolbarStateEntityPayload"] as? [String: Any], let key = state["key"] as? String {
                switch state["likeState"] as? String {
                case "TOOLBAR_LIKE_STATE_LIKED": states[key] = .like
                case "TOOLBAR_LIKE_STATE_DISLIKED": states[key] = .dislike
                default: states[key] = WebCommentVote.none
                }
            }
        }
        var votes: [String: WebCommentVote] = [:]
        for (key, vote) in states { if let id = toolbarOf[key] { votes[id] = vote } }
        self.votes = votes
        self.own = own
    }

    /// The comments section's continuation in a `next` answer.
    package static func continuation(inNext data: Data) -> String? {
        let text = String(decoding: data, as: UTF8.self)
        guard let section = text.range(of: #""sectionIdentifier":"comment-item-section""#) ?? text.range(of: "comment-item-section") else { return nil }
        let before = String(text[..<section.lowerBound])
        guard let regex = try? NSRegularExpression(pattern: #""continuationCommand":\{"token":"([^"]+)""#),
              let last = regex.matches(in: before, range: NSRange(before.startIndex..., in: before)).last,
              let range = Range(last.range(at: 1), in: before) else { return nil }
        return String(before[range])
    }
}

/// The signed-in account's actions on YouTube that the watch room offers: comments and their votes, the subscription
/// to the channel, and the playlists a video is saved to. Each is the call the site's own button makes.
package struct YouTubeAccount: Sendable {
    private let client: YouTubeClient

    package init(cookies: YouTubeCookies) {
        client = YouTubeClient(cookies: cookies)
    }

    package func identity() async throws -> WebAccountIdentity {
        try WebAccountIdentity(accountMenu: try await client.call("account/account_menu"))
    }

    package func watchState(of videoID: String) async throws -> YouTubeWatchState {
        try YouTubeWatchState(next: try await client.call("next", ["videoId": videoID]))
    }

    /// The viewer's votes and own comments among the first page of the video's comments, as the site sorts them.
    package func commentStates(of videoID: String) async throws -> YouTubeCommentStates {
        let watch = try await client.call("next", ["videoId": videoID])
        guard let token = YouTubeCommentStates.continuation(inNext: watch) else { return YouTubeCommentStates() }
        return try YouTubeCommentStates(page: try await client.call("next", ["continuation": token]))
    }

    /// Posts a comment on the video and gives back the new comment's id when the site says it.
    package func comment(on videoID: String, text: String) async throws -> String? {
        let data = try await client.call("comment/create_comment", ["createCommentParams": YouTubeParams.createComment(videoID: videoID),
                                                                     "commentText": text])
        return try Self.createdCommentID(in: data)
    }

    package func reply(to commentID: String, on videoID: String, text: String) async throws -> String? {
        let data = try await client.call("comment/create_comment_reply", ["createReplyParams": YouTubeParams.createReply(videoID: videoID, commentID: commentID),
                                                                           "commentText": text])
        return try Self.createdCommentID(in: data)
    }

    package func edit(_ commentID: String, on videoID: String, text: String) async throws {
        let data = try await client.call("comment/update_comment", ["updateCommentParams": YouTubeParams.updateComment(commentID: commentID, videoID: videoID),
                                                                     "commentText": text])
        try Self.requireSuccess(data)
    }

    /// Moves the viewer's vote on a comment from `old` to `new`.
    package func vote(_ new: WebCommentVote, from old: WebCommentVote, on commentID: String, videoID: String, channelID: String) async throws {
        var actions: [String] = []
        if old != .none, old != new {
            actions.append(YouTubeParams.commentAction(old == .like ? .like : .dislike, undo: true, commentID: commentID, videoID: videoID, channelID: channelID))
        }
        if new != .none, new != old {
            actions.append(YouTubeParams.commentAction(new == .like ? .like : .dislike, commentID: commentID, videoID: videoID, channelID: channelID))
        }
        for action in actions {
            try Self.requireSuccess(try await client.call("comment/perform_comment_action", ["actions": [action]]))
        }
    }

    package func delete(_ commentID: String, on videoID: String, channelID: String) async throws {
        let action = YouTubeParams.commentAction(.delete, commentID: commentID, videoID: videoID, channelID: channelID)
        try Self.requireSuccess(try await client.call("comment/perform_comment_action", ["actions": [action]]))
    }

    package func rate(_ videoID: String, _ rating: WebRating) async throws {
        let data = try await client.call(rating.endpoint, ["target": ["videoId": videoID]])
        if Self.isSignedOut(data) { throw YouTubeError.signedOut }
    }

    package func setSubscribed(_ subscribed: Bool, to channelID: String) async throws {
        let data = try await client.call(subscribed ? "subscription/subscribe" : "subscription/unsubscribe",
                                         ["channelIds": [channelID], "params": subscribed ? "EgIIAxgA" : "CgIIAxgA"])
        if Self.isSignedOut(data) { throw YouTubeError.signedOut }
    }

    package func playlists(for videoID: String) async throws -> [WebAccountPlaylist] {
        try Self.playlists(in: try await client.call("playlist/get_add_to_playlist", ["videoIds": [videoID]]))
    }

    package func setSaved(_ saved: Bool, videoID: String, in playlistID: String) async throws {
        let action: [String: Any] = saved ? ["addedVideoId": videoID, "action": "ACTION_ADD_VIDEO"]
                                          : ["removedVideoId": videoID, "action": "ACTION_REMOVE_VIDEO_BY_VIDEO_ID"]
        try Self.requireSuccess(try await client.call("browse/edit_playlist", ["playlistId": playlistID, "actions": [action]]))
    }

    // MARK: Reading answers

    package static func playlists(in data: Data) throws -> [WebAccountPlaylist] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw YouTubeError.unreadable }
        if isSignedOut(data) { throw YouTubeError.signedOut }
        var found: [WebAccountPlaylist] = []
        func walk(_ value: Any) {
            if let dictionary = value as? [String: Any] {
                if let option = dictionary["playlistAddToOptionRenderer"] as? [String: Any], let id = option["playlistId"] as? String {
                    let title = (option["title"] as? [String: Any]).flatMap { $0["simpleText"] as? String } ?? id
                    found.append(WebAccountPlaylist(id: id, title: title, isPrivate: option["privacy"] as? String == "PRIVATE"))
                    return
                }
                dictionary.values.forEach(walk)
            } else if let array = value as? [Any] {
                array.forEach(walk)
            }
        }
        walk(root)
        return found
    }

    /// The id the site gave a comment it just took, from the entity of the comment it sends back.
    package static func createdCommentID(in data: Data) throws -> String? {
        if isSignedOut(data) { throw YouTubeError.signedOut }
        let text = String(decoding: data, as: UTF8.self)
        if text.contains(#""status":"STATUS_FAILED""#) { throw YouTubeError.unavailable }
        guard let range = text.range(of: #""commentId":"([A-Za-z0-9_.-]+)""#, options: .regularExpression) else { return nil }
        return String(text[range].dropFirst(#""commentId":""#.count).dropLast())
    }

    static func requireSuccess(_ data: Data) throws {
        if isSignedOut(data) { throw YouTubeError.signedOut }
        let text = String(decoding: data, as: UTF8.self)
        if text.contains(#""status":"STATUS_FAILED""#) { throw YouTubeError.unavailable }
    }

    static func isSignedOut(_ data: Data) -> Bool {
        String(decoding: data, as: UTF8.self).contains(#""loggedOut":true"#)
    }
}
