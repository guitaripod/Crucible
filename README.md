# Crucible

**Type the scene you remember. Crucible finds the episode and plays it from there.**

![On Apple TV, "map hidden in a lighthouse" is typed into search, the episode is found and it plays from that scene](docs/media/scene-search.webp)

[<img src="https://toolbox.marketingtools.apple.com/api/v2/badges/download-on-the-app-store/black/en-us?size=250x83" alt="Download on the App Store" height="50">](https://apps.apple.com/us/app/crucible-for-plex/id6822066419)

Crucible is a fast, native client for Plex, Jellyfin and Emby on iPhone, iPad, Mac and Apple TV, with a desktop client for
[Linux](linux/README.md). It puts every server you have into one Home, opens MKV, DTS and TrueHD files as they are, finds
scenes in your own words, skips filler, recaps and intros, turns your library into channels, downloads for offline, and
picks up on any screen at the second you left. No server yet? Choose *Try the demo* on the welcome screen.

**What it costs**: the download is free, and so is playing from your server, for good. Browsing, search, trailers, Trakt,
requests and Live TV from your tuner or a playlist are free too. Crucible Pro (once, yearly or monthly; one purchase unlocks
every device) adds Original Files, several servers in one Home, channels made from your library, scene search by
Crucible's AI, What to Watch, Previously On, every Trakt comment and member, unlimited downloads, full Statistics, the Year
in Review poster, Top Shelf, starting a group in Watch Together, Sidebar Shortcuts, Seerr request management and Library
Research, and everybody gets a week of it from their first play. The source is GPL-3.0, and a build from source unlocks every
Pro feature except those that use Crucible's hosted model: What to Watch, Previously On and its scene search.

![Screenshots](screenshots.png)

## What it does

- **Plex, Jellyfin and Emby**: one Home, one Continue Watching and one search over all of your servers; a title that is on
  two of them plays from the better copy. Keep in Step tells each server what you watched on the other, and Move House takes
  what you watched, where you stopped, your stars and your lists from one to another. The old server is only read.
- **Original Files**: Matroska, DTS, TrueHD and Blu-ray subtitles open on the iPhone, iPad, Mac or Apple TV itself, with the
  picture untouched and the server converting nothing. On Linux mpv has always done that.
- **Search in your own words**: "Meredith's hair catches fire at the Christmas party" finds the episode, says why and shows
  what else it could be, on iPhone, iPad, Mac, Apple TV and Linux. Crucible's AI works it out when you press for it; with
  Crucible Server paired a model on your own network does, for free, and the episode plays from the scene.
- **Watch Together**: everyone plays their own copy on their own device, and a pause is a pause for all. In a group on a
  Jellyfin server, with Jellyfin's own apps too and on Linux, or in a FaceTime call between Apple devices with titles of
  any server. Joining is free.
- **Playback**: Instant Start, scrub previews, direct play or HLS transcoding, Skip Intro, Recap and Credits (each show can
  skip its own way), Up Next at the credits with Rate & Comments beside it, chapters, languages remembered per show, a
  sleep timer, Rewind After a Break, a place kept through sleep and dropped streams, a mini player and Picture in Picture
  on iPhone and iPad, and Picture First (beta), a player where nothing covers the picture.
- **Eye Comfort**: a warm, dimmer light over the whole app and its video, mild for the evening or very heavy for falling
  asleep, one press apart; each keeps its own warmth and brightness, and on Apple TV holding Play/Pause anywhere switches.
- **Clips to share**: pause, press the scissors and a minute around the frame is there to cut: its two ends and the clip
  itself follow the finger frame by frame. One tap makes it fill a phone in TikTok, Reels or Shorts (9:16), a whole
  phone screen, a feed post or a square, aimed at the faces in the scene and placed with a pinch; it can take one of
  six looks, run slow or fast, zoom in slowly, and carry your words, the title or the subtitles, and it is saved to
  Photos or shared as an ordinary video, on iPhone and iPad. On Apple TV and Linux, Mark for a Clip sends the moment
  to Home on your iPhone or iPad, ready to cut.
- **Essentials**: hides the anime-only episodes of long shows, from the open dataset
  [Crucible Guides](https://github.com/guitaripod/crucible-guides); Dragon Ball Super goes from 131 episodes to 110.
- **Downloads**: movies and episodes (whole seasons with Pro), as the original file with every language and subtitle or smaller, in the background with a Live Activity,
  Wi-Fi only by default, and full offline playback with skips and resume.
- **Browse**: a Resume hero, Continue Watching, Up Next, Tonight I have (what finishes in the time you have), Clips,
  collections, playlists, watchlist, cast filmographies, trailers, subtitle search and what your server is missing, with
  Home's rows and each library's buttons in the order you drag them to.
- **The Apple TV player**: under the scrubber, Info with the synopsis, scores, when it ends, the formats, the stream as it
  plays and what your library knows; the episodes to jump to, on into the other seasons; chapters; titles like it; and the
  cast and crew with a page for each person. The bar above keeps to what you press, with the picture's settings in one button.
- **Montage Previews**: rest on a title (the pointer on Linux and iPad, focus on Apple TV, a held finger on iPhone) and its
  card plays a silent loop of scenes from it, only from what you have seen or its opening; moving scenes come with Crucible
  Server, stills without.
- **Live TV** (beta): one guide for Plex's free channels, the tuner on your Plex server (with recordings), and channel
  playlists you add (M3U with their XMLTV guides, duplicates merged), with search, favourites and channel up and down;
  a bare MPEG transport stream plays through an on-device relay on Apple and straight through mpv on Linux, where
  resting the pointer on an airing also asks your own model what the programme is. Crucible ships no channels.
- **Your library as channels**: films by decade and genre, shows by genre, and any show or collection you choose, each on
  the clock in the same guide with nothing to set up and nothing on your server to install. Every device shows the same
  thing at the same minute, a channel keeps no history and no resume points, and Watch from the Start turns what is on
  into an ordinary title.
- **Fight night**: with Crucible Server paired, a sports event's page carries its whole fight card: the main card and
  prelims, both fighters of every bout in their corners with photo, record, rank and flag, the main event billed on
  top, and a tale of the tape behind each bout, on iPhone, iPad, Apple TV and Linux.
- **Remember**: half-star ratings saved to Plex, Rate What You Watched, Watch History, Statistics, a Year in Review and
  share cards.
- **Spoilers & Scores**: scores, votes, your own stars, what people say, comments, synopses and an episode's title, story
  and picture can each be blurred always or until you have watched, everywhere they show, with one tap to see them and
  a different answer for any movie or show; Crucible Server keeps it the same on all of your devices.
- **Share**: every movie, show, season, episode, collection, playlist and watchlist has a page anyone can open in a
  browser; a share card's link brings your stars and your words along, and a link opened in Crucible lands on your own
  server's copy.
- **Integrations**: Jellyfin and Emby servers, Trakt (scrobbling, ratings, scores, and each title's community: reviews, replies, reactions, What
  People Say and members to follow) and Seerr, Overseerr or Jellyseerr requests.
- **Discover**: a tab of Trakt's charts, personal recommendations and search, in Trakt's own purple: a title's page
  with every score, cast, trailer and community, a Trakt watchlist, and a Seerr request with its seasons, progress and
  arrivals, all without leaving the tab.
- **For server owners**: Change Artwork in every title's menu, with each poster and background seen large before you pick it
  and, on iPhone, iPad and Linux, saved, copied or shared at full size,
  Manage (Fix Match, Edit Details, refresh, delete), Stop Stream and the Server
  Dashboard, on every platform; a title the server's own conversion has no picture for can be marked incompatible,
  which leaves it out of Home, search and the libraries on every device of the server, and Settings › Incompatible
  Titles puts it back.
- **Built right**: Swift 6, programmatic UIKit, Dynamic Type, VoiceOver, Reduce Motion, Plex Home profiles and
  automatic best-route discovery, including Tailscale.

## Crucible Server

An optional companion for the computer that runs Plex ([server/README.md](server/README.md)). Pair it once and Crucible
gets:

- **Search in your own words** by a model of your own, from your titles, their synopses and what is said in them, with the
  place in the film where the scene begins.
- **Previously On**, written from the episodes you've seen and never past them, and skips from the files themselves.
- **Subtitles in your language**, made on demand in about a minute.
- **Library Research**: real titles, dates, people and posters in Plex for the videos it has no agent for, without touching
  the files, all of it reversible; a fight night also gets its whole **fight card** with a tale of the tape for each bout.

It uses a model you run (llama-swap, Ollama or LM Studio) or a hosted one with your own key; search in your own words
only ever uses a model on your own network.

```sh
brew install guitaripod/tap/crucible-server     # macOS
yay -S crucible-server-bin                      # Arch Linux
crucible-server setup                           # asks nothing: scan the code it shows with Crucible and you're done
```

## Building

The iPhone app cross-compiles from Linux with Swift 6 and the iOS SDK, and installs over USB with
[xtool](https://github.com/xtool-org/xtool); [INSTALL.md](INSTALL.md) walks through it.

```sh
swift build --swift-sdk arm64-apple-ios --build-system native
./scripts/install-ios.sh
```

The Apple TV app needs a Mac with Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen); [tv/README.md](tv/README.md)
covers the simulator, UI tests and installing on an Apple TV.

## Architecture

One SwiftPM package. `CrucibleCore` (networking, models and every screen's rules, no UIKit) sits under
`CrucibleMedia` (playback), `CrucibleStats` (the watch-history store), `CrucibleDesign` (tokens, glass, images) and
the apps: `Crucible` (iPhone and iPad), `CrucibleTV`, their widget and Top Shelf extensions, and the Linux client.
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) has the module graph and the rules. Beyond Apple's frameworks it uses
[GRDB](https://github.com/groue/GRDB.swift) and my MidgarKit (plus swift-crypto on Linux); the server in `server/` is
Rust.
