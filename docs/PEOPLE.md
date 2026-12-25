# People

The actor page a cast bubble opens, and the data behind it. The short answer: **Plex's own Discover person record**, keyed by the `tagKey` every modern Plex cast entry already carries, is the best source Crucible can use without a new licence, a new API key or a new host. It has the biography, dates, birthplace, social links, two large portraits and the full filmography with roles, and it is the same record Plex Web and the Plex apps show. A true multi-photo gallery needs either Wikimedia Commons (free, per-photo credit) or a licensed TMDB key; section 5 covers that line.

## Status

Built on 2026-12-11, free on every client; sections 1 to 8 are the research it rests on, and section 1 describes the app before it.

- **Core**: `PlexRole`/`PlexTag` decode `tagKey` and `filter` (crew carry them too); `catalogPerson`, `catalogPersonCredits` and `catalogPersonKnownFor` on `PlexTVHost.discover`; `PlexPersonDecoder` (tolerant, links https only); `PersonProfileStore` (memory and disk, profile 7 days, credits 1 day, in-flight coalescing, cleared on sign-out); `PersonPage` and `PersonPageLoader`, which joins credits to the server by guid tail (title and year as the fallback) and falls back to the server's titles without an account. `Grokipedia` names the Grokipedia page after the English Wikipedia article Plex links, and the loader asks `GrokipediaLookup` (a HEAD, answers kept for the session) beside the rest of the page, so a Grokipedia link, wearing its mark, takes the place of Wikipedia's when Grokipedia holds the page and Wikipedia shows only where it does not. The biography's credit keeps leading to the Wikipedia article on iPhone and iPad.
- **iPhone and iPad**: `PersonViewController` (hero, Known For, biography, facts, portraits, departments, filmography, In Your Library, the title's other people, source footer) and `PersonPortraitViewer`; on iOS 18 the page zooms out of the tapped cast bubble.
- **Apple TV**: `TVPersonViewController` with `TVPersonPortraitView`; a focused title's art takes the backdrop.
- **Linux**: `PersonScreen` on `DetailScreen`, with `PersonPortraitView`; up and down on any `PageView` now step row by row (`View.stacksFocusRows`), so a short department shelf is never skipped.
- **Demo**: the stand-in plex.tv answers the three person calls for the fictional cast and crew (`DemoLibrary+People.swift`); crew ids are per person, and `director=`/`writer=` filter the listings.
- Not built: the Trakt bridge and Open on Trakt, the Commons gallery (v2) and a search people row.

## 1. Today

Two different pages answer the same tap.

- A server title's cast bubble opens `PersonScreens.filmography` → `MediaGridViewController`: the person's titles **on this server**, in a grid, titled with their name. No biography, no dates, no face above 48 points, no career. Free.
- A Discover title's cast bubble opens `DiscoveryPersonViewController`: Trakt's person, with one 108×162 headshot, name, born line, biography and movie/show poster rails. Pro.
- Search has no people shelf on iOS, and Apple TV opens the same plain filmography grid (`Sources/CrucibleTV/Navigation/Screens+People.swift`).

The data is not the problem. `PlexRole` decodes `id`, `tag`, `role` and `thumb` and throws away the one field that unlocks the person: `tagKey`.

## 2. The field the app is missing

Plex's modern agents emit six attributes on every cast entry:

```json
{ "id": 465, "filter": "actor=465", "tag": "Harrison Ford",
  "tagKey": "5d7768245af944001f1f6354", "role": "Han Solo",
  "thumb": "https://metadata-static.plex.tv/9/people/9f23762f1c7bda50e0f9d7f68b1def60.jpg" }
```

`tagKey` is the person's Plex metadata id, the hex guid the server person page and the plex.tv Discover provider both use. The numeric `id` is only a server-local tag; it is not stable across servers and the Discover host rejects it. The app does not parse `tagKey` today (`Sources/CrucibleCore/Networking/APIModels.swift:709`), so every bubble starts from a name and a thumbnail.

Adding `tagKey` to `PlexRole` (and to `PlexTag`, which carries `Director`/`Writer` as names only) is the first line of the build.

## 3. What each source actually has

| Source | Identity | Biography and facts | Actor photographs | Filmography | Terms for a paid app |
| --- | --- | --- | --- | --- | --- |
| **Plex Discover** | `tagKey` | yes: summary, born, died, birthplace, knownFor, social links, credit counts | **2**: `avatar` and `coverPoster` (large) | yes, grouped by acting/production/writing, with roles | Plex account data; endpoint undocumented; Plex ToS is a personal, non-commercial licence |
| **Trakt** | trakt id, plus imdb/tmdb ids | yes: biography, birthday, birthplace, death, gender, homepage | **1** headshot | yes, movies and shows | API Use Policy allows free and paid apps, with attribution and caching (2026-10-20) |
| **TMDB** | person id | yes, localised; external ids | **dozens** of profiles plus tagged images | yes, combined credits | Commercial use requires a written agreement (API Terms, updated 2023-10-20) |
| **TheTVDB** | people id | birth, death, biography | 1 | TV-leaning | Commercial licence, or a $12/user/year subscriber key |
| **Wikidata** | QID | awards, nominations, family, education, height, official site | `P18`, usually one lead image | partial and uneven | CC0 |
| **Wikipedia** | article title | long biography in many languages | lead image | no | CC BY-SA 4.0, attribution required |
| **Wikimedia Commons** | category | no | **galleries**, per-file free licences | no | free licences; attribution and licence per file |
| **Fanart.tv** | — | no | **no person art** (movies, TV, music only) | no | CC BY-SA 3.0 API |
| **OMDb** | imdb id | no | no | no | CC BY-NC |
| **IMDb** | — | no public API | no | datasets only | no |

The decisive rows are Plex, Trakt and TMDB. Plex is the best free, exact source; Trakt is the only one already integrated and commercially clean; TMDB has the only real photo galleries but needs a commercial agreement.

## 4. Plex Discover people

### 4.1 The two calls

Both live on `discover.provider.plex.tv`, the host the app already uses for the Plex catalogue and watchlist (`PlexTVHost.discover`), and both take the viewer's plex.tv token, not a Plex Media Server token.

```http
GET /library/people/{tagKey}
Accept: application/json
X-Plex-Token: <ServerBootstrap.plexTVToken>
```

```http
GET /library/people/{tagKey}/credits
Accept: application/json
X-Plex-Token: <ServerBootstrap.plexTVToken>
```

The profile returns `MediaContainer.Metadata[0]` with:

- `title`, `summary`, `thumb`
- `bornAt`, `diedAt`, `birthPlace`, `knownFor`
- `slug` (the `watch.plex.tv/person/{slug}` page)
- `Image[]`: `{ type: "avatar" | "coverPoster", url, alt }` — two different large portraits
- `CreditType[]`: `{ type: "actor" | "producer" | "writer" | "director", count, title }`
- `External[]`: social handles, rendered on Plex's own page as the Instagram/X/Facebook row

The credits answer is `MediaContainer.CreditGroup[]`:

```json
{ "title": "Actor", "type": "actor", "Credit": [
  { "order": 1, "role": "Han Solo", "Metadata": {
      "title": "Star Wars", "year": 1977, "type": "movie",
      "ratingKey": "5d7768295af944001f1f7477",
      "thumb": "https://image.tmdb.org/t/p/original/…jpg",
      "art": "https://image.tmdb.org/t/p/original/…jpg",
      "originallyAvailableAt": "1977-05-25", "slug": "star-wars-1977"
  } }
] }
```

### 4.2 The traps, all measured

- **Only `tagKey` works here.** The numeric PMS tag id returns `404 "Invalid value provided for metadataId!"`. A person with no `tagKey` (legacy agents, Personal Media) has no profile; keep the local filmography fallback.
- **An unknown person is `200` with `totalSize: 0`, not `404`.** Treat an empty container as "no profile", not as a failure.
- **`/credits` requires the token.** It answers `401` without one where the profile used to answer `200`; both need the plex.tv account token. A Plex Home profile's plex.tv token should be tested on a real managed user before shipping.
- **`Accept: application/json` is required** or the answer is XML. `PlexHeaders.allHeaders` already sends it.
- **The profiles are two images, not a gallery.** `avatar` is the portrait; `coverPoster` is a second person asset, not a film poster. Both are large enough for a phone hero and a television still, not for a ten-photo pager.
- **The image URLs are access-controlled.** `metadata-static.plex.tv/...` answers `403` to a plain curl. The app already renders absolute Plex URLs through the server's photo transcoder (`ImageLoader` passes the URL as `url=` to `/photo/:/transcode`), which fetches the image with the server's access; use that path, not a direct download.
- **Credits carry no guid.** A credit's `Metadata` has a bare `ratingKey` (the tail of `plex://movie/<tail>`), no `Guid` array. Join a credit to the library by the guid tail, then filter by type; do not model a full `guid` field that will always be empty.
- **The profile's `CreditType` counts and the credits groups' counts disagree.** Plex's own sample says actor 239 in the profile while the credits list is shorter or longer depending on grouping. Use the credits group's own count on the filmography tab; use `CreditType` only for the facts line.
- **The biography is English only.** Plex has no localized person summaries; the app ships eleven languages, so the page must label the biography's source and language rather than pretend it is localized.
- **The biography ends with its Wikipedia attribution.** "Description above from the Wikipedia article X, licensed under CC-BY-SA…" is part of the text. If the page collapses the bio, the expanded state (or the footer) must keep that sentence; do not strip it.

### 4.3 The models

```swift
package struct PlexPersonProfile: Sendable, Decodable {
    package let tagKey: String
    package let name: String
    package let biography: String?
    package let bornAt: Date?
    package let diedAt: Date?
    package let birthplace: String?
    package let knownFor: String?
    package let avatarPath: String?
    package let coverPosterPath: String?
    package let links: [PlexPersonLink]
    package let creditTypes: [PlexCreditType]
}

package struct PlexPersonCredit: Sendable, Hashable {
    package let group: String        // "Actor", "Producer", "Writer"
    package let role: String?
    package let title: String
    package let year: Int?
    package let kind: String         // movie, show
    package let plexGuidTail: String
    package let thumbPath: String?
    package let backdropPath: String?
}
```

Decode `Image[]` tolerantly (`type`, `url`, `alt`), keep the first `avatar` and `coverPoster`, and keep `External[]` ordered as sent. The profile store keys on `tagKey`; credits key on the same id.

## 5. The licensing line

This is the part that decides the source, not the JSON.

- **TMDB** is the best actor-data product on the market: `person/{id}`, `person/{id}/images` (dozens of profiles, up to 3000 px), `person/{id}/tagged_images`, `combined_credits`, `external_ids`, `translations`. Its API Terms (updated 20 October 2023) say commercial use, including "charging users a fee for Your Application… that includes some form of integration with… TMDB Content", requires a separate written agreement with TMDB. The free key is for non-commercial use. Crucible Pro makes the app commercial, so TMDB is not available without an agreement, which is the line already recorded in `docs/INTEGRATIONS.md`. If the page needs the best galleries and localized biographies, email TMDB sales and treat it as a paid integration; do not ship a developer key behind Pro.
- **Trakt** explicitly allows free and paid apps, including subscriptions and lifetime purchases, under its API Use Policy, with the "Crucible uses Trakt but is not endorsed or certified by Trakt" credit, cached images and no hotlinking. The app already meets all of that.
- **Plex** has no published licence for the Discover person endpoint. The Plex ToS grants a personal, non-commercial licence to the Plex Solution, and the app already lives with that for the watchlist and catalogue. The person endpoint is undocumented and can change or be blocked; build it as best-effort, cache the answer, and keep a local fallback. It is the same trust boundary the watchlist already uses, not a new one.
- **Wikimedia Commons** photos are free-licensed (CC0, CC BY, CC BY-SA, public domain) but each file has its own licence and author. Commercial use is allowed; attribution and the licence must be shown, and non-free files (fair-use film stills and the like) must be filtered out. Personality rights still apply; do not imply endorsement.
- **Wikipedia** text is CC BY-SA 4.0: attribution and a link to the article and licence are required.
- **Wikidata** is CC0: no attribution required, though it is good practice.

The safe stack today is Plex for the profile, Trakt for the fallback and discovery, Commons for extra photos, and TMDB only after a signed agreement.

## 6. Mapping every bubble

| Entry point | What the app already has | How the profile is reached | Fallback |
| --- | --- | --- | --- |
| Server title, cast | `PlexRole.tag`, `role`, `thumb` | Add `tagKey` to `PlexRole`; fetch the profile directly | Local filmography grid when `tagKey` is absent |
| Server title, director/writer | `PlexTag.tag` only | Extend `PlexTag` with tolerant `tagKey`/`thumb`/`id`; crew entries become profile-capable | Name-only crew stays a label |
| Discover title, cast | `DiscoveryCastMember.id` (Trakt), name, character | If Trakt's person has an imdb/tmdb id, search Plex people by name and confirm by the title's credits; cache the mapping | Current `DiscoveryPersonViewController` |
| Plex search, people row | Directory with `tagKey` | Open the profile directly | — |
| Apple TV cast | `PlexRole` | Same store, new TV screen | Current filmography grid |

The Trakt bridge is optional. The first release can keep the Trakt page for discovery titles and make only the server cast rich; that already covers the bubble the user taps on a library title.

## 7. The page

A person is not a title, so the page should not be another poster grid. It should feel like a magazine profile: one enormous portrait, the career as cinema, and the facts kept quiet.

### 7.1 The shape

1. **Hero: the face.**
   Full-bleed portrait, 4:5 on phone and a tall editorial column on iPad. The `avatar` fills the frame; the `coverPoster` sits behind it, blurred and darkened, so the portrait separates from the canvas. A bottom gradient into `Theme.Color.canvas`, a top scrim for the status bar. The name in the display face, the role line ("Actor · 239 credits") in an amber eyebrow, the born line under it. The portrait is the one thing at full contrast; everything else recedes.
   Tapping the portrait opens a full-screen viewer with the `avatar` and `coverPoster`, pinch to zoom, swipe down to dismiss. This is the "big view" the source can honestly support.
   On Apple TV the same portrait runs full-screen with a very slow Ken Burns push, disabled by Reduce Motion.

2. **Known For: the cinema wall.**
   A rail of the five to ten titles Plex orders first, each a 16:9 backdrop with the title, year and the character name, edge-to-edge, the first card wide enough to bleed off the screen. The actor's face is not in these images; their work is. This is where the career feels large.
   Tap opens the title page; long press keeps the existing title menu.

3. **Biography.**
   `Theme.readableWidth`, body text, four lines with More. The expanded state keeps the Wikipedia attribution sentence. If the user's language is not English and a Wikipedia extract exists in it, show the localized extract first with a "Read on Wikipedia" link; the Plex text stays as the fallback. (This is a v2 nicety; the first release shows Plex's text and labels it.)

