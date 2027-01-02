# Marketing 3.0.0

The release that opens Crucible to everybody who runs a media server of their own. The story for the listing: "Plex, Jellyfin and Emby in one Home, your files as they are, and
playing is free for good". The number and the day are the founder's to name; until then this is the text it starts from.

## What it says, and where it is true

| Claim | Where the build does it |
| --- | --- |
| Plex, Jellyfin and Emby in one Home, one Continue Watching, one search; a title on two servers plays from the better copy | `ServerFleet`, `ServerSeat`, `JellyfinTranslator`, `EmbyDialect`; `ServerSignInTests` on iPhone and Apple TV against both |
| Keep in Step tells each server what was watched on the other | `Features/InStep`; `MoveHouseTests.testWhatWasWatchedHere…` |
| Move House takes what was watched, places, stars and lists to another server; the old one is only read | `Features/MoveHouse`; `MoveHouseTests` |
| MKV, DTS, TrueHD and Blu-ray subtitles open on the device with the picture untouched | `OriginalFiles`, `CrucibleEngine`; `docs/ORIGINAL_FILES.md` says on which devices it was seen |
| Downloads are the original file with every language and subtitle, and go on where they stopped | `DownloadedFile`, `DownloadManager`; seen on an iPad mini and in a simulator against Jellyfin and Emby |
| Scene search without Crucible Server, on a press, the first answer free | `SceneSearch`, `SceneOffer`; 40 of 47 remembered scenes |
| Watch Together in a FaceTime call, and in a group on a Jellyfin server | `CallLine`, `SyncPlayLine`; `docs/TOGETHER.md` |
| Shows, decades and genres as channels in the guide | `LibraryChannels`; `LibraryChannelsTests` |
| One link brings somebody to the sign-in of your server | `HouseInvite`, `InviteFlow`; `ServerSignInTests.testAnInvite…` |
| Siri, Shortcuts, Spotlight and the Action button resume, play a title by name, search and find a scene; a Control Center button resumes | `OutsideAsk`, `Sources/CrucibleIntents`; `OutsideTests` on iPhone and Apple TV, `IntentTests` |
| Continue Watching as a widget on the Home Screen and the Lock Screen, a tap plays (Pro) | `ContinueWatchingWidget`, `WidgetShelfKeeper`; `OutsideTests` |
| Playing is free with no end, and everybody gets one fresh week of Pro | `ProPolicy`, `ProWeek`; `FreeWeekTests`, `PlayerTests.testPlayingAfterTheProWeekStaysFree` |

## What it does not say

- **Live TV of an Emby server.** Emby gives it only with Emby Premiere, so nobody here has seen it work. It is in the app as a pre-alpha that is off until someone turns on Emby Live TV in Settings, Live TV.
- **Dolby Atmos.** The engine hands the sound on as the file has it, and no receiver was there to say what arrives.
- **Watching together on Linux without a Jellyfin server.** FaceTime is Apple's.

## Before it goes out

