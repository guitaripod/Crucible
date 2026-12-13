import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation

/// What the viewer set for web video (Settings › Web Video), kept with the app's other settings.
enum WebSettings {
    /// The tallest picture picked on its own.
    enum Quality: String, CaseIterable {
        case best, p2160 = "2160", p1440 = "1440", p1080 = "1080", p720 = "720", p480 = "480"

        var maximumHeight: Int? { Int(rawValue) }

        var title: String {
            switch self {
            case .best: String(localized: "Best Available", comment: "Web video quality: the tallest picture the video has")
            case .p2160: "4K"
            default: "\(rawValue)p"
            }
        }
    }

    /// What happens at a stretch SponsorBlock marks.
    enum SponsorMode: String, CaseIterable {
        case automatic, offer, off

        var title: String {
            switch self {
            case .automatic: String(localized: "Skip Automatically", comment: "SponsorBlock setting: marked stretches are skipped without asking")
            case .offer: String(localized: "Show a Skip Button", comment: "SponsorBlock setting: a button offers to skip a marked stretch")
            case .off: String(localized: "Off")
            }
        }
    }

    private static var defaults: UserDefaults { .standard }

    static var quality: Quality {
        get { defaults.string(forKey: "web.quality").flatMap(Quality.init) ?? .best }
        set { defaults.set(newValue.rawValue, forKey: "web.quality") }
    }

    static var codec: WebPlaybackPreferences.Codec {
        get { defaults.string(forKey: "web.codec").flatMap(WebPlaybackPreferences.Codec.init) ?? .automatic }
        set { defaults.set(newValue.rawValue, forKey: "web.codec") }
    }

    static var sponsorMode: SponsorMode {
        get { defaults.string(forKey: "web.sponsorMode").flatMap(SponsorMode.init) ?? .automatic }
        set { defaults.set(newValue.rawValue, forKey: "web.sponsorMode") }
    }

    static var watchLaterBudget: WatchLaterBudget {
        get { WatchLaterBudget(rawValue: defaults.integer(forKey: "web.watchLater.budget")) ?? .any }
        set { defaults.set(newValue.rawValue, forKey: "web.watchLater.budget") }
    }

    static var watchLaterOrder: WatchLaterOrder {
        get { defaults.string(forKey: "web.watchLater.order").flatMap(WatchLaterOrder.init) ?? .recent }
        set { defaults.set(newValue.rawValue, forKey: "web.watchLater.order") }
    }

    static var watchLaterGrouping: WatchLaterGrouping {
        get { defaults.string(forKey: "web.watchLater.grouping").flatMap(WatchLaterGrouping.init) ?? .length }
        set { defaults.set(newValue.rawValue, forKey: "web.watchLater.grouping") }
    }

    /// The kinds of stretch SponsorBlock is asked for: paid promotion and self-promotion, reminders to subscribe, and
    /// intros, outros and previews.
    static let sponsorCategories: [SponsorBlock.Category] = [.sponsor, .selfPromotion, .interaction, .intro, .outro, .preview]

    /// The browser whose cookies sign the viewer in to the sites yt-dlp reads; nil while signed out.
    static var cookiesBrowser: String? {
        get { defaults.string(forKey: "web.cookiesBrowser").flatMap { $0.isEmpty ? nil : $0 } }
        set { defaults.set(newValue ?? "", forKey: "web.cookiesBrowser") }
    }