4. **Facts, quietly.**
   Born, died, age, birthplace, known for, credit counts by role. Two columns of label/value rows, no boxes. Social buttons as glass circles with the existing `BrandMark` where possible: Instagram, X, Facebook, official site. When Wikidata has been matched (v2), add the pieces Plex does not carry: awards and nominations as a short laurel strip, height, spouse and education only when the source is confident. No guesswork in a facts block.

5. **Portraits.**
   Without Commons: an "Official portraits" pair, the `avatar` and `coverPoster` as two large 3:4 cards with a caption naming the source. Do not invent a gallery of one image repeated at different crops.
   With Commons (v2): a full-bleed pager of four to ten free photos, each with a small credit line, a "See all N photos" grid, and a viewer that shows author, licence and the Commons file page. Only free licences, never a fair-use still; a photo that cannot be credited is not shown.

6. **Filmography.**
   Segmented control from `CreditType`/`CreditGroup`: Acting, Directing, Writing, Production. Year-grouped rows, newest first, each with a 96×54 backdrop or a 2:3 poster, the title, the character or job, the year and an amber **On your server** badge. A row opens the same title page every other surface opens. Long careers get a search field and "Show all"; the first screen shows the most recent 30.
   The filmography is the proof the page is real: the bubble said "this person is in this film", the page says "here is the whole career".

