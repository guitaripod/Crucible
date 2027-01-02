import Foundation
import MidgarCore

/// One selectable value of a choice setting.
package struct SettingChoice: Hashable, Identifiable, Sendable {
    package let id: Int
    package let title: String
    package let isSelected: Bool
    package let detail: String?

    package init(id: Int, title: String, isSelected: Bool, detail: String? = nil) {
        self.id = id
        self.title = title
        self.isSelected = isSelected
        self.detail = detail
    }
}

/// Every preference the settings screens offer on either platform. Reads and writes go straight to `Preferences`, so a
/// screen only renders `control` and calls `select` or `setOn`; `didChange` lets each app react to a change it owns
/// (appearance, downloads, notifications).
package enum PreferenceSetting: CaseIterable, Sendable {
    case streamingQuality
    case remoteQuality
    case cellularQuality
    /// Files the system player cannot play are opened here, with Crucible Pro.
    case originalFiles
    case autoplayNextEpisode
    case upNextCountdown
    case stillWatching
    case postPlaySuggestions
    case rewindAfterBreak
    case instantStart
    /// Picture First (Beta): nothing over the picture, scrubbed by the hand on it.
    case pictureFirst
    /// Apple TV: what shrinks the player into the corner besides its button.
    case cornerPlayback
    case skipIntro
    case skipOutro
    case subtitleSize
    /// A quietly mixed title is lifted past full volume.
    case boostQuietSound
    /// Linux: bitstreams to the receiver (docs/LINUX.md §7.6).
    case audioPassthrough
    /// Linux: the screen follows the title's frame rate and HDR (docs/LINUX.md §7.4).
    case matchContent
    case skipBack
    case skipForward
    case holdLeft
    case holdRight
    case downloadQuality
    case downloadOverCellular
    case deleteWatchedDownloads
    case appearance
    /// A warm, dimmer light over the whole app, video included.
    case eyeComfort
    case eyeComfortEveningWarmth
    case eyeComfortEveningBrightness
    case eyeComfortBedtimeWarmth
    case eyeComfortBedtimeBrightness
    case eyeComfortPress
    case eyeComfortSleepTimer
    case eyeComfortHold
    case libraryGrid
    case mergeDuplicateTitles
    case montagePreviews
    case notifyRatingReminders
    case ratingReminderTiming
    case notifyNewEpisodes
    case notifyWatchlistArrivals
    /// Linux: a systemd timer checks the server while Crucible is closed.
    case notifyWhileClosed
    case notifyWeeklyRecap
    case notifyYearInReview
    case notifyDownloads
    case quietHours
    case preferLocalConnection
    case allowRelayConnection
    case translateAutomatically
    case translationLanguage
    /// Anonymous usage counts and crash reports to Midgar (MidgarSignals); never restored to a default.
    case usageCounts

    package enum Control: Equatable, Sendable {
        case choice([SettingChoice])
        case toggle(isOn: Bool)
    }

    /// Set by each app at launch; runs after a setting changed.
    @MainActor package static var didChange: (@MainActor (PreferenceSetting) -> Void)?

    package var title: String {
        switch self {
        case .streamingQuality: return String(localized: "Quality at Home", comment: "Setting: streaming quality on the home network")
        case .remoteQuality: return String(localized: "Quality Away from Home", comment: "Setting: streaming quality over a remote or relayed connection")
        case .cellularQuality: return String(localized: "Quality on Cellular", comment: "Setting: streaming quality on a cellular connection")
        case .autoplayNextEpisode: return String(localized: "Autoplay Next Episode")
        case .upNextCountdown: return String(localized: "Up Next Countdown", comment: "Setting: how long the Up Next card counts down")
        case .stillWatching: return String(localized: "Ask If Still Watching")
        case .postPlaySuggestions: return String(localized: "Suggest What to Watch Next", comment: "Setting: show titles like the one that just ended")
        case .mergeDuplicateTitles: return String(localized: "Merge Duplicates", comment: "Setting: show copies of one title the server lists separately as one")
        case .montagePreviews: return MontageCopy.title
        case .rewindAfterBreak: return String(localized: "Rewind After a Break")
        case .originalFiles: return ProFeature.originalFiles.title
        case .instantStart: return String(localized: "Instant Start", comment: "Setting: get a title ready before Play is pressed")
        case .pictureFirst: return PictureFirst.title
        case .cornerPlayback: return CornerPlayback.settingTitle
        case .skipIntro: return String(localized: "Skip Intro")
        case .skipOutro: return String(localized: "Skip Credits", comment: "Setting: what happens when the end credits start")
        case .subtitleSize: return String(localized: "Subtitle Size", comment: "Setting: how big subtitles are drawn")
        case .boostQuietSound: return SoundLiftCopy.title
        case .audioPassthrough: return String(localized: "Audio Passthrough", comment: "Linux setting: send surround formats to the receiver untouched")
        case .matchContent: return String(localized: "Match Content", comment: "Linux setting: switch the screen to the title's frame rate and HDR")
        case .skipBack: return String(localized: "Skip Back")
        case .skipForward: return String(localized: "Skip Ahead")
        case .holdLeft: return String(localized: "Hold Left")
        case .holdRight: return String(localized: "Hold Right")
        case .downloadQuality: return String(localized: "Download Quality")
        case .downloadOverCellular: return String(localized: "Download over Cellular")
        case .deleteWatchedDownloads: return String(localized: "Delete Watched Downloads")
        case .appearance: return String(localized: "Appearance")
        case .eyeComfort: return EyeComfortCopy.title
        case .eyeComfortEveningWarmth, .eyeComfortEveningBrightness, .eyeComfortBedtimeWarmth, .eyeComfortBedtimeBrightness:
            return eyeComfortSlider.map { EyeComfortCopy.title($0.part, of: $0.level) } ?? ""
        case .eyeComfortPress: return EyeComfortCopy.pressTitle
        case .eyeComfortSleepTimer: return EyeComfortCopy.followsSleepTimerTitle
        case .eyeComfortHold: return EyeComfortCopy.holdTitle
        case .libraryGrid: return String(localized: "Poster Size", comment: "Setting: how large posters are in library grids")
        case .notifyRatingReminders: return NotificationKind.ratingReminders.title
        case .ratingReminderTiming: return String(localized: "Remind Me", comment: "Setting: when a rating reminder arrives")
        case .notifyNewEpisodes: return NotificationKind.newEpisodes.title
        case .notifyWatchlistArrivals: return NotificationKind.watchlistArrivals.title
        case .notifyWhileClosed: return String(localized: "While Crucible Is Closed", comment: "Linux notification setting: check the server for news while the app is not running")
        case .notifyWeeklyRecap: return NotificationKind.weeklyRecap.title
        case .notifyYearInReview: return NotificationKind.yearInReview.title
        case .notifyDownloads: return NotificationKind.downloads.title
        case .quietHours: return String(localized: "Quiet Hours", comment: "Setting: hold reminders between 22:00 and 9:00")
        case .preferLocalConnection: return String(localized: "Prefer Local Connection")
        case .allowRelayConnection: return String(localized: "Allow Relay")
        case .translateAutomatically: return TranslationCopy.automaticSetting
        case .translationLanguage: return TranslationCopy.languageSetting
        case .usageCounts: return String(localized: "Usage Counts", comment: "Settings switch for anonymous usage counts and crash reports")
        }
    }

    package var explanation: String? {
        switch self {
        case .streamingQuality: return String(localized: "Original plays the file as it is whenever the device can. A lower quality asks the server to convert it to that bitrate.")
        case .remoteQuality: return String(localized: "Used when the server is reached over the internet, where upload speed is often the limit.")
        case .cellularQuality: return String(localized: "Used on mobile data, to keep a movie from using up your plan.")
        case .autoplayNextEpisode: return String(localized: "The next episode starts on its own when the credits roll.")
        case .upNextCountdown: return String(localized: "How long the Up Next card waits before the next episode starts.")
        case .skipIntro: return String(localized: "Skip Intro can show a button, skip automatically, or stay out of the way.")
        case .skipOutro: return String(localized: "Skip Credits decides what the credits do: show the Up Next card, start the next episode automatically, or stay out of the way.")
        case .rewindAfterBreak: return String(localized: "After a break, playback backs up a few seconds, more the longer you were away.")
        case .pictureFirst: return PictureFirst.explanation
        case .cornerPlayback: return CornerPlayback.explanation
        case .originalFiles: return ProFeature.originalFiles.summary
        case .instantStart: return String(localized: "Gets a title ready while you look at it, so it plays the moment you press Play. Nothing is loaded ahead on mobile data or in Low Power Mode.")
        case .stillWatching:
            guard AppPlatform.isTV else { return String(localized: "Asks if you are still there once this many episodes have played in a row by themselves.") }
            return String(localized: "Asks before the next episode once this many have played in a row without the remote.")
        case .postPlaySuggestions: return String(localized: "When a movie or the last episode of a show ends, titles like it wait on the screen instead of the player closing.")
        case .mergeDuplicateTitles: return String(localized: "Shows a title once when your server lists it twice, such as the same video in two formats or folders, and plays the best copy.", comment: "Footer of the Merge Duplicates setting")
        case .montagePreviews: return MontageCopy.explanation
        case .subtitleSize: return String(localized: "Applies to subtitles the server draws into the picture and to the ones the player draws.")
        case .boostQuietSound: return SoundLiftCopy.explanation
        case .eyeComfort: return EyeComfortCopy.explanation
        case .eyeComfortEveningWarmth, .eyeComfortEveningBrightness, .eyeComfortBedtimeWarmth, .eyeComfortBedtimeBrightness:
            return EyeComfortCopy.mixExplanation
        case .eyeComfortPress: return EyeComfortCopy.pressExplanation
        case .eyeComfortSleepTimer: return EyeComfortCopy.followsSleepTimerExplanation
        case .eyeComfortHold: return EyeComfortCopy.holdExplanation
        case .audioPassthrough:
            return String(localized: "Sends Dolby TrueHD and Atmos, DTS-HD and Dolby Digital to your receiver or TV untouched. Automatic sends what your sound output is set to accept.")
        case .matchContent:
            return String(localized: "While the player fills the screen, the screen switches to a refresh rate that suits the title and to HDR for an HDR title, then back when you stop. On KDE Plasma.")
        case .skipBack, .skipForward:
            guard AppPlatform.isTV else { return String(localized: "How far the skip buttons on the Lock Screen, in Control Center and on headphones go.") }
            return String(localized: "How far one skip goes: a click on the left or right of the Siri Remote's clickpad, or the skip buttons on the Lock Screen, in Control Center and on headphones.")
        case .holdLeft, .holdRight: return String(localized: "What holding the left or right of the clickpad does: the system's rewind and fast forward, a jump, or Start Over and Next Episode.")
        case .downloadQuality: return String(localized: "The quality new downloads start at. You can still pick another one for each download.")
        case .downloadOverCellular: return String(localized: "Off keeps downloads waiting until you are on Wi-Fi.")
        case .deleteWatchedDownloads: return String(localized: "A download is removed once you have watched it to the end.")
        case .appearance: return String(localized: "Light, Dark, or the same as the rest of your device.")
        case .libraryGrid: return String(localized: "Large shows fewer, bigger posters in each library.")
        case .notifyRatingReminders: return NotificationKind.ratingReminders.explanation
        case .ratingReminderTiming: return String(localized: "When a rating reminder arrives after you finish something.")
        case .notifyNewEpisodes: return NotificationKind.newEpisodes.explanation
        case .notifyWatchlistArrivals: return NotificationKind.watchlistArrivals.explanation
        case .notifyWhileClosed:
            return String(localized: "Every half hour, a quick look at your server announces what arrived while Crucible was closed.", comment: "Explanation of the Linux setting that checks for news while the app is closed")
        case .notifyWeeklyRecap: return NotificationKind.weeklyRecap.explanation
        case .notifyYearInReview: return NotificationKind.yearInReview.explanation
        case .notifyDownloads: return NotificationKind.downloads.explanation
        case .quietHours: return String(localized: "Reminders and the recap wait until 9:00 instead of arriving between 22:00 and 9:00.")
        case .preferLocalConnection: return String(localized: "Uses your home network's address for the server whenever it answers there.")
        case .allowRelayConnection: return String(localized: "Plex Relay reaches a server no other way can, at a lower speed.")
        case .translateAutomatically: return TranslationCopy.automaticExplanation
        case .translationLanguage: return TranslationCopy.languageExplanation
        case .usageCounts: return String(localized: "Anonymous counts of which parts of Crucible are used, and a short report when it crashes or freezes. Nothing about your library, what you watch or your accounts, and nothing that identifies you.", comment: "Explanation of the Usage Counts switch in Settings")
        }
    }

    package var symbol: String {
        switch self {
        case .streamingQuality: return "house"
        case .remoteQuality: return "globe"
        case .cellularQuality: return "cellularbars"
        case .autoplayNextEpisode: return "play"
        case .upNextCountdown: return "timer"
        case .stillWatching: return "moon.zzz"
        case .postPlaySuggestions: return "sparkles.tv"
        case .mergeDuplicateTitles: return "square.on.square"
        case .montagePreviews: return "film.stack"
        case .rewindAfterBreak: return "gobackward"
        case .originalFiles: return ProFeature.originalFiles.symbol
        case .instantStart: return "bolt.fill"
        case .pictureFirst: return "arrow.up.left.and.arrow.down.right"
        case .cornerPlayback: return CornerPlayback.symbol
        case .skipIntro: return "forward.end"
        case .skipOutro: return "forward.end.circle"
        case .subtitleSize: return "textformat.size"
        case .boostQuietSound: return SoundLiftCopy.symbol
        case .audioPassthrough: return "speaker.wave.2"
        case .matchContent: return "tv"
        case .skipBack: return "gobackward.10"
        case .skipForward: return "goforward.10"
        case .holdLeft: return "backward"
        case .holdRight: return "forward"
        case .downloadQuality: return "arrow.down.circle"
        case .downloadOverCellular: return "antenna.radiowaves.left.and.right"
        case .deleteWatchedDownloads: return "trash"
        case .appearance: return "circle.lefthalf.filled"
        case .eyeComfort: return "sunset"
        case .eyeComfortEveningWarmth, .eyeComfortBedtimeWarmth: return EyeComfortCopy.symbol(.warmth)
        case .eyeComfortEveningBrightness, .eyeComfortBedtimeBrightness: return EyeComfortCopy.symbol(.brightness)
        case .eyeComfortPress: return "arrow.left.arrow.right"
        case .eyeComfortSleepTimer: return "moon.zzz"
        case .eyeComfortHold: return "playpause"
        case .libraryGrid: return "square.grid.3x3"
        case .notifyRatingReminders: return NotificationKind.ratingReminders.symbol
        case .ratingReminderTiming: return "clock"
        case .notifyNewEpisodes: return NotificationKind.newEpisodes.symbol
        case .notifyWatchlistArrivals: return NotificationKind.watchlistArrivals.symbol
        case .notifyWhileClosed: return "clock.arrow.circlepath"
        case .notifyWeeklyRecap: return NotificationKind.weeklyRecap.symbol
        case .notifyYearInReview: return NotificationKind.yearInReview.symbol
        case .notifyDownloads: return NotificationKind.downloads.symbol
        case .quietHours: return "moon"
        case .preferLocalConnection: return "house.and.flag"
        case .allowRelayConnection: return "arrow.triangle.branch"
        case .translateAutomatically: return "character.bubble"
        case .translationLanguage: return TranslationCopy.symbol
        case .usageCounts: return "chart.bar"
        }
    }

    /// The notification a switch belongs to, for the switches of Settings › Notifications.
    package var notificationKind: NotificationKind? {
        switch self {
        case .notifyRatingReminders: return .ratingReminders
        case .notifyNewEpisodes: return .newEpisodes
        case .notifyWatchlistArrivals: return .watchlistArrivals
        case .notifyWeeklyRecap: return .weeklyRecap
        case .notifyYearInReview: return .yearInReview
        case .notifyDownloads: return .downloads
        default: return nil
        }
    }

    /// The light and the slider a setting stands for, for the four sliders of Eye Comfort.
    package var eyeComfortSlider: (part: EyeComfort.Part, level: EyeComfort.Level)? {
        switch self {
        case .eyeComfortEveningWarmth: return (.warmth, .evening)
        case .eyeComfortEveningBrightness: return (.brightness, .evening)
        case .eyeComfortBedtimeWarmth: return (.warmth, .bedtime)
        case .eyeComfortBedtimeBrightness: return (.brightness, .bedtime)
        default: return nil
        }
    }

    /// A slider's places in percent; one set to a value between them keeps it.
    private static func percentChoices(_ part: EyeComfort.Part, current: Int) -> [SettingChoice] {
        let places = Set(stride(from: part.range.lowerBound, through: part.range.upperBound, by: EyeComfort.Part.step)).union([current])
        return places.sorted().map { SettingChoice(id: $0, title: EyeComfortCopy.percent($0), isSelected: $0 == current) }
    }

    package var control: Control {
        switch self {
        case .streamingQuality:
            return .choice(Self.choices(Preferences.Quality.allCases, current: Preferences.streamingQuality, rawValue: \.rawValue, title: \.title))
        case .remoteQuality:
            return .choice(Self.qualityChoices(current: Preferences.remoteQuality, same: String(localized: "Same as at Home", comment: "Quality option that follows the quality at home")))
        case .cellularQuality:
            return .choice(Self.qualityChoices(current: Preferences.cellularQuality, same: String(localized: "Same as Away from Home", comment: "Quality option that follows the quality away from home")))
        case .autoplayNextEpisode:
            return .toggle(isOn: Preferences.autoplayNextEpisode)
        case .postPlaySuggestions:
            return .toggle(isOn: Preferences.postPlaySuggestions)
        case .mergeDuplicateTitles:
            return .toggle(isOn: Preferences.mergesDuplicateTitles)
        case .montagePreviews:
            return .toggle(isOn: Preferences.playsMontages)
        case .upNextCountdown:
            return .choice(Preferences.upNextCountdownChoices.map {
                SettingChoice(id: $0, title: PreferenceSetting.upNextCountdownTitle($0), isSelected: $0 == Preferences.upNextCountdown)
            })
        case .stillWatching:
            return .choice(StillWatchingRule.choices.map { limit in
                SettingChoice(id: limit, title: StillWatchingRule.label(for: limit), isSelected: limit == Preferences.stillWatchingAfter)
            })
        case .rewindAfterBreak:
            return .toggle(isOn: Preferences.rewindAfterBreak)
        case .originalFiles:
            return .toggle(isOn: OriginalFiles.isOn)
        case .instantStart:
            return .toggle(isOn: Preferences.instantStart)
        case .pictureFirst:
            return .toggle(isOn: PictureFirst.isEnabled)
        case .cornerPlayback:
            return .choice(Self.choices(CornerPlayback.allCases, current: Preferences.cornerPlayback, rawValue: \.rawValue, title: \.title))
        case .skipIntro:
            return .choice(Self.choices(Preferences.SkipIntroMode.allCases, current: Preferences.skipIntroMode, rawValue: \.rawValue, title: \.title))
        case .skipOutro:
            return .choice(Self.choices(Preferences.SkipOutroMode.allCases, current: Preferences.skipOutroMode, rawValue: \.rawValue, title: \.title))
        case .subtitleSize:
            return .choice(Self.choices(SubtitleSize.allCases, current: Preferences.subtitleSize, rawValue: \.rawValue, title: \.title))
        case .boostQuietSound:
            return .toggle(isOn: Preferences.boostsQuietSound)
        case .audioPassthrough:
            return .choice(Self.choices(AudioPassthrough.allCases, current: Preferences.audioPassthrough, rawValue: \.rawValue, title: \.title))
        case .skipBack:
            return .choice(Self.skipChoices(current: Preferences.skipBackSeconds))
        case .skipForward:
            return .choice(Self.skipChoices(current: Preferences.skipForwardSeconds))
        case .holdLeft:
            return .choice(Self.holdChoices(current: Preferences.holdLeftAction, forward: false))
        case .holdRight:
            return .choice(Self.holdChoices(current: Preferences.holdRightAction, forward: true))
        case .downloadQuality:
            return .choice(DownloadQuality.allCases.map {
                SettingChoice(id: $0.rawValue, title: $0.title, isSelected: $0 == Preferences.downloadQuality, detail: $0.detail)
            })
        case .downloadOverCellular:
            return .toggle(isOn: Preferences.downloadOverCellular)
        case .deleteWatchedDownloads:
            return .toggle(isOn: Preferences.deleteWatchedDownloads)
        case .eyeComfort:
            return .choice(Self.choices(EyeComfort.Level.allCases, current: Preferences.eyeComfort, rawValue: \.rawValue, title: \.title))
        case .eyeComfortEveningWarmth, .eyeComfortEveningBrightness, .eyeComfortBedtimeWarmth, .eyeComfortBedtimeBrightness:
            return .choice(eyeComfortSlider.map { Self.percentChoices($0.part, current: EyeComfort.value($0.part, of: $0.level)) } ?? [])
        case .eyeComfortPress:
            return .choice(Self.choices(EyeComfort.Press.allCases, current: Preferences.eyeComfortPress, rawValue: \.rawValue, title: \.title))
        case .eyeComfortSleepTimer:
            return .toggle(isOn: Preferences.eyeComfortFollowsSleepTimer)
        case .eyeComfortHold:
            return .toggle(isOn: Preferences.eyeComfortHold)
        case .appearance:
            return .choice(Self.choices(Preferences.Appearance.allCases, current: Preferences.appearance, rawValue: \.rawValue, title: \.title))
        case .libraryGrid:
            return .choice([
                SettingChoice(id: 3, title: String(localized: "Standard", comment: "Poster size option"), isSelected: Preferences.libraryColumns == 3),
                SettingChoice(id: 2, title: String(localized: "Large", comment: "Poster size option"), isSelected: Preferences.libraryColumns == 2),
                SettingChoice(id: 4, title: String(localized: "Dense", comment: "Poster size option: smaller posters without titles, twice as many on screen"), isSelected: Preferences.libraryColumns == 4),
            ])
        case .ratingReminderTiming:
            return .choice(Self.choices(RatingReminderTiming.allCases, current: Preferences.ratingReminderTiming, rawValue: \.rawValue, title: \.title))
        case .notifyRatingReminders, .notifyNewEpisodes, .notifyWatchlistArrivals, .notifyWeeklyRecap, .notifyYearInReview, .notifyDownloads:
            return .toggle(isOn: notificationKind.map { Preferences.notifies($0) } ?? false)
        case .quietHours:
            return .toggle(isOn: Preferences.quietHours)
        case .notifyWhileClosed:
            return .toggle(isOn: Preferences.notifiesWhileClosed)
        case .matchContent:
            return .toggle(isOn: Preferences.matchesContent)
        case .preferLocalConnection:
            return .toggle(isOn: Preferences.preferLocalConnection)
        case .allowRelayConnection:
            return .toggle(isOn: Preferences.allowRelayConnection)
        case .translateAutomatically:
            return .toggle(isOn: TranslationPreferences.translatesAutomatically)
        case .translationLanguage:
            return .choice(Self.translationLanguageChoices())
        case .usageCounts:
            return .toggle(isOn: MidgarSignals.isEnabled)
        }
    }

    package var choices: [SettingChoice] {
        if case .choice(let choices) = control { return choices }
        return []
    }

    package var isOn: Bool {
        if case .toggle(let isOn) = control { return isOn }
        return false
    }

    /// The text a value row shows: the selected choice, or On / Off for a toggle.
    package var valueLabel: String {
        switch control {
        case .choice(let choices): return choices.first(where: \.isSelected)?.title ?? ""
        case .toggle(let isOn): return isOn ? String(localized: "On") : String(localized: "Off")
        }
    }

    /// Whether the value differs from what a new install starts with, for Restore Defaults. The translation language's
    /// choices depend on the device, so it counts as changed only while a language is chosen over Automatic.
    package var isChanged: Bool {
        guard self != .translationLanguage else { return TranslationPreferences.chosenLanguage != nil }
        guard self != .usageCounts else { return false }
        return control != Self.defaults[self]
    }

    @MainActor
    package func select(_ choice: SettingChoice) {
        switch self {
        case .streamingQuality:
            guard let quality = Preferences.Quality(rawValue: choice.id) else { return }
            Preferences.streamingQuality = quality
        case .remoteQuality:
            guard choice.id == Preferences.sameQuality || Preferences.Quality(rawValue: choice.id) != nil else { return }
            Preferences.remoteQuality = Preferences.Quality(rawValue: choice.id)
        case .cellularQuality:
            guard choice.id == Preferences.sameQuality || Preferences.Quality(rawValue: choice.id) != nil else { return }
            Preferences.cellularQuality = Preferences.Quality(rawValue: choice.id)
        case .upNextCountdown:
            guard Preferences.upNextCountdownChoices.contains(choice.id) else { return }
            Preferences.upNextCountdown = choice.id
        case .skipIntro:
            guard let mode = Preferences.SkipIntroMode(rawValue: choice.id) else { return }
            Preferences.skipIntroMode = mode
        case .skipOutro:
            guard let mode = Preferences.SkipOutroMode(rawValue: choice.id) else { return }
            Preferences.skipOutroMode = mode
        case .subtitleSize:
            guard let size = SubtitleSize(rawValue: choice.id) else { return }
            Preferences.subtitleSize = size
        case .cornerPlayback:
            guard let corner = CornerPlayback(rawValue: choice.id) else { return }
            Preferences.cornerPlayback = corner
        case .audioPassthrough:
            guard let passthrough = AudioPassthrough(rawValue: choice.id) else { return }
            Preferences.audioPassthrough = passthrough
        case .stillWatching:
            guard StillWatchingRule.choices.contains(choice.id) else { return }
            Preferences.stillWatchingAfter = choice.id
        case .skipBack:
            guard SkipRule.choices.contains(choice.id) else { return }
            Preferences.skipBackSeconds = choice.id
        case .skipForward:
            guard SkipRule.choices.contains(choice.id) else { return }
            Preferences.skipForwardSeconds = choice.id
        case .holdLeft:
            guard let action = HoldAction(rawValue: choice.id) else { return }
            Preferences.holdLeftAction = action
        case .holdRight:
            guard let action = HoldAction(rawValue: choice.id) else { return }
            Preferences.holdRightAction = action
        case .downloadQuality:
            guard let quality = DownloadQuality(rawValue: choice.id) else { return }
            Preferences.downloadQuality = quality
        case .eyeComfort:
            guard let level = EyeComfort.Level(rawValue: choice.id) else { return }
            EyeComfort.set(level)
        case .eyeComfortEveningWarmth, .eyeComfortEveningBrightness, .eyeComfortBedtimeWarmth, .eyeComfortBedtimeBrightness:
            guard let slider = eyeComfortSlider else { return }
            EyeComfort.set(slider.part, to: choice.id, of: slider.level)
        case .eyeComfortPress:
            guard let press = EyeComfort.Press(rawValue: choice.id) else { return }
            Preferences.eyeComfortPress = press
        case .appearance:
            guard let appearance = Preferences.Appearance(rawValue: choice.id) else { return }
            Preferences.appearance = appearance
        case .libraryGrid:
            guard Preferences.libraryColumnChoices.contains(choice.id) else { return }
            Preferences.libraryColumns = choice.id
        case .ratingReminderTiming:
            guard let timing = RatingReminderTiming(rawValue: choice.id) else { return }
            Preferences.ratingReminderTiming = timing
        case .translationLanguage:
            guard choice.id == 0 || TranslationLanguages.catalog.indices.contains(choice.id - 1) else { return }
            TranslationPreferences.chosenLanguage = choice.id == 0 ? nil : TranslationLanguages.catalog[choice.id - 1]
        default:
            return
        }
        Self.didChange?(self)
    }

    @MainActor
    package func setOn(_ isOn: Bool) {
        switch self {
        case .autoplayNextEpisode: Preferences.autoplayNextEpisode = isOn
        case .postPlaySuggestions: Preferences.postPlaySuggestions = isOn
        case .mergeDuplicateTitles: Preferences.mergesDuplicateTitles = isOn
        case .montagePreviews: Preferences.playsMontages = isOn
        case .rewindAfterBreak: Preferences.rewindAfterBreak = isOn
        case .originalFiles: Preferences.opensOriginalFiles = isOn
        case .instantStart: Preferences.instantStart = isOn
        case .boostQuietSound: Preferences.boostsQuietSound = isOn
        case .eyeComfortSleepTimer: Preferences.eyeComfortFollowsSleepTimer = isOn
        case .eyeComfortHold: Preferences.eyeComfortHold = isOn
        case .pictureFirst: PictureFirst.isEnabled = isOn
        case .downloadOverCellular: Preferences.downloadOverCellular = isOn
        case .deleteWatchedDownloads: Preferences.deleteWatchedDownloads = isOn
        case .quietHours: Preferences.quietHours = isOn
        case .notifyWhileClosed: Preferences.notifiesWhileClosed = isOn
        case .matchContent: Preferences.matchesContent = isOn
        case .preferLocalConnection: Preferences.preferLocalConnection = isOn
        case .allowRelayConnection: Preferences.allowRelayConnection = isOn
        case .translateAutomatically: TranslationPreferences.translatesAutomatically = isOn
        case .usageCounts: MidgarSignals.isEnabled = isOn
        case .notifyRatingReminders, .notifyNewEpisodes, .notifyWatchlistArrivals, .notifyWeeklyRecap, .notifyYearInReview, .notifyDownloads:
            guard let kind = notificationKind else { return }
            Preferences.setNotifies(kind, isOn)
        default:
            return
        }
        if self == .preferLocalConnection || self == .allowRelayConnection {
            ServerRouteMonitor.shared.preferencesChanged()
        }
        Self.didChange?(self)
    }

    /// Switches the setting for a viewer who pressed it. One that belongs to Crucible Pro opens the paywall first where there is none, and
    /// `done` runs once the row may show where the switch came to stand.
    @MainActor
    package func press(_ isOn: Bool, with access: ProAccess = .shared, done: @escaping @MainActor () -> Void) {
        setOn(isOn)
        guard isOn, self == .originalFiles, access.isKnownFree else { return done() }
        access.requestUnlock(.originalFiles) { _ in done() }
    }

    /// Puts the setting back to what a new install starts with.
    @MainActor
    package func restoreDefault() {
        if self == .translationLanguage {
            if TranslationPreferences.chosenLanguage != nil { select(SettingChoice(id: 0, title: "", isSelected: true)) }
            return
        }
        switch Self.defaults[self] {
        case .toggle(let isOn)?:
            if self.isOn != isOn { setOn(isOn) }
        case .choice(let choices)?:
            if let choice = choices.first(where: \.isSelected), !(self.choices.first(where: \.isSelected)?.id == choice.id) { select(choice) }
        case nil:
            break
        }
    }

    private static let defaults: [PreferenceSetting: Control] = [
        .streamingQuality: .choice(choices(Preferences.Quality.allCases, current: .original, rawValue: \.rawValue, title: \.title)),
        .remoteQuality: .choice(qualityChoices(current: nil, same: String(localized: "Same as at Home", comment: "Quality option that follows the quality at home"))),
        .cellularQuality: .choice(qualityChoices(current: nil, same: String(localized: "Same as Away from Home", comment: "Quality option that follows the quality away from home"))),
        .autoplayNextEpisode: .toggle(isOn: true),
        .upNextCountdown: .choice(Preferences.upNextCountdownChoices.map {
            SettingChoice(id: $0, title: PreferenceSetting.upNextCountdownTitle($0), isSelected: $0 == 10)
        }),
        .stillWatching: .choice(StillWatchingRule.choices.map { SettingChoice(id: $0, title: StillWatchingRule.label(for: $0), isSelected: $0 == StillWatchingRule.defaultLimit) }),
        .postPlaySuggestions: .toggle(isOn: true),
        .mergeDuplicateTitles: .toggle(isOn: true),
        .montagePreviews: .toggle(isOn: true),
        .rewindAfterBreak: .toggle(isOn: true),
        .originalFiles: .toggle(isOn: true),
        .instantStart: .toggle(isOn: true),
        .boostQuietSound: .toggle(isOn: true),
        .pictureFirst: .toggle(isOn: false),
        .cornerPlayback: .choice(choices(CornerPlayback.allCases, current: .button, rawValue: \.rawValue, title: \.title)),
        .skipIntro: .choice(choices(Preferences.SkipIntroMode.allCases, current: .button, rawValue: \.rawValue, title: \.title)),
        .skipOutro: .choice(choices(Preferences.SkipOutroMode.allCases, current: .button, rawValue: \.rawValue, title: \.title)),
        .subtitleSize: .choice(choices(SubtitleSize.allCases, current: .standard, rawValue: \.rawValue, title: \.title)),
        .audioPassthrough: .choice(choices(AudioPassthrough.allCases, current: .automatic, rawValue: \.rawValue, title: \.title)),
        .skipBack: .choice(skipChoices(current: SkipRule.defaultSeconds)),
        .skipForward: .choice(skipChoices(current: SkipRule.defaultSeconds)),
        .holdLeft: .choice(holdChoices(current: .scan, forward: false)),
        .holdRight: .choice(holdChoices(current: .scan, forward: true)),
        .downloadQuality: .choice(DownloadQuality.allCases.map { SettingChoice(id: $0.rawValue, title: $0.title, isSelected: $0 == .high, detail: $0.detail) }),
        .libraryGrid: .choice([
            SettingChoice(id: 3, title: String(localized: "Standard", comment: "Poster size option"), isSelected: true),
            SettingChoice(id: 2, title: String(localized: "Large", comment: "Poster size option"), isSelected: false),
        ]),
        .downloadOverCellular: .toggle(isOn: false),
        .deleteWatchedDownloads: .toggle(isOn: false),
        .appearance: .choice(choices(Preferences.Appearance.allCases, current: .system, rawValue: \.rawValue, title: \.title)),
        .eyeComfort: .choice(choices(EyeComfort.Level.allCases, current: .off, rawValue: \.rawValue, title: \.title)),
        .eyeComfortEveningWarmth: .choice(percentChoices(.warmth, current: EyeComfort.Mix.standard(.evening).warmth)),
        .eyeComfortEveningBrightness: .choice(percentChoices(.brightness, current: EyeComfort.Mix.standard(.evening).brightness)),
        .eyeComfortBedtimeWarmth: .choice(percentChoices(.warmth, current: EyeComfort.Mix.standard(.bedtime).warmth)),
        .eyeComfortBedtimeBrightness: .choice(percentChoices(.brightness, current: EyeComfort.Mix.standard(.bedtime).brightness)),
        .eyeComfortPress: .choice(choices(EyeComfort.Press.allCases, current: .betweenLights, rawValue: \.rawValue, title: \.title)),
        .eyeComfortSleepTimer: .toggle(isOn: false),
        .eyeComfortHold: .toggle(isOn: true),
        .ratingReminderTiming: .choice(choices(RatingReminderTiming.allCases, current: .anHourLater, rawValue: \.rawValue, title: \.title)),
        .notifyRatingReminders: .toggle(isOn: true),
        .notifyNewEpisodes: .toggle(isOn: true),
        .notifyWatchlistArrivals: .toggle(isOn: true),
        .notifyWhileClosed: .toggle(isOn: true),
        .matchContent: .toggle(isOn: true),
        .notifyWeeklyRecap: .toggle(isOn: true),
        .notifyYearInReview: .toggle(isOn: true),
        .notifyDownloads: .toggle(isOn: true),
        .quietHours: .toggle(isOn: true),
        .preferLocalConnection: .toggle(isOn: true),
        .allowRelayConnection: .toggle(isOn: false),
        .translateAutomatically: .toggle(isOn: true),
    ]

    private static func qualityChoices(current: Preferences.Quality?, same: String) -> [SettingChoice] {
        [SettingChoice(id: Preferences.sameQuality, title: same, isSelected: current == nil)]
            + Preferences.Quality.allCases.map { SettingChoice(id: $0.rawValue, title: $0.title, isSelected: $0 == current) }
    }

    /// Automatic first, naming the language it lands on, then every language the device translates into by name. A
    /// choice's id is its place in the catalog plus one, so it survives a change in what the device offers.
    private static func translationLanguageChoices() -> [SettingChoice] {
        let available = TranslationLanguages.available
        let automatic = TranslationPreferences.automaticLanguage(available: available, preferred: TranslationPreferences.personalLanguages)
        let chosen = TranslationPreferences.chosenLanguage.flatMap { available.contains($0) ? $0 : nil }
        let languages = available
            .map { (identifier: $0, name: TranslationLanguages.name($0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { language in
                SettingChoice(id: (TranslationLanguages.catalog.firstIndex(of: language.identifier) ?? 0) + 1, title: language.name, isSelected: language.identifier == chosen)
            }
        return [SettingChoice(id: 0, title: TranslationCopy.automaticLanguage(TranslationLanguages.name(automatic)), isSelected: chosen == nil)] + languages
    }

    /// "Instant" for the countdown that skips the Up Next card, "10 Seconds" for the rest.
    package static func upNextCountdownTitle(_ seconds: Int) -> String {
        seconds == 0
            ? String(localized: "Instant", comment: "Up Next countdown option that starts the next episode as soon as the credits begin")
            : String(localized: "\(seconds) Seconds", comment: "Up Next countdown option, e.g. 10 Seconds")
    }

    private static func skipChoices(current: Int) -> [SettingChoice] {
        SkipRule.choices.map { SettingChoice(id: $0, title: SkipRule.label(for: $0), isSelected: $0 == current) }
    }

    private static func holdChoices(current: HoldAction, forward: Bool) -> [SettingChoice] {
        HoldAction.allCases.map { SettingChoice(id: $0.rawValue, title: $0.title(forward: forward), isSelected: $0 == current) }
    }

    private static func choices<Value: Equatable>(
        _ values: [Value],
        current: Value,
        rawValue: KeyPath<Value, Int>,
        title: KeyPath<Value, String>
    ) -> [SettingChoice] {
        values.map { SettingChoice(id: $0[keyPath: rawValue], title: $0[keyPath: title], isSelected: $0 == current) }
    }
}
