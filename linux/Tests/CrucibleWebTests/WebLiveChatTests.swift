import Foundation
import Testing
@testable import CrucibleWeb

@Suite struct WebLiveChatTests {
    private static let now = Date(timeIntervalSince1970: 1_700_000_100)

    @Test func readsThePageAndItsFirstMessages() throws {
        let page = try YouTubeLiveChat.page(inHTML: Fixture.data("live-chat-page", "html"))
        #expect(page.isAvailable)
        #expect(page.apiKey == "EXAMPLE_API_KEY")
        #expect(page.clientVersion == "2.20261203.03.00")
        #expect(page.continuation == "PAGE_CONTINUATION_EXAMPLE")
        #expect(page.timeout == 5)
        #expect(page.messages.count == 3)
        #expect(page.messages.map(\.kind) == [.message, .superchat, .membership])

        let chat = page.messages[0]
        #expect(chat.text == "A brace } and a quote \" inside")
        #expect(chat.author == "@example_viewer")
        #expect(chat.authorID == "UCexampleViewerChannel00001")
        #expect(chat.avatar == "https://example.com/avatar/example-88.jpg")
        #expect(chat.published == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(chat.isOwner)
        #expect(chat.isVerified)
        #expect(!chat.isModerator)
        #expect(!chat.isMember)
        #expect(chat.amount == nil)
        #expect(chat.accent == nil)

        let paid = page.messages[1]
        #expect(paid.text == "Thanks for the stream!")
        #expect(paid.amount == "$5.00")
        #expect(paid.accent == 4_294_901_760)
        #expect(paid.isModerator)
        #expect(!paid.isOwner)

        let membership = page.messages[2]
        #expect(membership.text == "Welcome to the members")
        #expect(membership.isMember)
        #expect(membership.kind == .membership)
    }

    @Test func treatsAChatOffPageAsUnavailable() throws {
        let page = try YouTubeLiveChat.page(inHTML: Fixture.data("live-chat-off", "html"))
        #expect(!page.isAvailable)
        #expect(page.apiKey.isEmpty)
        #expect(page.clientVersion.isEmpty)
        #expect(page.continuation == nil)
        #expect(page.timeout == 3)
        #expect(page.messages.isEmpty)
    }

    @Test func findsTheInitialDataWithSpacedBrackets() throws {
        let html = String(decoding: try Fixture.data("live-chat-page", "html"), as: UTF8.self)
        let spaced = html.replacingOccurrences(of: "window[\"ytInitialData\"] =", with: "window [ \"ytInitialData\" ]\n  =")
        #expect(spaced != html)
        let page = try YouTubeLiveChat.page(inHTML: Data(spaced.utf8))
        #expect(page.continuation == "PAGE_CONTINUATION_EXAMPLE")
        #expect(page.messages.count == 3)
    }