7. **In your library.**
   A poster rail of the credits the server actually has, with resume progress and the existing download state. When there are none, one line says so and the top three Known For titles offer Seerr requests; the page never dead-ends.

8. **More people from this title.**
   The co-stars of the title the user came from, as the same bubbles. Tapping one pushes another profile without going back. This turns the page into a way to browse a cast, which is the actual behaviour the bubble invites.

9. **Footer.**
   "Person data from Plex" and, where used, "Photos from Wikimedia Commons contributors, under their licences." This is the only place the page needs a credit line; keep it out of the hero.

### 7.2 The look

- Crucible's canvas, amber and display type. Trakt purple stays on the Trakt tab; a person page is not a Trakt surface.
- One strong colour per view, the portrait's own. No gradient overlays on the face.
- Big type: the name at 34–40 on phone, 52–64 on iPad, the section titles at the existing section-header size. Numbers (credits, years) in the rounded design, as the stats screens do.
- Artwork corners follow the existing poster radius; the hero is square to the screen, the portrait cards are rounded.
- Motion: the hero parallaxes at half scroll speed, the portrait fades in over the blurred cover, the filmography art crossfades. Reduce Motion removes the parallax and the Ken Burns; nothing bounces.
- Light mode: the blurred cover becomes a light wash, the scrims turn to the canvas colour, the amber stays. The page must not assume dark.

