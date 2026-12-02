import Foundation

/// A comment on a video with the replies to it, as the watch room's comments panel reads them: the video's own comments
/// in the order the site gives them, each with the replies it holds, pinned and by-uploader marks kept.
package struct WebCommentThread: Sendable, Equatable, Identifiable {
    package let comment: WebComment
    package let replies: [WebComment]

    package var id: String { comment.id }

    package init(comment: WebComment, replies: [WebComment]) {
        self.comment = comment
        self.replies = replies
    }

    /// The comments on the video itself, each with up to `replyLimit` of its answers, capped at `limit` comments. A reply
    /// whose parent the site did not list is left out rather than shown as a comment on the video.
    package static func threads(_ comments: [WebComment], limit: Int = 40, replyLimit: Int = 8) -> [WebCommentThread] {
        var replies: [String: [WebComment]] = [:]
        var tops: [WebComment] = []
        for comment in comments {
            if let parent = comment.parentID {
                replies[parent, default: []].append(comment)
            } else {
                tops.append(comment)
            }
        }
        return tops.prefix(max(limit, 0)).map { comment in
            WebCommentThread(comment: comment, replies: Array((replies[comment.id] ?? []).prefix(max(replyLimit, 0))))
        }
    }
}

/// A moment a comment names, as a viewer writes it in a comment ("1:23", "1:02:03"), which the watch room turns into a
/// jump to that place in the video.
package struct WebCommentStamp: Sendable, Equatable, Hashable {
    /// What the comment wrote, which is also what its button says.
    package let text: String
    package let seconds: Double

    package init(text: String, seconds: Double) {
        self.text = text
        self.seconds = seconds
    }

    /// Every moment a comment names, in the order it names them and once each: a number that reads as a time and falls
    /// inside the video, never a fraction of a date or an address.
    package static func stamps(in text: String, duration: Double? = nil) -> [WebCommentStamp] {
        var found: [WebCommentStamp] = []
        var seen: Set<Double> = []
        var token = ""
        func flush() {
            defer { token = "" }
            guard let stamp = stamp(from: token) else { return }
            if let duration, duration > 0, stamp.seconds > duration + 2 { return }
            guard seen.insert(stamp.seconds).inserted else { return }
            found.append(stamp)
        }
        for character in text {
            if character.isNumber || character == ":" {
                token.append(character)
            } else if !token.isEmpty {
                flush()
            }
        }
        if !token.isEmpty { flush() }
        return found
    }

    private static func stamp(from token: String) -> WebCommentStamp? {
        let fields = token.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(fields.count), let secondsField = fields.last, secondsField.count == 2,
              fields.allSatisfy({ (1...2).contains($0.count) && $0.allSatisfy(\.isNumber) }) else { return nil }
        var seconds: Double = 0
        for field in fields {
            guard let value = Double(field) else { return nil }
            seconds = seconds * 60 + value
        }
        guard seconds > 0 else { return nil }
        return WebCommentStamp(text: token, seconds: seconds)
    }
}