    @Test func rejectsAPageWithoutInitialData() {
        #expect(throws: WebLiveChatError.unreadable) {
            try YouTubeLiveChat.page(inHTML: Data("<html><body>Nothing here.</body></html>".utf8))
        }
        let broken = "<script>window[\"ytInitialData\"] = {\"contents\": </script>"
        #expect(throws: WebLiveChatError.unreadable) {
            try YouTubeLiveChat.page(inHTML: Data(broken.utf8))
        }
    }

    @Test func rejectsAChatPageWithoutItsKeys() {
        let html = "<script>window[\"ytInitialData\"] = {\"contents\":{\"liveChatRenderer\":{}}};</script>"
        #expect(throws: WebLiveChatError.unreadable) {
            try YouTubeLiveChat.page(inHTML: Data(html.utf8))
        }
    }

    @Test func readsABatchOfEveryKind() throws {
        let batch = try YouTubeLiveChat.batch(inJSON: Fixture.data("live-chat-batch"), now: Self.now)
        #expect(batch.messages.map(\.kind) == [.message, .superchat, .membership, .system, .message])
        #expect(batch.messages.map(\.id) == ["TEXT_MESSAGE_EXAMPLE", "PAID_MESSAGE_EXAMPLE", "MEMBERSHIP_MESSAGE_EXAMPLE",
                                             "SYSTEM_MESSAGE_EXAMPLE", "REPLACEMENT_MESSAGE_EXAMPLE"])
        #expect(batch.removed == ["REMOVED_MESSAGE_EXAMPLE", "REPLACED_MESSAGE_EXAMPLE"])
        #expect(batch.continuation == "BATCH_CONTINUATION_EXAMPLE")
        #expect(batch.timeout == 7.5)
        #expect(!batch.isEnded)

        let chat = batch.messages[0]
        #expect(chat.text == "Hello 😀 world")
        #expect(chat.author == "@example_viewer")
        #expect(chat.authorID == "UCexampleViewerChannel00001")
        #expect(chat.avatar == "https://example.com/avatar/example-88.jpg")
        #expect(chat.published == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(chat.isOwner)
        #expect(chat.isVerified)
        #expect(!chat.isModerator)
        #expect(!chat.isMember)

        let paid = batch.messages[1]
        #expect(paid.text == "Super chat thanks!")
        #expect(paid.author == "@paid_viewer")
        #expect(paid.amount == "$5.00")
        #expect(paid.accent == 4_294_901_760)
        #expect(paid.isModerator)
        #expect(!paid.isOwner)
        #expect(paid.published == Date(timeIntervalSince1970: 1_700_000_001))

        let membership = batch.messages[2]
        #expect(membership.text == "Welcome to the members")
        #expect(membership.isMember)
        #expect(membership.published == Date(timeIntervalSince1970: 1_700_000_002))

        let system = batch.messages[3]
        #expect(system.text == "Subscribers-only chat is on.")
        #expect(system.author == nil)
        #expect(system.authorID == nil)
        #expect(system.avatar == nil)
        #expect(system.published == Date(timeIntervalSince1970: 1_700_000_003))

        let replacement = batch.messages[4]
        #expect(replacement.text == "edited message")
        #expect(replacement.author == "@edited_viewer")
        #expect(replacement.authorID == "UCexampleEditedChannel00004")
        #expect(replacement.published == Date(timeIntervalSince1970: 1_700_000_004))
        #expect(!replacement.isVerified)
    }

    @Test func readsTheEmojiIDWhenThereIsNoShortcut() throws {
        let runs: [[String: Any]] = [["emoji": ["emojiId": "😀"]], ["text": " done"]]
        let batch = try read([addText("EMOJI_MESSAGE", runs: runs)])
        #expect(batch.messages.first?.text == "😀 done")
    }

    @Test func drawsAStandardEmojiAsItselfAndAChannelsOwnAsItsShortcut() throws {
        let runs: [[String: Any]] = [
            ["emoji": ["emojiId": "😂", "shortcuts": [":face_with_tears_of_joy:", ":joy:"]]],
            ["text": " "],
            ["emoji": ["emojiId": "UCkszU2WH9gy1mb0dV-11UJg/CIW60IPp_dYCFcuqTgodEu4IlQ", "shortcuts": [":hand-pink-waving:"],
                       "isCustomEmoji": true]],
            ["text": " "],
            ["emoji": ["emojiId": "UCabc/xyz", "shortcuts": [":yt:"]]],
        ]
        let batch = try read([addText("EMOJI_MIX", runs: runs)])
        #expect(batch.messages.first?.text == "😂 :hand-pink-waving: :yt:")
    }

    @Test func readsAHexAccent() throws {
        let batch = try read([addPaid("PAID_MESSAGE", accent: "#FF8800")])
        #expect(batch.messages.first?.accent == 0xFF8800)
        #expect(batch.messages.first?.amount == "$1.00")
    }

    @Test func clampsTextToTwoThousandCharacters() throws {
        let batch = try read([addText("LONG_MESSAGE", String(repeating: "a", count: 2505))])
        let message = try #require(batch.messages.first)
        #expect(message.text.count == 2000)
        #expect(message.text == String(repeating: "a", count: 2000))
    }

    @Test func keepsTheFirstMessageOfADuplicatedID() throws {
        let batch = try read([addText("SAME_MESSAGE", "first"), addText("OTHER_MESSAGE", "second"),
                              addText("SAME_MESSAGE", "again")])
        #expect(batch.messages.map(\.id) == ["SAME_MESSAGE", "OTHER_MESSAGE"])
        #expect(batch.messages.map(\.text) == ["first", "second"])
    }

    @Test func dropsAMessageRemovedInTheSameBatch() throws {
        let batch = try read([addText("GONE_MESSAGE", "gone"),
                              ["removeChatItemAction": ["targetItemId": "GONE_MESSAGE"]]])
        #expect(batch.messages.isEmpty)
        #expect(batch.removed == ["GONE_MESSAGE"])
    }

    @Test func reportsTheEndOfTheChat() throws {
        let ended = try read([])
        #expect(ended.isEnded)
        #expect(ended.continuation == nil)
        #expect(ended.timeout == 3)
        #expect(ended.messages.isEmpty)

        let live = try read([], continuations: [continuation(["continuation": "NEXT_CONTINUATION"])])
        #expect(!live.isEnded)
        #expect(live.continuation == "NEXT_CONTINUATION")
    }

    @Test func treatsAContinuationWithoutATokenAsTheEnd() throws {
        let batch = try read([], continuations: [continuation(["timeoutMs": 5_000])])
        #expect(batch.isEnded)
        #expect(batch.continuation == nil)
    }

    @Test func clampsThePollTimeout() throws {
        let short = try read([], continuations: [continuation(["continuation": "NEXT", "timeoutMs": 100])])
        #expect(short.timeout == 1)
        let long = try read([], continuations: [continuation(["continuation": "NEXT", "timeoutMs": 60_000])])
        #expect(long.timeout == 10)
        let missing = try read([], continuations: [continuation(["continuation": "NEXT"])])
        #expect(missing.timeout == 3)
    }

    @Test func rejectsAnUnreadableBatch() {
        #expect(throws: WebLiveChatError.unreadable) {
            try YouTubeLiveChat.batch(inJSON: Data("{}".utf8))
        }
        #expect(throws: WebLiveChatError.unreadable) {
            try YouTubeLiveChat.batch(inJSON: Data("not json".utf8))
        }
        #expect(throws: WebLiveChatError.unreadable) {
            try YouTubeLiveChat.batch(inJSON: Data(#"{"continuationContents":{}}"#.utf8))
        }
    }

    @Test func endsAReadWithoutAContinuation() async throws {
        let page = WebLiveChatPage(apiKey: "", clientVersion: "", continuation: nil, messages: [], isAvailable: false, timeout: 4)
        let batch = try await YouTubeLiveChat(videoID: "EXAMPLEVIDEO").read(page)
        #expect(batch.isEnded)
        #expect(batch.messages.isEmpty)
        #expect(batch.timeout == 4)
    }

    private func read(_ actions: [[String: Any]], continuations: [[String: Any]]? = nil) throws -> WebLiveChatBatch {
        var live: [String: Any] = ["actions": actions]
        if let continuations { live["continuations"] = continuations }
        let object: [String: Any] = ["continuationContents": ["liveChatContinuation": live]]
        return try YouTubeLiveChat.batch(inJSON: JSONSerialization.data(withJSONObject: object), now: Self.now)
    }

    private func continuation(_ data: [String: Any]) -> [String: Any] {
        ["invalidationContinuationData": data]
    }

    private func addText(_ id: String, _ text: String) -> [String: Any] {
        addText(id, runs: [["text": text]])
    }

    private func addText(_ id: String, runs: [[String: Any]]) -> [String: Any] {
        ["addChatItemAction": ["item": ["liveChatTextMessageRenderer": [
            "message": ["runs": runs],
            "authorName": ["simpleText": "@example_viewer"],
            "authorPhoto": ["thumbnails": [["url": "https://example.com/avatar/example-32.jpg", "width": 32, "height": 32]]],
            "id": id,
            "timestampUsec": "1700000000000000",
            "authorExternalChannelId": "UCexampleViewerChannel00001"
        ]]]]
    }

    private func addPaid(_ id: String, accent: Any) -> [String: Any] {
        ["addChatItemAction": ["item": ["liveChatPaidMessageRenderer": [
            "message": ["runs": [["text": "paid message"]]],
            "purchaseAmountText": ["simpleText": "$1.00"],
            "bodyBackgroundColor": accent,
            "id": id,
            "timestampUsec": "1700000000000000"
        ]]]]
    }
}
