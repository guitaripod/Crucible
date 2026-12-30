# Marketing 2.22.0

The release that finds a title from what someone remembers of it, and that is easy on the eyes at night. The story for
the listing: "Search for what you remember", then Eye Comfort. It follows 2.21.0 (in review since 2026-12-25); the version number is a working one until the release starts.

## What it says, and where it is true

| Claim | Where the build does it |
| --- | --- |
| A scene, a plot or half a title finds the movie or episode, with one sentence on why | `SearchFinder`, `SearchLoader`; `server/src/find.rs`, `POST /crucible/v1/find` |
| Play Scene starts it there | `CompanionFound.Moment`; the server's spoken lines in `dialogue.rs` |
| A title the server lacks is named, and Seerr can fetch it | `CompanionFound.Outside` |
| Searching this way is free, on iPhone, iPad, Mac, Apple TV and Linux | no `ProFeature` guards it; playing the scene needs Pro after the free week |
| Playing is free for 7 days, then needs Crucible Pro; a monthly plan; a lower lifetime price for earlier copies | `ProAccess.requestPlayback`, `ProWeek`, `ProOffer.listed`, `EarlyCopy`; `docs/pricing.md` |
| Needs Crucible Server 0.17.0 and a model on the viewer's own network, never a hosted one | `find` in `GET /crucible/v1/hello`; `server/README.md`, Search in your own words |
| Eye Comfort: a warm, dimmer light over the whole app and its video, mild in Evening and very dark in Bedtime, one press apart | `EyeComfort`, `EyeComfortLightView`; no `ProFeature` guards it |
| Hold Play/Pause anywhere on Apple TV to switch, left and right for the light, up and down for its brightness | the tvOS switch, `tv/UITests/EyeComfortTests` |
| Each light keeps its own warmth and brightness; Bedtime can come on with the Sleep Timer | `EyeComfort.Mix` in `Preferences`, `EyeComfort.sleepTimerWasSet` |
| Hold a library's buttons or Home's rows and drag them into order; more ways to sort; tile size | `Features/Arrange`, `Features/Sorting`, Settings › Appearance |

Crucible Server 0.17.0 goes out before or with the app: a paired 0.16.0 answers `find: false`, and search then behaves
as it did.

## Listing (staged)

- `store/metadata/{ios,tvos}/version/2.22.0/`: description, promotional text and What's New in 24 locales. The
  name, subtitle, keywords and search pictures are new too, and why is in `docs/aso-2026-12.md`. Search leads the description, Spoilers & Scores and share links replace the old Spoiler Shield line, and the
  Pro and privacy paragraphs are shorter to stay within 4,000 characters.
- Eye Comfort has a section of its own in the description, third after search and Essentials, the second half of the
  promotional text and the second paragraph of What's New, worded for the remote on Apple TV. The end of the first
  paragraph, "Both stay off until you connect them" (Private by design says it too) and the Year in Review poster (the
  Pro paragraph names it) made room for it.
- Not in it, for room: the fight card, subtitles made in the viewer's language, Clips and the source of the Essentials
  guides; all are on the site.

## Pictures

Every set was taken again on 2026-12-30, when Discover had taken Downloads' place in the tab bar. How a whole set is taken:

- `SHOT_SCRIPT=store LAUNCH_ENV=CRUCIBLE_ONLY=15-what-to-watch,07-stats` takes only the screens named, so a language's
  iPhone set or one position of the Duo is two minutes instead of ten. `02b-library-settled` is the header's phone.
- `mac-run.sh`, `shoot-ipad.sh` and the Apple TV run (`tv_set.py` says how) give the app a time zone in which it is
  between nine and ten in the morning (`marketing/shots/morning-zone.sh`), so Live TV's guide and Watch History read as a day whenever they are taken.
- The server is called Nimbus and has no update waiting (`MOCK_SERVER_NAME`, `MOCK_NO_UPDATE`); the built-in demo's
  update is hidden by `CRUCIBLE_DEMO_UP_TO_DATE=1`.
- Build once, then `SKIP_BUILD=1` for each language, and `APP_LOCALE` with `APP_LANGUAGE`, or the dates and numbers stay American.

- `SHOT_SCRIPT=store LAUNCH_ENV=CRUCIBLE_FIND=picture marketing/shots/run.sh` takes the phone set with the search
  (`20-own-words`) and Spoilers & Scores (`21b-covered-episodes`); `SHOT_SCRIPT=words` takes those two alone.
  `marketing/shots/compose.sh` makes the README's banner of them.
- iPad: `marketing/store/shoot-ipad.sh`, in landscape; the shots harness only gets the iPad upright.
- Apple TV: `tv/scripts/tv.sh mock-up`, then `tv.sh uitest -only SearchTests/testPictureOfASearchInOwnWords`.
- Eye Comfort: `SHOT_SCRIPT=eyecomfort marketing/shots/run.sh` takes its page in both lights (`22-eye-comfort`) and one
  still moment of a film without a light, in Evening and in Bedtime (`23-film`, `23b`, `23c`). The film holds no words, so
  the iPhone panel is composed from the English captures in every language (`wordless` in `captions.json`). iPad:
  `IPadStoreShots/testCapturesEyeComfort`. Apple TV: `EyeComfortTests/testPicturesOfBothLightsOverAFilm`; for three
  pictures that differ in nothing but the light, serve the mock a `clip.mp4` made of one frame.
- Eye Comfort takes the fight card's panel on iPhone and Apple TV, the library grid's on iPad and iPhone Duo.
- The site shows them framed at midgarcorp.cc/crucible. The search in one's own words is not in the store's panels yet:
  it would take the place of the older search panel (`05b-search-request`), which it does better.
