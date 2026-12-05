import Foundation
import Testing
@testable import CrucibleWeb

@Suite struct YouTubeParamsTests {
    let video = "dQw4w9WgXcQ"
    let comment = "Uggime2D3LTiF3gCoAEC"
    let channel = "UCuAXFkgsw1L7xaCfnd5JJOw"

    @Test func aLikeMatchesTheSiteButtonsBytes() {
        #expect(YouTubeParams.commentAction(.like, commentID: comment, videoID: video, channelID: channel)
            == "CAUQAhoUVWdnaW1lMkQzTFRpRjNnQ29BRUMqC2RRdzR3OVdnWGNRMAA4AKgBDLoBGFVDdUFYRmtnc3cxTDd4YUNmbmQ1SkpPd_ABAPgCAbADAMADAsgDAA==")
    }

    @Test func aDeleteMatchesTheSiteButtonsBytes() {
        #expect(YouTubeParams.commentAction(.delete, commentID: comment, videoID: video, channelID: channel)
            == "CAYQAhoUVWdnaW1lMkQzTFRpRjNnQ29BRUMqC2RRdzR3OVdnWGNRMACoAQy6ARhVQ3VBWEZrZ3N3MUw3eGFDZm5kNUpKT3fwAQD4AgGwAwDIAwA=")
    }

    @Test func undoingALikeOnlyFlipsTheUndoField() {
        let like = Data(base64Encoded: base64(YouTubeParams.commentAction(.like, commentID: comment, videoID: video, channelID: channel)))!
        let undo = Data(base64Encoded: base64(YouTubeParams.commentAction(.like, undo: true, commentID: comment, videoID: video, channelID: channel)))!
        #expect(like.count == undo.count)
        #expect(zip(like, undo).filter { $0 != $1 }.count == 1)
    }

    @Test func commentReplyAndEditMatchTheSitesBytes() {
        #expect(YouTubeParams.createComment(videoID: video) == "EgtkUXc0dzlXZ1hjUSoCCABQB-gCAagDAA==")
        #expect(YouTubeParams.createReply(videoID: video, commentID: comment) == "EgtkUXc0dzlXZ1hjUSIUVWdnaW1lMkQzTFRpRjNnQ29BRUMqAggAUAfYAQDoAQDaAgDoAgGoAwA=")
        #expect(YouTubeParams.updateComment(commentID: comment, videoID: video) == "ChRVZ2dpbWUyRDNMVGlGM2dDb0FFQyILZFF3NHc5V2dYY1EqAggAQAySAQA=")
    }

    private func base64(_ urlSafe: String) -> String {
        urlSafe.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    }
}

@Suite struct YouTubeAccountReadingTests {
    private func data(_ json: String) -> Data { Data(json.utf8) }

