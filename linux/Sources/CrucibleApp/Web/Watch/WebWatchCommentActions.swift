import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// What the signed-in account does in a video's comments: its votes on them, the comments and replies it writes, edits
/// and deletes. yt-dlp reads the comments; this keeps the account's side of them, shows every change at once, sends it
/// as the site's own buttons do, and puts it back when the site refuses.
@MainActor
final class WebWatchCommentActions {
    private(set) var videoID: String?
    private(set) var me: WebAccountIdentity?
    private(set) var isSignedOut = false

    var onChange: (() -> Void)?
    var onMessage: ((String) -> Void)?

    private var uploaderID: String?
    private var votes: [String: WebCommentVote] = [:]
    /// The votes the counts yt-dlp read already include.
    private var readVotes: [String: WebCommentVote] = [:]
    private var own: Set<String> = []
    private var posted: [WebComment] = []
    private var postedReplies: [String: [WebComment]] = [:]
    private var edited: [String: String] = [:]
    private var deleted: Set<String> = []
    private var loadTask: Task<Void, Never>?

    isolated deinit {
        loadTask?.cancel()
    }

    /// Follows the video playing; a new one forgets the last one's changes and reads the account's state anew.
    func show(_ entry: WebEntry, uploaderID: String?) {
        let id = WebLink.youTubeVideoID(in: entry.url)
        self.uploaderID = uploaderID ?? self.uploaderID
        guard id != videoID else { return }
        loadTask?.cancel()
        videoID = id
        self.uploaderID = uploaderID
        votes = [:]
        readVotes = [:]
        own = []
        posted = []
        postedReplies = [:]
        edited = [:]
        deleted = []
        isSignedOut = false
        guard let id else { return }
        loadTask = Task { [weak self] in
            async let identity = try? WebService.shared.accountIdentity()
            let states: Result<YouTubeCommentStates, any Error>
            do {
                states = .success(try await WebService.shared.account { try await $0.commentStates(of: id) })
            } catch {
                states = .failure(error)
            }
            let me = await identity
            guard let self, !Task.isCancelled, self.videoID == id else { return }
            self.me = me ?? self.me
            switch states {
            case .success(let read):
                self.readVotes = read.votes
                self.votes = read.votes.merging(self.votes) { _, pressed in pressed }
                self.own.formUnion(read.own)
            case .failure(let error):
                self.isSignedOut = WebWatchRating.meansSignedOut(error)
            }
            self.onChange?()
        }
    }

    var canAct: Bool { videoID != nil }

    func vote(on comment: WebComment) -> WebCommentVote { votes[comment.id] ?? .none }

    /// The comment's likes as yt-dlp read them, moved by the viewer's vote since.
    func likes(of comment: WebComment) -> Int? {
        let read = readVotes[comment.id] ?? .none
        let now = vote(on: comment)
        let delta = (now == .like ? 1 : 0) - (read == .like ? 1 : 0)
        guard let count = comment.likeCount else { return delta > 0 ? delta : nil }
        return max(count + delta, 0)
    }

    func isOwn(_ comment: WebComment) -> Bool {
        own.contains(comment.id) || (me != nil && comment.authorID == me?.channelID)
    }

    func text(of comment: WebComment) -> String { edited[comment.id] ?? comment.text }

    /// The threads yt-dlp read with the viewer's own changes on them: what they posted first, edits in place, deletions
    /// gone, and replies they wrote under their parents.
    func threads(from read: [WebCommentThread]) -> [WebCommentThread] {
        let readIDs = Set(read.map(\.id))
        let fresh = posted.filter { !readIDs.contains($0.id) && !deleted.contains($0.id) }.map { WebCommentThread(comment: $0, replies: postedReplies[$0.id] ?? []) }
        let kept = read.filter { !deleted.contains($0.id) }.map { thread in
            let replyIDs = Set(thread.replies.map(\.id))
            let added = (postedReplies[thread.id] ?? []).filter { !replyIDs.contains($0.id) }
            return WebCommentThread(comment: thread.comment, replies: (thread.replies + added).filter { !deleted.contains($0.id) })
        }
        return fresh + kept
    }