### 7.3 iPad, Apple TV, accessibility

- **iPad**: the hero stays full-bleed, the bio and facts become a two-column editorial spread under it, the filmography uses the room's wider rows and shows more backdrop. No phone layout stretched; the hero's portrait column gets a max height so the fold lands on the name.
- **Apple TV**: a full-screen portrait with the name and role line, focus moving into the Known For cards; the focused title's backdrop takes the screen behind the row; filmography is a focusable list with the focused row's art large in the second column. The same core store, a separate `TVPersonViewController`; do not reuse the phone cells.
- **Accessibility**: one hero element with a label ("Harrison Ford, actor, born 13 July 1942"), the portrait viewer labelled, filmography rows read as one sentence, badges not colour-only. Minimum 44-point controls, Dynamic Type everywhere, no text under 11 points, captions on photography at 4.5:1 contrast.
- **Loading**: the page opens at once with what the bubble had (name, character, thumb) and fills; the hero skeleton is the blurred thumb, never a spinner. The profile and credits load in parallel; a failed profile leaves the bio and facts out and keeps the Known For and filmography if credits arrived.

### 7.4 What the design is honest about

Plex gives two photographs. A page cannot promise a photo magazine with two images, so the design makes the films the large visuals and treats the portraits as the opening and the second view. Commons or TMDB is the only way to add a real People gallery; the page should ship without faking one.