    @Test func theWatchStateReadsTheRatingAndTheSubscription() throws {
        let state = try YouTubeWatchState(next: data(#"""
        {"contents":{"likeStatus":"LIKE"},"frameworkUpdates":{"entityBatchUpdate":{"mutations":[{"payload":{"subscriptionStateEntity":{"key":"Eg0K","subscribed":true}}}]}}}
        """#))
        #expect(state.rating == .like)
        #expect(state.subscribed == true)
        let unknown = try YouTubeWatchState(next: data(#"{"contents":{"likeStatus":"INDIFFERENT"}}"#))
        #expect(unknown.rating == WebRating.none)
        #expect(unknown.subscribed == nil)
    }

    @Test func commentStatesKeyEachVoteToItsCommentThroughTheToolbarKey() throws {
        let states = try YouTubeCommentStates(page: data(#"""
        {"frameworkUpdates":{"entityBatchUpdate":{"mutations":[
          {"payload":{"commentEntityPayload":{"properties":{"commentId":"A","toolbarStateKey":"ka"},"author":{"isCurrentUser":true}}}},
          {"payload":{"commentEntityPayload":{"properties":{"commentId":"B","toolbarStateKey":"kb"},"author":{"isCurrentUser":false}}}},
          {"payload":{"commentEntityPayload":{"properties":{"commentId":"C","toolbarStateKey":"kc"}}}},
          {"payload":{"engagementToolbarStateEntityPayload":{"key":"ka","likeState":"TOOLBAR_LIKE_STATE_LIKED"}}},
          {"payload":{"engagementToolbarStateEntityPayload":{"key":"kb","likeState":"TOOLBAR_LIKE_STATE_DISLIKED"}}},
          {"payload":{"engagementToolbarStateEntityPayload":{"key":"kc","likeState":"TOOLBAR_LIKE_STATE_INDIFFERENT"}}},
          {"payload":{"engagementToolbarStateEntityPayload":{"key":"orphan","likeState":"TOOLBAR_LIKE_STATE_LIKED"}}}
        ]}}}
        """#))
        #expect(states.votes == ["A": .like, "B": .dislike, "C": WebCommentVote.none])
        #expect(states.own == ["A"])
    }

    @Test func theCommentsContinuationIsTheLastOneBeforeTheCommentSection() {
        let next = data(#"""
        {"a":{"continuationCommand":{"token":"first"}},"b":{"continuationCommand":{"token":"comments"}},"sectionIdentifier":"comment-item-section","c":{"continuationCommand":{"token":"after"}}}
        """#)
        #expect(YouTubeCommentStates.continuation(inNext: next) == "comments")
        #expect(YouTubeCommentStates.continuation(inNext: data(#"{"continuationCommand":{"token":"x"}}"#)) == nil)
    }

    @Test func theAccountMenuGivesTheChannelHandleAndPicture() throws {
        let identity = try WebAccountIdentity(accountMenu: data(#"""
        {"actions":[{"openPopupAction":{"popup":{"multiPageMenuRenderer":{"header":{"activeAccountHeaderRenderer":{
          "accountName":{"simpleText":"Someone"},"channelHandle":{"simpleText":"@someone"},
          "accountPhoto":{"thumbnails":[{"url":"small"},{"url":"large"}]}}},
          "sections":[{"navigationEndpoint":{"browseEndpoint":{"browseId":"UCvZvrPO8JFECASJ9qffhMDg"}}}]}}}}]}
        """#))
        #expect(identity == WebAccountIdentity(channelID: "UCvZvrPO8JFECASJ9qffhMDg", handle: "@someone", avatar: "large"))
        #expect(throws: (any Error).self) { try WebAccountIdentity(accountMenu: data(#"{"responseContext":{}}"#)) }
    }

    @Test func playlistsListEveryOptionWithItsPrivacy() throws {
        let playlists = try YouTubeAccount.playlists(in: data(#"""
        {"contents":[{"addToPlaylistRenderer":{"playlists":[
          {"playlistAddToOptionRenderer":{"playlistId":"WL","title":{"simpleText":"Watch later"},"privacy":"PRIVATE"}},
          {"playlistAddToOptionRenderer":{"playlistId":"PL1","title":{"simpleText":"Live"},"privacy":"PUBLIC"}}
        ]}}]}
        """#))
        #expect(playlists == [WebAccountPlaylist(id: "WL", title: "Watch later", isPrivate: true),
                              WebAccountPlaylist(id: "PL1", title: "Live", isPrivate: false)])
        #expect(throws: (any Error).self) { try YouTubeAccount.playlists(in: data(#"{"responseContext":{"mainAppWebResponseContext":{"loggedOut":true}}}"#)) }
    }

    @Test func aCreatedCommentNamesItsIDAndAFailureThrows() throws {
        #expect(try YouTubeAccount.createdCommentID(in: data(#"{"actions":[{"commentEntityPayload":{"properties":{"commentId":"Ugx_new-1.2"}}}]}"#)) == "Ugx_new-1.2")
        #expect(throws: (any Error).self) { try YouTubeAccount.createdCommentID(in: data(#"{"actionResult":{"status":"STATUS_FAILED"}}"#)) }
    }
}

@Suite struct WebQueueTests {
    private func entry(_ id: String) -> WebEntry {
        WebEntry(id: id, url: "https://www.youtube.com/watch?v=\(id)", title: id)
    }

    private func ids(_ queue: WebQueue) -> [String] { queue.entries.map(\.id) }

    @Test func eachVideoIsQueuedOnceAndAddingAgainMovesIt() {
        var queue = WebQueue(entries: [entry("a"), entry("b"), entry("a")])
        #expect(ids(queue) == ["b", "a"])
        queue.append(entry("b"))
        #expect(ids(queue) == ["a", "b"])
        queue.playNext(entry("c"))
        #expect(ids(queue) == ["c", "a", "b"])
        queue.playNext([entry("x"), entry("b")])
        #expect(ids(queue) == ["x", "b", "c", "a"])
    }

    @Test func movingStopsAtEitherEnd() {
        var queue = WebQueue(entries: ["a", "b", "c"].map(entry))
        queue.move("a", by: -1)
        #expect(ids(queue) == ["a", "b", "c"])
        queue.move("a", by: 1)
        #expect(ids(queue) == ["b", "a", "c"])
        queue.move("b", by: 10)
        #expect(ids(queue) == ["a", "c", "b"])
        queue.move("missing", by: 1)
        #expect(ids(queue) == ["a", "c", "b"])
    }

    @Test func playingTakesVideosOffTheQueue() throws {
        var queue = WebQueue(entries: ["a", "b", "c"].map(entry))
        #expect(queue.popFirst()?.id == "a")
        #expect(queue.take("c")?.id == "c")
        #expect(queue.take("c") == nil)
        #expect(ids(queue) == ["b"])
        queue.replace(with: [entry("d"), entry("d"), entry("e")])
        #expect(ids(queue) == ["d", "e"])
        queue.remove("d")
        queue.removeAll()
        #expect(queue.isEmpty)
        #expect(queue.popFirst() == nil)
    }

    @Test func theQueueSurvivesEncoding() throws {
        let queue = WebQueue(entries: ["a", "b"].map(entry))
        let decoded = try JSONDecoder().decode(WebQueue.self, from: JSONEncoder().encode(queue))
        #expect(decoded == queue)
    }
}