    // MARK: Acting

    /// Likes or dislikes a comment, or takes the vote back when it is pressed again.
    func press(_ pressed: WebCommentVote, on comment: WebComment) {
        guard let videoID, let channelID = uploaderID else { return }
        guard !isSignedOut else {
            onMessage?(WebWatchCopy.signInToComment)
            return
        }
        let old = vote(on: comment)
        let new: WebCommentVote = old == pressed ? .none : pressed
        votes[comment.id] = new
        onChange?()
        let id = comment.id
        Task { [weak self] in
            do {
                try await WebService.shared.account { try await $0.vote(new, from: old, on: id, videoID: videoID, channelID: channelID) }
            } catch {
                guard let self, self.videoID == videoID else { return }
                MidgarLog.notice("Voting on comment \(id) failed: \(error)", category: .networking)
                self.votes[id] = old
                self.fail(error)
            }
        }
    }

    /// Posts a comment on the video, or a reply under `parent`; `done` hears whether the site took it.
    func post(_ text: String, replyingTo parent: WebComment? = nil, done: @escaping (Bool) -> Void) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let videoID, !trimmed.isEmpty else { return done(false) }
        guard !isSignedOut else {
            onMessage?(WebWatchCopy.signInToComment)
            return done(false)
        }
        let parentID = parent.map { $0.parentID ?? $0.id }
        Task { [weak self] in
            do {
                let id = try await WebService.shared.account { account in
                    if let parentID { return try await account.reply(to: parentID, on: videoID, text: trimmed) }
                    return try await account.comment(on: videoID, text: trimmed)
                }
                let me = try? await WebService.shared.accountIdentity()
                guard let self, self.videoID == videoID else { return }
                let comment = WebComment(id: id ?? "local-\(UUID().uuidString)", parentID: parentID, author: me?.handle ?? "",
                                         authorID: me?.channelID, authorThumbnail: me?.avatar, text: trimmed, published: Date())
                if let parentID {
                    self.postedReplies[parentID, default: []].append(comment)
                } else {
                    self.posted.insert(comment, at: 0)
                }
                if id != nil { self.own.insert(comment.id) }
                self.onMessage?(parentID == nil ? WebWatchCopy.commentPosted : WebWatchCopy.replyPosted)
                self.onChange?()
                done(true)
            } catch {
                MidgarLog.notice("Posting a comment on \(videoID) failed: \(error)", category: .networking)
                self?.fail(error)
                done(false)
            }
        }
    }

    func edit(_ comment: WebComment, to text: String, done: @escaping (Bool) -> Void) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let videoID, !trimmed.isEmpty else { return done(false) }
        let id = comment.id
        Task { [weak self] in
            do {
                try await WebService.shared.account { try await $0.edit(id, on: videoID, text: trimmed) }
                guard let self, self.videoID == videoID else { return }
                self.edited[id] = trimmed
                self.onChange?()
                done(true)
            } catch {
                MidgarLog.notice("Editing comment \(id) failed: \(error)", category: .networking)
                self?.fail(error)
                done(false)
            }
        }
    }

    func delete(_ comment: WebComment) {
        guard let videoID, let channelID = uploaderID else { return }
        let id = comment.id
        deleted.insert(id)
        onChange?()
        Task { [weak self] in
            do {
                try await WebService.shared.account { try await $0.delete(id, on: videoID, channelID: channelID) }
                self?.onMessage?(WebWatchCopy.commentDeleted)
            } catch {
                guard let self, self.videoID == videoID else { return }
                MidgarLog.notice("Deleting comment \(id) failed: \(error)", category: .networking)
                self.deleted.remove(id)
                self.fail(error)
            }
        }
    }

    private func fail(_ error: any Error) {
        if WebWatchRating.meansSignedOut(error) { isSignedOut = true }
        onChange?()
        onMessage?(isSignedOut ? WebWatchCopy.signInToComment : WebWatchCopy.accountActionFailed)
    }
}