## 8. Caching, freshness, failure

- Profile: disk, keyed by `tagKey` (and the Plex account), seven days. Credits: one day. The person and their career do not change hourly.
- In-memory cache per viewer; a pull to refresh re-reads the profile and credits together. The page never blocks on a refresh.
- If the profile is empty: keep the name, thumb and role from the bubble, show the local filmography and the "Nothing in your libraries" empty state, and offer Trakt when connected.
- If the plex.tv token is gone: the page is the current local filmography, not an error.
- If Plex changes the undocumented endpoint: the same store falls back to Trakt's person (bio, one headshot, movies/shows) and the local credits; the page keeps its shape with less data.
- Images: through `ImageLoader` at 1200 px for the hero, 720 for the portrait cards and known-for art, 320 for rows; all through the existing disk cache, never a direct `metadata-static` download.
- Prefetch on the cast bubble's press: the profile only, not the credits. The page's own load then shares the in-flight request.

## 9. Build plan

1. **Core**
   - `PlexRole.tagKey`, `PlexTag.tagKey` with tolerant decoding; fixtures from real PMS rows.
   - `PlexEndpoint.catalogPerson(key:)` and `.catalogPersonCredits(key:)` on `PlexTVHost.discover`, both `isPlexTV`.
   - `PlexPersonProfile`, `PlexPersonCredit`, `PlexPersonLink`, `PlexCreditType` decoders, including the empty-container case.
   - `PersonProfileStore` with the two caches, in-flight coalescing and a `LibraryIndex` join on the guid tail.
   - Resolve for the Trakt bridge behind the existing `DiscoveryStore`; do not block the first release on it.

