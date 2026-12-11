# Discovery

The Discover tab answers one question: what should I watch next, and can I get it? Trakt supplies the taste, Seerr supplies the title. The tab is Trakt-powered and looks it: Trakt's purple rather than Crucible's amber, chart ranks, Trakt ratings and a shelf built from the viewer's own history, while every card still comes from Crucible's own card, chip and grid vocabulary.

The tab appears in the bar and in the sidebar as **Discover** (`discover`). It is open to everyone who connects Trakt; no Pro gate. Without Trakt it explains itself and offers Connect Trakt. Without Seerr the titles still open, and the request sheet explains how to connect Seerr. Downloads keeps its page but not its tab: a bar with five places holds Home, Discover, Library, You and Search, so Downloads opens from the sidebar and the You row, and its page is marked there while it is in front.

## 1. The feed

One screen, two kinds: **Movies** and **Shows**, switched with a pill at the top. A search button opens Trakt search and a refresh button reads the feed again; both are in the bar only while Trakt is connected. A filter button opens the filter sheet. The media switch, the genre chips, the filter badge and the top of the feed stay put while the shelves scroll.

A featured hero comes first: the top of Trakt's trending chart, with its backdrop, Trakt mark, rank, title, year, runtime, Trakt score, two lines of overview, and **Request** (or its Seerr state, or **Open in Crucible** when the library has it) plus **Watchlist** actions. Trakt's purple is the only strong colour, on the hero's eyebrow, the primary button, rank numerals and rating pills.

Below it, shelves in this order, each hidden when it has fewer than four titles after filtering:

| Shelf | Trakt route | Note |
| --- | --- | --- |
| For You | `/recommendations/movies\|shows` | Personal; hide with **Not Interested**, which takes the card off at once and leaves the rest of the feed where it is |
| Trending This Week | `/movies\|shows/trending` | watchers count |
| Popular Now | `/movies\|shows/popular` | |
| The Hot List | `/movies\|shows/hot` | Trakt's hotness |
| Most Anticipated | `/movies\|shows/anticipated` | list count |
| Streaming This Week | `/movies\|shows/streaming/weekly` | rank movement |
| Most Watched This Month | `/movies\|shows/watched/monthly` | |
| Most Played This Week | `/movies\|shows/played/weekly` | |
| Box Office | `/movies/boxoffice` | movies only |
| Most Collected | `/movies\|shows/collected/weekly` | |
| Most Favorited | `/movies\|shows/favorited/weekly` | |
| Because You Watched … | `/movies\|shows/:id/related` | source is the newest play in Trakt's history |

The feed is cached for five minutes per kind and filter set, survives leaving the tab, refreshes on pull and when it is older than five minutes on return. A failed refresh leaves the last feed on screen with a slim offline line; a first load failure shows the error and Retry. The first load shows poster skeletons, never a blank screen.

When Seerr has requests on their way, a slim strip under the media switch reads "2 requests on their way" and opens the Requests screen. It is absent otherwise.

## 2. Filters and search

The filter sheet narrows the feed locally and the search request remotely: genres, decade, minimum Trakt rating, runtime, language, country, and network for shows. Reset and Apply. The sheet is a list of sections with chips; the filter button carries a dot while any filter is on. Genre chips on the feed are the eight most-used genres for the kind plus **All**.

Search is its own screen, pushed from the feed's magnifier, with a search field in the navigation bar and Movies / Shows / Both scope. Queries are sent to `/search/movie,show` (exact match first, then broad) with the filter query items Trakt accepts: `genres`, `years`, `ratings`, `runtime`, `languages`, `countries`, `networks`, `certifications`. Results are a poster grid; typing is debounced 300 ms and an older answer never replaces a newer query. The empty state shows the kind's trending chart as a shelf and the viewer's recent searches (kept on device, cleared from the screen). No results says so in words, not a blank grid. Results page as the grid nears its end.

The see-all screen for a shelf is a grid of the same cards, with its chart's name, subtitle and rank numbers, pulls to refresh and pages to Trakt's page count. The hero shelf has no see-all.

## 3. Cards

A poster 2:3, hairline, rounded like every Crucible poster. Over it:

