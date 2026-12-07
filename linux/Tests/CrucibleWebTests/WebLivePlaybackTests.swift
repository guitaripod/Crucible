import Foundation
import Testing
@testable import CrucibleWeb

@Suite struct WebLivePlaybackTests {
    @Test func decodesALiveBroadcast() throws {
        let video = try Fixture.video("video-live")
        #expect(video.id == "53SxFKpbKDE")
        #expect(video.isLive)
        #expect(video.liveStatus == .live)
        #expect(video.duration == nil)
        #expect(video.concurrentViewCount == 3377)
        #expect(video.liveChatURL == nil)
        #expect(video.chatURL == "https://www.youtube.com/live_chat?v=53SxFKpbKDE&embed_domain=www.youtube.com&is_popout=1")
        #expect(video.storyboards.isEmpty)
        #expect(video.chapters.isEmpty)
        #expect(video.heatmap.isEmpty)
    }

    @Test func usesTheLiveChatPageTheSiteNamesFirst() throws {
        var object = try #require(try JSONSerialization.jsonObject(with: Fixture.data("video-live")) as? [String: Any])
        object["live_chat"] = "https://chat.example/live"
        let data = try JSONSerialization.data(withJSONObject: object)
        let video = try JSONDecoder().decode(WebVideo.self, from: data)
        #expect(video.liveChatURL == "https://chat.example/live")
        #expect(video.chatURL == "https://chat.example/live")
    }

    @Test func seesTheLivePictureAndSoundApart() throws {
        let video = try Fixture.video("video-live")
        let picture = try #require(video.formats.first { $0.id == "312" })
        #expect(picture.hasVideo)
        #expect(!picture.hasAudio)
        #expect(picture.height == 1080)
        #expect(picture.frameRate == 60)
        let sound = try #require(video.formats.first { $0.id == "234" })
        #expect(!sound.hasVideo)
        #expect(sound.hasAudio)
        #expect(video.formats.first { $0.id == "233" }?.hasAudio == true)
        #expect(video.formats.filter { $0.id != "233" && $0.id != "234" }.allSatisfy { !$0.hasAudio })
    }

    @Test func treatsAPictureWithNoSoundKeyAsVideoOnly() throws {
        var object = try #require(try JSONSerialization.jsonObject(with: Fixture.data("video-live")) as? [String: Any])
        var formats = try #require(object["formats"] as? [[String: Any]])
        guard let index = formats.firstIndex(where: { $0["format_id"] as? String == "312" }) else {
            Issue.record("The live fixture lost its 1080p picture")
            return
        }
        formats[index].removeValue(forKey: "acodec")
        object["formats"] = formats
        let video = try JSONDecoder().decode(WebVideo.self, from: JSONSerialization.data(withJSONObject: object))
        let picture = try #require(video.formats.first { $0.id == "312" })
        #expect(picture.hasVideo)
        #expect(!picture.hasAudio)
        #expect(WebFormatPicker.pick(from: video, preferences: WebPlaybackPreferences())?.audio?.id == "234")
    }

    @Test func picksTheLivePictureAndItsSound() throws {
        let video = try Fixture.video("video-live")
        let selection = try #require(WebFormatPicker.pick(from: video, preferences: WebPlaybackPreferences()))
        #expect(selection.video?.id == "312")
        #expect(selection.audio?.id == "234")
        #expect(selection.formats == ["312", "234"])
        #expect(selection.quality?.label == "1080p60")
        let pictureURL = try #require(selection.video?.url)
        let soundURL = try #require(selection.audio?.url)
        let plan = try #require(WebPlaybackPlan(selection))
        #expect(plan.location.hasPrefix("edl://"))
        #expect(plan.location.contains(WebPlaybackPlan.escaped(pictureURL)))
        #expect(plan.location.contains(WebPlaybackPlan.escaped(soundURL)))
        #expect(plan.location.components(separatedBy: "!new_stream").count == 3)
    }

    @Test func keepsTheVODStreamsAsTheyWere() throws {
        let video = try Fixture.video("video-4k")
        #expect(!video.isLive)
        #expect(video.concurrentViewCount == nil)
        #expect(video.chatURL == nil)
        let picture = try #require(video.formats.first { $0.id == "401" })
        #expect(picture.hasVideo)
        #expect(!picture.hasAudio)
        let sound = try #require(video.formats.first { $0.id == "251" })
        #expect(!sound.hasVideo)
        #expect(sound.hasAudio)
        #expect(video.formats.first { $0.id == "233" }?.hasAudio == true)
    }
}
