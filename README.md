# Crucible

A fast, native Plex client for iPhone, iPad and Apple TV, with a desktop client for Linux in [linux/](linux/README.md). Offline downloads,
Skip Intro, a mini player to browse while you watch, Picture-in-Picture, lock-screen controls and a sidebar swiped in over any tab on iPhone; a sidebar, windows and keyboard shortcuts on iPad; a
focus-driven Liquid Glass app on Apple TV.

**[Crucible for Plex on the App Store](https://apps.apple.com/us/app/crucible-for-plex/id6822066419)**: free on iPhone,
iPad and Apple TV. Crucible Pro (pay once or yearly; one purchase unlocks every device) adds What to Watch, Previously
On, every Trakt comment and member, unlimited downloads, full Statistics, the Year in Review poster, Top Shelf, Seerr
request management and Library Research. No server yet? Choose *Try the demo* on the welcome screen. The source is
GPL-3.0, and a build from source unlocks every Pro feature except What to Watch and Previously On, which use Crucible's
hosted model.

![Screenshots](screenshots.png)

## What it does

- **Playback**: direct play or HLS transcoding, Skip Intro and Credits (each show can skip its own way), Up Next at the credits, chapters, languages
  remembered per show, a sleep timer, Rewind After a Break, and a place kept through sleep and dropped streams.
- **Downloads**: movies and episodes (whole seasons with Pro) at five qualities, a real background HLS engine with a Live Activity,
  Wi-Fi only by default, and full offline playback with skips and resume.
- **Browse**: a Resume hero, Continue Watching, Up Next, collections, playlists, watchlist, cast filmographies,
  trailers, subtitle search and what your server is missing.
- **Search in your own words**: with Crucible Server paired, "Meredith's hair catches fire at the Christmas party" finds the
  episode, says why, plays it from the scene and shows more like it, on iPhone, iPad, Mac, Apple TV and Linux.
- **Live TV** (beta): one guide for Plex's free channels, the tuner on your Plex server (with recordings), and channel
  playlists you add (M3U with their XMLTV guides, duplicates merged), with search, favourites and channel up and down;
  a bare MPEG transport stream plays through an on-device relay on Apple and straight through mpv on Linux, where
  resting the pointer on an airing also asks your own model what the programme is. Crucible ships no channels.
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
- **Integrations**: Trakt (scrobbling, ratings, scores, and each title's community: reviews, replies, reactions, What
  People Say and members to follow) and Seerr, Overseerr or Jellyseerr requests.
- **Discover**: a tab of Trakt's charts, personal recommendations and search, in Trakt's own purple: a title's page
  with every score, cast, trailer and community, a Trakt watchlist, and a Seerr request with its seasons, progress and
  arrivals, all without leaving the tab.
- **For server owners**: Manage (Fix Match, Edit Details, artwork, refresh, delete), Stop Stream and the Server
  Dashboard, on every platform; a title the server's own conversion has no picture for can be marked incompatible,
  which leaves it out of Home, search and the libraries on every device of the server, and Settings › Incompatible
  Titles puts it back.
- **Built right**: Swift 6, programmatic UIKit, Dynamic Type, VoiceOver, Reduce Motion, Plex Home profiles and
  automatic best-route discovery, including Tailscale.

## Crucible Server

An optional companion for the computer that runs Plex ([server/README.md](server/README.md)). Pair it once and Crucible
gets skips from the files themselves, a Previously On recap, answers about what you're watching, and **Library
Research**: your own model looks up the videos in your Other Videos libraries (sports, adult films or anything else)
and gives them real titles, dates, people and posters in Plex, without touching the files, and can take it all back;
a fight night also gets its whole **fight card**, bout by bout, with a tale of the tape for each. It uses a model you run (llama-swap, Ollama or LM Studio) or a hosted one
with your own key.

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