- One real FaceTime call between two people with two devices: simulators have no calls. Since 2027-01-02 the App ID has Group Activities and both App Store profiles carry `com.apple.developer.group-session`.
- **The widget gets its first App Group.** `com.guitaripod.crucible.widgets` has the App Groups capability, and its profile an empty list of them: `group.com.guitaripod.crucible` has to be ticked for it by hand on developer.apple.com (Identifiers, Crucible Widgets, App Groups, Edit), which no API key may do. Then mint "Crucible Widgets App Store 2026" again under the same name and put it into the vault. The iPhone and the Apple TV app have the group.
- **The archives come from the Mac itself** while it runs a point beta: a git worktree of this branch there, then `midgar ship crucible --platform tvos --version 3.0.0 --dir <worktree> --until build`, and the same for `ios`. It builds, signs and exports and uploads nothing; without `--until build` it goes on to the store. It links the package versions of `scripts/apple.resolved`, the ones every test ran with. The Apple TV archive was proved on 2 January 2027; the iPhone one stops at the widget's profile until the group is ticked.
- Say "Resume on Crucible" to Siri once on a real iPhone and a real Apple TV, and put the widget on a real Lock Screen: simulators answer through the same door, but nobody speaks to them.
- Original Files on the real Apple TV was seen on 2 January 2027 (Dolby Vision, TrueHD, disc and ASS subtitles, the next episode, leaving and coming back). Not seen yet: the television switching its own mode, as his has Match Content off, AirPlay from an iPad, and sound through a receiver.
- The site is ready and turns by itself: `src/data/landing-next/crucible.json` in Midgar's `web/midgarcorp` holds the page for 3.0 and replaces today's in the first build after the store has it (`LANDING_NEXT=crucible` shows it before). **The day 3.0 goes to App Review, set `submitted` there to true**: the privacy page then says what `docs/privacy-policy.txt` says, which the reviewer reads.
- App Review signs in to the Jellyfin project's public demo (`https://demo.jellyfin.org/stable`, account `demo`, no password); `ServerSignInTests/testThePublicDemoOfJellyfinOpensAndPlays` says whether it still answers. Run it on the morning of the submission.
- The day 3.0 is live, `/join*` joins the universal links in `services/crucible-link` (`APP_SITE_ASSOCIATION`) and that site's footer names Plex, Jellyfin and Emby. Not earlier: older versions would open on an invite and do nothing.
- The privacy label stays as it is: what scene search sends is what What to Watch sends.
- What master has and no 2.x has shipped by then (the clip editor, Mark for a Clip on the television, the new tabs under the Apple TV player) gets its lines in What's New.
- The listing in 24 languages is `store/metadata/{ios,tvos}/version/3.0.0/`, and the name and subtitle in `app-info`. What's New there is the text to send: below is where it began.

## Pictures

`marketing/shots/three.sh` takes every screen from the mock Plex server and a real Jellyfin server with the made-up library (`marketing/mock/jellyfin/README.md`), so nothing of his own
library is in them; `marketing/store/compose.py` sets them under the captions. Ten stories, the same on iPhone and iPad: all your servers in one Home, files as they are, a scene
by its words, watching together, the library as channels, the filler, Eye Comfort, What to Watch, downloads, what people say. Languages come from `APP_LANGUAGE`; Russian, Turkish,
Indonesian and Vietnamese put their captions over the English screens.

- The simulator cannot open a file itself, so the picture of Original Files is played by the server's converter there and its panel is filled in as a device fills it.
- An iPad simulator is made ready first with `marketing/shots/turn-ipad.sh`: a new one starts in Windowed Apps, whose handle then lies in every picture, and it stands upright.
- Two runs at once need a Jellyfin server each, and a run never survives a change of the scripts under it: copy the tree first.

## Listing

Name (25 of 30), as the plan for 3.0 has it (`roadmap/proposals/crucible-3-2027-01-01.md` in Midgar, 8). `docs/aso-2026-12.md` judges the December name first, 28 days after 2.22.0:

    Crucible: Plex & Jellyfin

Subtitle (28 of 30):

    Emby and media server player

Keywords (99 of 100), without a word of either:

    client,video,mkv,nas,movies,tv shows,anime,streaming,skip intro,filler,offline,subtitles,4K,HDR,dts

Promotional text (155 of 170):

    New: Jellyfin and Emby beside Plex in one Home, MKV, DTS and TrueHD played as they are, films watched together over FaceTime, and playing is free for good.

### What's New

Playing from your server is free again, for good. Crucible Pro is now what I add on top, and everybody gets a fresh week of all of it from the first play.

Jellyfin and Emby: add them beside Plex or on their own. One Home, one Continue Watching, one search. Keep in Step tells each server what you watched on the other, and Move House takes what you watched, your stars and your lists to a new one.

Original Files: MKV, DTS, TrueHD and Blu-ray subtitles open on your device as they are. Your server converts nothing.

Downloads are the original file wherever your device can open it: every language, every subtitle, and several times faster, because your server only hands it out. One that was interrupted goes on where it stopped.

Watch Together: start a film for everyone, in a FaceTime call or in a group on a Jellyfin server. A pause is a pause for all, and joining is free.

Invite someone: one link opens Crucible at your server's sign-in, for everyone who watches with you.

Your library as channels: your shows, decades and genres in the TV guide, always on.

