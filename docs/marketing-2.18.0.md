# Marketing 2.18.0

2.18.0 is the release that puts fight night's whole card on the page and makes Crucible Server a one-scan setup.
Nothing here has been sent to App Store Connect: the listing text, the store art and this note are staged in the
repository, and the list at the end says what each of them waits on.

## What the release says, and where it is true

| Claim in the listing or What's New | Where the build does it |
| --- | --- |
| A researched sports event shows its main card and prelims: every bout with both fighters' photo, record, rank and flag, the main event on top | iPhone and iPad `FightCardViews`, `MediaDetailScreen` (937af65a); Apple TV `TVDetailViewController+FightCard`, `TVFightBoutCard` (d538c2ff); Linux (82b42bbc); the wording is one Core sheet, `FightCardSheet` |
| A bout opens its tale of the tape | `TaleOfTheTapeView`: a sheet on iPhone and iPad, a broadcast layout on Apple TV with a fighter at each side and the measures between (d538c2ff) |
| The card comes from the free Crucible Server | `GET /sports/items/{key}/card`, crucible-server 0.9.0 (f6bde5f3); the apps ask only a paired server |
| Crucible Server sets up with one scan, nothing to type and nothing to choose | crucible-server 0.12.0 and `CompanionSetup` (a09c08bb): the server shows its code before anyone has signed in, and Crucible on the Plex owner's iPhone or iPad signs it in to Plex and pairs in the same exchange |
| Cards on Home, on a show's page and on an unnamed video show the way there | `ServerInvite`, `ServerInviteLedger` (2837ae9a); on Apple TV the show and video pages (d538c2ff). Only the Plex server's owner sees one, only while no server is paired, and Not Now puts each away for good |
| On iPhone, the sidebar opens from every tab | 91a69af5 |

Not claimed: a fight card without Crucible Server, and real promotions by name. The store art shows the mock
library's invented "Apex 41" night; no real fighter, photo or promotion's mark appears in it.

The demo shows both without a server, which is also how App Review can see them: its library has a Sports section
with the "Apex 41" night and its card on every platform, the tour has a "See a fight card" step, and on iPhone the
tour's "Open the sidebar" step opens the sidebar with the demo's Crucible Server in it and its page behind it.

Both headline claims need a Crucible Server release before they are true for anyone but me: the latest published
server is 0.8.0, the fight card endpoint arrived in 0.9.0 and the one-scan setup in 0.12.0.

## Listing

- `store/metadata/ios/version/2.18.0/` and `store/metadata/tvos/version/2.18.0/`: description, What's New and
  promotional text in all 21 locales; keywords and URLs are carried from 2.17.0.
- The description was already at its 4,000 characters, so the fight card takes the place of one paragraph instead of
  being added: the fourth, "Pick up where you left off" (Home opening on a Resume hero), is now "Fight night, the
  whole card". Home keeps its own store panel ("Pick up where you left off") and its line in the Apple TV
  paragraph. Every locale stays at or under 4,000 characters (the longest, German, is 3,999).
- What's New is each platform's own: iPhone and iPad get the fight card, the one-scan setup with its invitations and
  the sidebar; Apple TV gets the fight card and the invitations.
- The fight terms follow the apps' own wording in each language. One fix came out of checking them: a fighter's
  record shared its key with Live TV's Record button and read as the verb in every translation (af80d83f).

## Store art

- iPhone, panel 3 is new: "The whole fight card", the fight night's page scrolled to its card, with the main event,
  the co-main and two more bouts in view. It takes the place of "Everything about a title", the plain detail page.
  Captioned in the 18 caption languages and shot in the 14 app languages the set is shot in
  (`SHOT_SCRIPT=fightcard` shoots this one screen; `SHOT_SCRIPT=store` shoots it with the rest). The English set was
  shot and composed whole, all ten panels; in the other languages only this panel was.
- Two faults in the shot harness came out of that whole run and are fixed: the scrubber's held touch went through an
  AXe 1.8 that sat first on the PATH and cannot open a session on Xcode 27's simulators, so the scrub panel came out
  without its scrubber (`mac-run.sh` now takes Homebrew's AXe), and the store script left the recap's player up over
  the Live TV guide.
- Apple TV, panel 2 is new: the fight night's page with the main event's card in focus, from
  `FightCardTests.testTheCardSitsUnderTheButtonsAndABoutOpensItsTaleOfTheTape` at 4K; it takes the place of the
  film detail page in `marketing/store/tv_set.py`. The other nine panels are unchanged in what they show.
- iPad 13-inch and iPhone Duo: carried unchanged. The fight card works on both; neither set gained a panel.
- README: a "Fight night" entry in What it does, and Crucible Server's paragraph names the card.

## Video

- "The sidebar, from every tab": 19 seconds, 1800 by 3200 at 60 frames a second, the iPhone in Apple's bezel over the
  store panels' backdrop. The demo's own library, so nothing in it is anyone's: the sidebar is swiped open over Home,
  goes to Movies, then to the Watchlist, opens again from the Search tab, scrolls to Crucible Server's card and ends
  on the server's page. `marketing/video/sidebar.sh take` records it and
  `sidebar.sh cut <out.mp4> 1.5:11.1 13.05:7.85` made this cut; the app runs twelve times slower than life while it
  is recorded (`MIDGAR_FILM_SLOW`), so the result repeats no frame, and both of preview-kit's gates (no frame the
  take cannot fill, no stall) pass. At eight times, one take in two failed the stall gate by a single frame.
- Filming it found a fault: with the Search tab in front the sidebar marked no row. It marks Search now.
- It is a film for a post or the site, not an App Preview: an App Preview is the bare screen at Apple's sizes.

## Waiting

- A Crucible Server release (0.12.0 is what master builds): without it no listing claim above reaches a user.
- A TestFlight build of 2.18.0.
- Applying the listing text (`asc metadata apply --version 2.18.0 --dir store/metadata/<train>` per platform) and
  uploading the store art (`scripts/asc-screenshots.py`); outside English the other nine panels of each language's
  iPhone set have to be shot again first (`SHOT_SCRIPT=store` per language), and the Apple TV set needs its other
  nine tests run at 4K.
- The two choices above that drop something to make room: the Home paragraph of the description, and the detail
  page panel on iPhone and Apple TV.