- a large rank numeral top-left, white with a purple outline, only on ranked shelves (`#1`, `#2`, …) and with the movement (`▲ 2`, `▼ 1`, `—`) where Trakt gives one;
- a Trakt rating pill bottom-left: a purple dot and `84%`, the same value the ratings strip shows;
- an availability badge top-right once known: **In Crucible** (Plex gold), **Requested**, **Downloading 62%**, **Ready** (green), **Declined**;
- a dark glass circle with a white **+** bottom-right when the title is not on the server and Seerr can take a request. It opens the request sheet without leaving the feed.

Below the poster: title in two lines, then `2024 · 2 h 8 m · Drama` for a movie or `2024 · HBO · Drama` for a show, whose network says more than one episode's length would. A long press offers Request (or its state), Add to Watchlist / Remove, Not Interested (For You only), Open on Trakt, Share, and Play on Plex when it is there. VoiceOver reads one sentence: "Dune: Part Two, 2024, 84 percent on Trakt, on your server".

Availability comes from Seerr: the media map when the viewer may read it, then per-title states for what is visible, cached for minutes and never blocking a card. A tap that would choose between the library page and the Trakt page asks Seerr by title again, past that cache (waiting at most a second and a half before the Trakt page opens and finds the library's copy itself; a second tap meanwhile does nothing, and a page whose screen was left is not pushed), and puts a title Seerr says arrived without naming a rating key to the server's own search, so a title that landed since the cache was written still opens its Plex page. Without Seerr a title's availability is resolved when its detail opens, by matching the server's own TMDB id.

## 4. The title page

A discovery title the library does not have opens Crucible's own `MediaDetailViewController` filled from Trakt: the same backdrop hero, scroll behaviour and navigation chrome as a server title's page, with **Request** in place of Play and the sections below filled from Trakt. A title the library has never reaches this page: the feed, search, browse, person and related taps ask where the title stands first, and a title on the server goes straight to Crucible's own Plex page, so the library page is never replaced by a Trakt-flavoured duplicate. Backdrop hero, title, meta line, genres and the Trakt score, then:

1. **Actions**: Request, or the state with its progress; **Open in Crucible** when the viewer's library has the title, which opens the Plex page. The Trakt watchlist toggles from the bookmark; More holds Open on Trakt, Share, Not Interested and the Trailer.
2. **Overview** and genres, with the title and story Trakt sends in the viewer's language when they differ from the original.
3. **Ratings**: Trakt, IMDb, TMDB, Rotten Tomatoes, Metacritic, Letterboxd and MyAnimeList from `/ratings?extended=all`, each labelled, with the Trakt distribution on tap.
4. **Cast**: the first ten people with headshots; tapping one opens a person page with biography and a filmography of movies and shows, marked where they are on the server.
5. **Community**: Trakt score, how many watch, play and list it, who is watching now, what people praise and criticise, and the top three comments; **See All** opens the existing comments screen on the Trakt subject. This reuses `TraktCommunityScreens`, including its Pro rules.
6. **Details**: runtime, certification, country, language, network, released or first aired, airs, status and studios, each row left out when Trakt has nothing.
7. **Where to Watch**: when Trakt grants Limited Access, streaming sources for the viewer's country with their marks and deep links. When the call is refused the section is absent, never an error.
8. **Also Known As**: the title's other names, in one horizontal chips row.
9. **Related on Trakt**: a rail of what Trakt relates, each opening its own title page (the Plex page when the library has it).

The page loads in parts: identity and actions first, then the rest as it arrives, each part hiding itself when Trakt has nothing. It has no hero of its own, no pull-to-refresh and no availability badge: the primary button and the bar item carry the request state, and Refresh in More (or ⌘R with a keyboard) reads the page again. A discovery show is a show-level page with cast, community, details, where to watch and related, but no season rail; the request sheet still lists its seasons.

## 5. Requesting

The request sheet is the existing Seerr flow for a title Plex has never seen. It reads `SeerrTitles.state(tmdbID:kind:)` and shows the poster, title, year, overview and state, with the state in Trakt's purple. On a phone it opens at the height of what it holds and follows it as seasons and notices arrive, so a movie's request is not half a screen of empty canvas; a long season list stops at the window's tallest sheet and scrolls.

- A movie: Request, or Requested / Approved / Downloading with progress / On Plex / Declined, and Withdraw for the viewer's own pending request.
- A show: a season for every season Seerr knows, its episode count and state, with missing seasons selected; **Request N Seasons**; a season the server has is not requestable; a partly available one says so. Partial requests off means all seasons together.
- **Add to Trakt Watchlist** is a switch, off by default; when on, a successful request also adds the title to the Trakt watchlist.
- No Seerr: explain, offer **Set Up Seerr** (the existing settings screen) and Watchlist.
- No permission: the same words the rest of the app uses.
- No TMDB id: look the title up in Seerr by name and year; if no unique match, explain instead of guessing.
- Duplicate, quota, blocklist, offline: `SeerrError`'s own words. The sheet never leaves a spinner behind.

A successful request updates every open discovery screen through `.seerrRequestsChanged` and shows a short confirmation. The card's plus becomes the request state.

## 6. Connecting

Without a Trakt account the tab is a full-height card: Trakt's mark, "Discover what to watch next", a line about charts, scores and the viewer's own history, and **Connect Trakt**, which presents the existing connect sheet and reloads the feed when it closes. This build without Trakt says so in the same place. A Trakt that signed out offers Connect Again.

## 7. Look and feel

Reuse Crucible's components, give them Trakt's clothes:

- `FilterChipsView` (an optional per-chip tint), `PosterCell` for simple rails, `MediaGridViewController` where a grid is enough, `SeerrTitleHeaderConfiguration`'s vocabulary, `TraktCommentCell`, `TraktPulseConfiguration`, `BrandMark.trakt`, `SkeletonCanvasView` and the theme's surfaces, spacing and Dynamic Type.
- Trakt purple `#6438D0`, the colour of the brand mark already in the app, for the tab's own accent: eyebrows, selected chips, rank outlines, the primary button, the rating dot and the tab while it is in front. The rest of the app keeps its amber.
- Rounded, dark, cinematic. Purple is never a wash: it marks one thing per view.
- Titles use the house fonts; numbers (ranks, scores) use the rounded design. Nothing below 11 points; everything scales.
- Trakt's logo only from the existing `BrandMark`; the tab icon is an SF Symbol (`binoculars.fill`).
- Light and dark both work; the hero gradient goes to the canvas colour, not black.
- Reduce Motion removes shelf fades and hero parallax; VoiceOver reads cards, ranks and progress; every control is at least 44 points and has a label.

## 8. iPad and window sizes

The same screen at every width. The feed uses the room's poster width, the hero grows to its cap, shelves show more cards, and the detail page keeps its text to `Theme.readableWidth`. Search results and see-all grids use the same columns as the library grid. Nothing is phone-only.

## 9. States

Every screen has loading (skeletons, not spinners over content), empty (words and a next step), offline (the last feed, or the error and Retry), refused by Trakt (the `TraktError` words), and signed out (Connect). A part that fails inside a title page (cast, where to watch, community) hides itself; the page still opens.

## 10. Demo

The demo's stand-in Trakt serves the whole feed: a catalogue of around 24 fictional films and shows that the demo server does not have, with posters and backdrops, every chart, recommendations, related, search, people, videos, ratings and an empty watchlist that changes when toggled. The demo's stand-in Seerr knows twelve of them, with a request already pending and one downloading, so the request sheet can be walked from request to Available. The stand-in's own history seeds "Because You Watched".

## 11. Implementation map

Core, in `Sources/CrucibleCore/Features/Discovery/`:

- `DiscoveryModels.swift`: `DiscoveryKind`, `DiscoveryItem`, `DiscoveryEntry`, `DiscoveryChart`, `DiscoveryShelf`, `DiscoveryFeed`, `DiscoveryDetail`, `DiscoveryCastMember`, `DiscoveryVideo`, `DiscoveryPerson`, `DiscoveryOptions`, `DiscoveryFilters`.
- `DiscoveryEndpoint.swift`: `TraktEndpoint.discovery(DiscoveryRoute)`, every route and query item, writes included.
- `DiscoveryStore.swift`: feed cache, chart paging, recommendations, related, search, detail, person, watchlist membership and toggles, not interested.
- `DiscoveryAvailability.swift`: the Seerr media map and per-title resolution, Plex TMDB matching, the cache and its notification.
- `DiscoveryCopy.swift`: every new English string, with comments.
- `DiscoveryPlexItem.swift`: Trakt's title dressed in Plex's shape, so the shared detail page's model and section gates keep working without Plex's network, artwork or watch state.
- `DiscoveryDetailModel.swift`: the discovery page's hero words, Details rows, translation and trailer, plus the community subject and the merge of the server's availability with Seerr's.

Linux, in `linux/Sources/CrucibleApp/Discover/`: `DiscoverScreen.swift` (feed), `DiscoverChrome.swift`, `DiscoverShelves.swift`, `DiscoverCards.swift`, `DiscoverAvailabilityLoader.swift`, `DiscoverActions.swift`, `DiscoverDetailScreen.swift` (Crucible's shared detail filled from Trakt) with `DiscoverDetailSections.swift`, `DiscoverSearchScreen.swift`, `DiscoverSearchRecents.swift`, `DiscoverGridScreen.swift`, `DiscoverFilterScreen.swift`, `DiscoverPersonScreen.swift`, `DiscoverRequestScreen.swift`.

App, in `Sources/Crucible/Discovery/`:

- `DiscoveryViewController.swift`: the tab, hero, shelves, media switch, chips, request strip, connect and error states.
- `DiscoveryCards.swift`: `DiscoveryCardConfiguration`, `DiscoveryPosterCell`, `DiscoveryHeroConfiguration`, `DiscoveryHeroCell`, `DiscoveryShelfHeaderView`.
- `DiscoveryStyle.swift`: the palette, fonts, buttons and badges.
- `DiscoveryActions.swift`: menus, request, watchlist, share, play on Plex and open on Trakt.
- `DiscoveryFilterSheet.swift`: the filter sheet.
- `DiscoveryRequestSheet.swift`: the Seerr request sheet.
- `DiscoveryPersonViewController.swift`: a Trakt person.
- `DiscoverySearchViewController.swift`: search.
- `DiscoveryBrowseViewController.swift`: a chart's see-all grid.

The title page itself is `Detail/MediaDetailViewController.swift`, with its discovery loading, snapshot, actions and menu in `Detail/MediaDetailViewController+Discovery.swift`.

Integration: `TabBarController` (a `discover` tab), `SidebarOutline` (`.discover`, after Home), `CrucibleSidebar` (Trakt purple for the row), `AppCommand` (Go › Discover, ⌘5), and `APIEndpoint.search` carrying `includeGuids=1`.

Tests: `Tests/CrucibleCoreTests/DiscoveryTests.swift` (routes, decoding, filters, shelf assembly, watchlist bodies) and an iPhone UI test that connects the demo's Trakt, opens Discover, scrolls a shelf, opens a title, requests it and sees the state.

Every string lands in `Localization/Localizable.xcstrings` in all fifteen translations with its placeholders intact.


## 12. Linux

The Linux client is a fourth renderer of the same slice, not a port with its own rules: `Sources/CrucibleCore/Features/Discovery` is unchanged, and the screens live in `linux/Sources/CrucibleApp/Discover`. The tab sits after Home in the tab bar and the sidebar, in Trakt's purple; Movies/Shows, genres, Filters and Search are pinned over a feed of the same shelves, with rank, score, availability and quick request on the cards. A title the server has opens Crucible's own detail page (the one a show with missing episodes uses); a title the library lacks opens that same detail page filled from Trakt, with Request (or its Seerr state) in place of Play. Search, the see-all grid, the filter panel, a person's page and the Seerr request sheet (with the Trakt watchlist beside it) are the Linux counterparts of the iPhone screens. The demo's stand-in Trakt and Seerr serve it, so Discover can be walked without an account. The desktop's pointer and keyboard follow the same focus rules as the rest of the client: hover lifts a card, right click opens its menu, Escape backs out, and Ctrl+R reads the page again.