2. **iPhone and iPad**
   - `PersonProfileViewController` with the hero, known-for rail, bio, facts, portraits, filmography and library rail.
   - Hero transition from `CastCell` into the page (the avatar expands into the portrait); a plain present when Reduce Motion is on.
   - `PersonPortraitViewerViewController` for the two portraits.

3. **Entry points**
   - `MediaDetailViewController` cast selection: if `tagKey` is present, open the profile; else the existing filmography.
   - Crew entries after `PlexTag` gains `tagKey`.
   - Apple TV `TVPersonViewController`, wired from `TVDetailPersonCell`.
   - Search people row if and when iOS search gains one.

4. **Fallback and bridge**
   - `DiscoveryPersonViewController` stays for Trakt-only people; if a Trakt person resolves to a Plex person, push the new page.
   - The profile page itself offers "Open on Trakt" when connected.

5. **Gallery, v2**
   - Resolve the person to Wikipedia/Wikidata (name + birth year + the tapped title's cast as disambiguators), read `P373`, list the Commons category, filter free licences, cache the chosen files and their credits.
   - Only show the section when there are at least three usable photos; otherwise hide it.
   - A full-screen viewer with author, licence and the file page.

6. **Demo, tests, strings**
   - `DemoRouter` answers `/library/people/{tagKey}` and `/credits` with fictional actors from the demo catalogue, so App Review and screenshots never need a real Plex account.
   - Unit tests: decoding, empty container, guid-tail join, cache expiry, fallback.
   - UI tests: tap a bubble → profile → known-for title; back; VoiceOver labels; iPad split width; Reduce Motion.
   - All new copy through `Localization/Localizable.xcstrings`; the biography stays as Plex sends it.

## 10. Decisions

- **Free or Pro?** Decided: free. The Trakt person page is Pro. The Plex profile costs no third-party quota and is the same data the viewer's own Plex account already licenses; making it free is a stronger everyday feature, and Pro can keep the Trakt-only people and the extra gallery. Decide before the copy is written.
- **Commons in v1?** It is the only way to make a real photo gallery, but the matching and licensing UI add a second project. The Plex page is already a strong page; Commons is a v2.
- **TMDB?** Only with a written commercial agreement. If that happens, TMDB images replace the Plex portraits and the Commons gallery in one move, and the page can localize its biography.
- **Crew profiles?** Done. Extending `PlexTag` is cheap and makes directors and writers first-class; do it if the cast rail keeps crew first.

## 11. Sources

- Plex person endpoint and credits shape: measured Plex surface notes (plxnative `docs/pms-api.md`, 2026-07-29 / 2026-09-06) and the Plex forum's live person XML sample.
- Plex ToS (revised 2025-10-30), personal, non-commercial licence.
- Plex Discover Credits support page: image, biography, social links, libraries, known for, filmography.
- TMDB API Terms of Use (updated 2023-10-20), commercial use and attribution; TMDB person, person images and combined credits reference; TMDB rate limits (~40 req/s, `429`).
- Trakt API Use Policy (paid apps allowed), Images guide (cache, no hotlinking) and People endpoints.
- TheTVDB API and data licensing (commercial licence or $12/user/year subscriber key).
- Wikimedia Commons licensing, Wikimedia attribution guidance, Wikidata `P18`/`P373`, Wikipedia REST API.
- Fanart.tv API (movie, TV and music art only).
- Crucible: `Sources/CrucibleCore/Networking/APIModels.swift` (`PlexRole`), `Sources/Crucible/People/PersonScreens.swift`, `Sources/Crucible/Discovery/DiscoveryPersonViewController.swift`, `Sources/CrucibleDesign/Imaging/ImageLoader.swift`, `docs/DISCOVERY.md`, `docs/TRAKT.md`.