    /// Whether a web video that ends with nothing queued goes on to the next one Up Next offers, as the site's Autoplay does.
    static var autoplay: Bool {
        get { defaults.object(forKey: "web.autoplay") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "web.autoplay") }
    }

    /// Whether a live broadcast opens with its chat beside or above the picture, as it was last left.
    static var liveChatShown: Bool {
        get { defaults.object(forKey: "web.liveChatShown") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "web.liveChatShown") }
    }

    /// A live broadcast's chat as the viewer arranged it: where it docks, the side it takes on each screen, and the share
    /// of the window it starts with each way.
    static var liveChatSettings: WebLiveChatSettings {
        get {
            guard let data = defaults.data(forKey: "web.liveChatSettings"),
                  let settings = try? JSONDecoder().decode(WebLiveChatSettings.self, from: data) else {
                return .standard
            }
            return settings.sanitized()
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue.sanitized()) else { return }
            defaults.set(data, forKey: "web.liveChatSettings")
        }
    }

    /// Whether the YouTube page leaves out its shelf of Shorts. Shorts never mix into the rows of videos either way.
    static var hidesShorts: Bool {
        get { defaults.object(forKey: "web.hidesShorts") as? Bool ?? false }
        set { defaults.set(newValue, forKey: "web.hidesShorts") }
    }

    /// Whether resting on a video on the YouTube page plays a muted preview of it behind the hero.
    static var previewsVideos: Bool {
        get { defaults.object(forKey: "web.previewsVideos") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "web.previewsVideos") }
    }

    /// The Shorts player's volume, in percent, which it keeps apart from the player's: clips are mixed louder than films.
    static var shortsVolume: Double {
        get { defaults.object(forKey: "web.shortsVolume") as? Double ?? 100 }
        set { defaults.set(newValue, forKey: "web.shortsVolume") }
    }

    static var shortsMuted: Bool {
        get { defaults.bool(forKey: "web.shortsMuted") }
        set { defaults.set(newValue, forKey: "web.shortsMuted") }
    }

    /// Whether the Shorts player opens with its description and comments sheet beside the clip, as it was left.
    static var shortsShowsDetails: Bool {
        get { defaults.bool(forKey: "web.shortsShowsDetails") }
        set { defaults.set(newValue, forKey: "web.shortsShowsDetails") }
    }

    /// How many times the Shorts player plays a clip before scrolling on to the next by itself: 0 repeats it until the
    /// viewer moves on. A viewer who turned on the earlier Play Next Automatically keeps it as one play.
    static var shortsAutoScroll: Int {
        get { defaults.object(forKey: "web.shortsAutoScroll") as? Int ?? (defaults.bool(forKey: "web.shortsPlayNext") ? 1 : 0) }
        set { defaults.set(min(max(newValue, 0), 2), forKey: "web.shortsAutoScroll") }
    }

    /// The Shorts player's playback speed, kept apart from the player's.
    static var shortsSpeed: Double {
        get { defaults.object(forKey: "web.shortsSpeed") as? Double ?? 1 }
        set { defaults.set(newValue, forKey: "web.shortsSpeed") }
    }

    /// The watch room's panels as the viewer left them: which show, in what order, on which side and how wide.
    @MainActor static var watchLayout: WebWatchLayout {
        get {
            guard let data = defaults.data(forKey: "web.watchLayout"), let layout = try? JSONDecoder().decode(WebWatchLayout.self, from: data) else {
                return .standard(desk: Theme.current.density == .desk)
            }
            return layout.sanitized()
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue.sanitized()) else { return }
            defaults.set(data, forKey: "web.watchLayout")
        }
    }

    /// Whether a watched video is also noted in the signed-in account's own history on its site.
    static var marksWatched: Bool {
        get { defaults.bool(forKey: "web.marksWatched") }
        set { defaults.set(newValue, forKey: "web.marksWatched") }
    }

    /// Whether the YouTube destination shows in the sidebar and the tab bar.
    static var showsDestination: Bool {
        get { defaults.object(forKey: "web.showsDestination") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "web.showsDestination") }
    }

    /// Whether Home carries the YouTube for You row.
    static var showsOnHome: Bool {
        get { defaults.object(forKey: "web.showsOnHome") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "web.showsOnHome") }
    }

    static func codecTitle(_ codec: WebPlaybackPreferences.Codec) -> String {
        switch codec {
        case .automatic: String(localized: "Automatic", comment: "Web video codec setting: Crucible picks")
        case .av1: "AV1"
        case .vp9: "VP9"
        case .h264: "H.264"
        }
    }
}