Ask for it: "Resume on Crucible" works with Siri, Shortcuts, the Action button and Control Center. And what you are watching is now a widget on your Home Screen and Lock Screen.

Search for a scene without Crucible Server: type what you remember and press Find the Scene. The first answer is free.

Fixed: downloads that were saved as MP4 would not play, and Picture in Picture could end the film when you left the app. On Jellyfin and Emby a jump lands where you dropped it.

### Description (3842 of 4,000)

Crucible is a native client for Plex, Jellyfin and Emby on iPhone, iPad, Mac and Apple TV, built to feel like part of the system. Playing from your server is free, for good.

ALL YOUR SERVERS, ONE HOME
Plex, Jellyfin and Emby side by side: one Home, one Continue Watching, one search. Keep in Step tells each server what you watched on the other, and Move House takes what you watched, your stars and your lists from one to another.

YOUR FILES AS THEY ARE
MKV, DTS, TrueHD and Blu-ray subtitles open right on your device, with the picture untouched. Your server sends the file and converts nothing. Downloads are the same file, with every language and subtitle in it.

SEARCH IN YOUR OWN WORDS
Type the scene you remember. Crucible finds the movie or episode and says why.

WATCH TOGETHER
Everyone at home on their own device, and a pause is a pause for all: in a FaceTime call, or in a group on your Jellyfin server. Joining is free.

YOUR LIBRARY AS TV
Your shows, decades and genres as channels in the TV guide, each always on, beside the tuner on your server, Plex's free channels and the playlists you add. Crucible brings no channels of its own.

SKIP WHAT DOESN'T MATTER
Essentials hides the anime-only episodes of long shows: Dragon Ball Super goes from 131 episodes to 110. Skip Intro, Recap and Credits, and every show can keep its own rules.

EASY ON THE EYES
Eye Comfort lays a warm, dimmer light over the app and its video. Scores, comments and episode details stay blurred until you want them.

WHAT TO WATCH
Say what you feel like and get picks from your own library, with a reason for each. Previously On recaps your last episodes before you press play.

TRAKT AND SEERR
Scrobble what you watch and read, react to and write the reviews on every title. Request what your server doesn't have and watch it arrive.

MADE FOR EACH SCREEN
A cinematic Home that follows focus on Apple TV. A sidebar, multiple windows and keyboard shortcuts on iPad and Mac. Scrub previews, Picture in Picture, downloads for the road and a widget that plays on iPhone and iPad. Siri and Shortcuts on all of them.

KNOW YOUR VIEWING
Watch History by day, Statistics with streaks and binges, and a Year in Review poster.

FREE, AND CRUCIBLE PRO
Playing, browsing, skips, search, trailers, Trakt, requests and Live TV are free with no end. Crucible Pro adds Original Files, several servers in one Home, channels from your library, scene search by Crucible's AI, starting a group, the Home Screen widget, What to Watch, Previously On, every comment on Trakt, unlimited downloads, full Statistics and Top Shelf. You get a week of all of it from your first play. Pay once, yearly or monthly for iPhone, iPad, Mac and Apple TV, with Family Sharing.

TRY IT WITHOUT A SERVER
Choose Try the demo on the welcome screen.

PRIVATE BY DESIGN
No sign-up, no ads, no tracking. Crucible talks to your servers, and to Trakt, Seerr or Crucible Server only once you connect them. What to Watch, Previously On and scene search send your words and what your library says about its titles to Crucible's AI, only when you ask.

OPEN SOURCE
Free software under GPL-3.0: https://github.com/guitaripod/Crucible

Crucible needs a Plex, Jellyfin or Emby server of your own. Plex asks for a Plex Pass or Remote Watch Pass to stream away from home. Crucible is an independent app, not made by, endorsed by or affiliated with Plex, Inc., the Jellyfin project, Emby LLC or Trakt; their names are theirs.

Crucible Pro Annual and Monthly: billed each year or month at the price shown in the app. The subscription renews automatically unless you cancel at least 24 hours before the end of the period. Manage it in your Apple Account settings.
Terms of Use (EULA): https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
Privacy Policy: https://midgarcorp.cc/crucible/privacy
