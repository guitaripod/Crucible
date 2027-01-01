# Crucible Server

The optional companion that runs on the machine with your Plex Media Server. Crucible on iPhone, iPad and Apple
TV pairs with it once and then gets:

- **Skips from the file itself**: intro, recap, preview, ending and credits from Plex's markers and the file's
  named chapters (`GET /crucible/v1/segments/{ratingKey}`), with Plex's intro moved onto the picture's own cut into
  the titles and the black after them (ffmpeg reads a few seconds around each end), so a skip neither cuts off the
  cold open nor lands on the title card.
- **Previously On**: a short recap of the last episodes you finished, written by a model you choose from Plex's
  synopsis and the episodes' own subtitles, and checked before you see it.
- **Search in your own words**: "Meredith's hair catches fire at the Christmas party" finds the episode, says why, and
  starts it at the scene ([Search in your own words](#search-in-your-own-words)).
- **Moving montages**: rest on a title in Crucible and its card plays a silent loop of scenes from the film or episode
  itself, instead of stills ([Montages](#montages)).
- **Library Research**: for the videos in your Other Videos libraries (sports, adult films or anything else), your model
  searches the web, reads the pages about each file and gives it a real title, date, description, people and poster in
  Plex, without touching the files, and all of it can be taken back ([Library Research](#library-research)).
- **Subtitles in your language**: on demand from the player, translated by your model from the file's own subtitles
  or, without any, from its speech through a Whisper model, styled to read at a glance ([Subtitles](#subtitles)).
- **Request downloads**: a title asked for in Seerr shows how its download is going, live, on Crucible's request and
  Discover cards (how far, how fast, when it will be ready, or why it is stuck), read from your qBittorrent
  ([Request downloads](#request-downloads)).
- **One set of choices on every device**: what a person has Crucible blur, and the shows they made an exception for,
  is the same on their iPhone, iPad, Apple TV and Linux, a moment after they change it
  ([Choices](#choices)).

With a model on this machine or on a computer on your own tailnet, nothing leaves your network. No such computer?
Point it at a hosted model with your own key instead ([The model](#the-model)); it says what would be sent before
it uses one.

## Install

On the computer that runs Plex:

```sh
curl -fsSL https://raw.githubusercontent.com/guitaripod/Crucible/master/server/packaging/install.sh | sh    # Linux and macOS
brew install guitaripod/tap/crucible-server && crucible-server setup                           # macOS
yay -S crucible-server-bin && crucible-server setup                                              # Arch Linux
cargo install --path server && crucible-server setup                                             # from source
```

With Docker (Synology, TrueNAS, any NAS or PC), take [`compose.yml`](packaging/compose.yml), put your media's folder in it
at the path Plex uses, and start it:

```sh
curl -fsSLO https://raw.githubusercontent.com/guitaripod/Crucible/master/server/packaging/compose.yml
docker compose up -d
docker compose logs -f
```

The first start sets itself up: the log shows the code to scan, and the server runs from then on. It needs the host's
network, so Crucible can find it, and reads your media only for recaps, subtitles and matching. `PLEX_URL` says where Plex
is when it runs on another computer, `CRUCIBLE_MODEL_URL` where a model answers (`http://192.168.1.20:11434/v1` for Ollama)
and `CRUCIBLE_MODEL` which one. Any command below runs inside it, such as
`docker compose exec crucible-server crucible-server pair`. Unraid has
[a template](packaging/unraid/crucible-server.xml) with the same settings.

`setup` asks nothing ([the same steps in plain words](SETUP.md)). It finds Plex on this machine, checks that Plex
refuses requests without a token, makes the server's certificate and shows a QR code. Scan it in Crucible on the
iPhone or iPad of the Plex server's owner (Set Up on the Crucible Server card, or Settings, Crucible Server): that one
scan signs the server in to Plex and pairs the device, because Crucible tells the server whose device it is, only
after the server proved it knows the code and only at the computer your Plex server runs on. With no such device to
hand, enter the four-letter code shown beside it at plex.tv/link. Setup then keeps the server running as a service
(systemd user unit or launchd agent), installs ffmpeg with your package manager when it is missing, and takes the
best model that answers on this machine (llama-swap, Ollama or LM Studio, or `--model-url`); your Plex Home may use
it unless `--policy` says otherwise. `setup --ask` asks about each of those instead and signs in at plex.tv/link, as
setup did before 0.12.0. Run again later, it keeps the sign-in and shows a code for another device.

An Apple TV pairs through a paired iPhone or iPad: on the TV, You › Crucible Server › Pair with iPhone, pick the
iPhone and tap Allow on it; or Show Code for iPhone and scan the TV's code with the iPhone's Camera. Or type the code
`crucible-server pair` prints.

```sh
crucible-server pair        # a new pairing code for another device
crucible-server devices     # what is paired
crucible-server unpair ID
crucible-server model       # which model writes and where it is, then asks it a tiny question
crucible-server doctor      # Plex, the model, ffmpeg, the certificate and the service, checked
crucible-server summarize EPISODE.mkv --show "Dragon Ball Super"   # judge a model on a real file
```

Needs ffmpeg for subtitles.

## The model

Recaps, answers and Library Research come from any OpenAI-compatible endpoint. `setup` looks for llama-swap, Ollama and
LM Studio on this machine and lists their models by name, a loaded one with a large enough window first;
`crucible-server model` changes the choice later without signing in to Plex again, asks the model a tiny question to
see that it answers, and restarts the service this user installed (restart a container yourself).

```sh
crucible-server model --url http://gamingpc:8081/v1 --name NAME                           # a model server on your tailnet
crucible-server model --url https://openrouter.ai/api/v1 --name NAME --key-file key.txt   # a hosted service, your key
crucible-server model --key-file new-key.txt                                              # a new key for the same service
crucible-server model --off                                                               # skips only
```

The more of an episode's dialogue fits the model's window, the better: about 32K holds a long episode whole, and with
less a summary reads an even sample of it and an answer reads the latest lines whole and a sample of the earlier
ones. When a service does not state the window, 8K is assumed: say it with `--context` (`--model-context` in `setup`).

**A hosted model.** Any service that speaks the OpenAI API works by its address, such as OpenRouter
(`https://openrouter.ai/api/v1`) or OpenAI (`https://api.openai.com/v1`), with the model's name as that service
lists it and the key it gave you in a file. Before using one, Crucible Server says what it will send there and asks
(with `--yes` it says it and goes on): the subtitles of episodes people here have finished and of the one they are
watching up to where they paused, the names of shows and episodes, Plex's synopses and cast lists, and the questions
they ask. No Plex account, token or file is sent, and nothing goes to Crucible's developer. You are asked once
for each host, and the agreement is recorded with it: a hosted model written into `config.toml` by hand, or copied
in from another machine, is not used until you agree to it in `setup` or `crucible-server model`, and saying no
there ends its use and forgets its key. `crucible-server model --off` does the same for one you agreed to. You pay the service for what is asked of it, which is
little: nothing is written until someone asks, a Previously On reads at most three finished episodes' subtitles, an
answer reads the episode being watched and up to five summaries, and each episode's summary is kept and not written
again while its subtitles, the model and the prompt stay the same.

The key is kept in `model-key` beside the config, readable only by your user, never in `config.toml` or a log, with
the address it was given for, and it is sent nowhere else: point the server at another address, by a command or by
editing the config, and that address gets no key, and a key file given to `setup` is never tried on the model
servers setup looks for by itself. It leaves your own network only over HTTPS; a model server on this machine, your
home network or your tailnet that asks for a key gets it over plain HTTP, directly and never through a proxy.
Redirects are never followed. In Docker, mount the key as a secret and give its path to `setup` with
`--model-key-file`, or in `CRUCIBLE_MODEL_KEY_FILE`, beside `--model-url`.

## Library Research

Plex has no agent for the videos in an Other Videos library, so each shows up as its file name
(`ufc.fight.night.286.nurmagomedov.vs.song.1080p.web.h264-verum`). Library Research turns that into
**UFC Fight Night 286: Nurmagomedov vs. Song**, dated, sorted with the event's other parts, with the card, the venue and
the event's artwork, and does it again on its own whenever a new file arrives. You say what each library holds:

- **Sports**: each file is researched as an event, with its card, and every part of an event is titled alike.
- **Adult**: each film or scene is researched for its title, studio, performers, release date and cover, through your
  own model and the search engine you chose. Give research a free [ThePornDB](https://theporndb.net) API key and it
  looks each file up there first: a file it knows by its fingerprint (the oshash Stash uses, read from the file's
  first and last 64 KB) is written straight from that entry in a second, ahead of the files that need a whole
  research, and the rest are found by the model's catalog searches (the release name, the site with the date, a
  performer with the title), with the web only for what the catalog lacks. A catalog entry that only shares a date
  never identifies a file: its site, title or a performer must appear in the file's name or folders, and a site the
  catalog does not have is never searched by date alone. A performer the catalog's birthdays put under 18 on the
  release date keeps the file untouched. Adult studios' own pages sit behind age gates and scripts a plain page reader
  cannot pass, so without the catalog many files stay unidentified; with it, every one research could not identify is
  looked at again at once. Performers get their faces from the catalog too, one write per person covering all their
  videos; when several share a name, the scenes of theirs in your library decide which one it is, and a face that
  cannot be told for certain is left out and looked for again a month later. The summary is a neutral, non-graphic listing. A file whose name suggests someone under 18
  is not researched; after research, every sentence of the record and of the pages read that mentions a young age,
  minors, school or a birth date is judged by your model against the work's cast and date (a site's age gate is not
  counted), and a work any sentence counts against is not written. The same check covers a file in another library
  whose name or sources mark it as adult. The apps never show this artwork on their research screens, and only the
  owner sees these files there.
- **General**: anything else, such as game cinematics, concerts, documentaries or clips; the model works out what each
  file is, with its series, maker and the people in it.

It is for people who run a capable model: one that calls tools, thinks before it answers and has a context window of
32K tokens or more. In practice that is a model of about 20 billion parameters or more on a graphics card with 16 GB
of memory (24 GB is comfortable), or on an Apple silicon Mac with 32 GB or more. Each file is researched by the model
itself: it searches the web, reads the pages that confirm what the file is, and hands in a record. The server checks
the record before anything reaches Plex: the date must be real and before the file arrived, an event number in the
file name must match, the sources must be pages the model actually saw, and nothing may give away a result. Then it
writes the title, sort title, date, summary, studio, genre, collection, cast and artwork through Plex's own API, every
field locked so Plex's agents leave it alone. The media files are never opened, moved or renamed, so a torrent client
can keep seeding them. Change a field by hand in Plex and the server leaves that item to you from then on.

Before research first writes to a file it keeps what Plex showed, poster included, so any file, or a whole library, can
be taken back: every field research wrote returns to what it was and is unlocked, the genres, collections and cast it
added go, and its poster gives way to the one Plex showed before. Whatever you changed in Plex yourself since stays as
you made it, and research leaves the file alone until you ask for it again. Take a library out of research and the
research running in it stops at once (a write already under way finishes, so Plex is never left half written); what it
wrote stays until you take it back. Change what a library holds and its files are researched again as the new kind.
The owner's Clean Up screen in Crucible reads what research made of every file of a library, so the titles that need a
look or were refused sit beside the library's duplicate copies and stray clips, each one a click from being researched
again or taken back.

```sh
crucible-server research                                                     # every requirement, checked live
crucible-server research --searxng http://127.0.0.1:8888 --library Sports --kind Sports=sports --agree --on
crucible-server research --try "UFC 334 Prelims 1080p WEB-DL H264-FBB.mp4"       # research one name, write nothing
crucible-server research --try "01 - Wings of Liberty - The Deal.mkv" --as general
crucible-server research --theporndb-key-file ~/theporndb-key                    # adult files: ThePornDB first
crucible-server research --try "/media/Adult/Site.24.05.17.Jane.Doe.mp4" --as adult # a path is fingerprinted too
crucible-server research --undo "UFC 334 Prelims 1080p WEB-DL H264-FBB.mp4"      # take one file back
crucible-server research --undo-library Sports                                    # take a whole library back
crucible-server research --again "UFC 334 Prelims 1080p WEB-DL H264-FBB.mp4"     # research it again
crucible-server research --schedule "mon-fri 01-07, sat-sun all day"              # only in these hours
crucible-server research --schedule always                                        # at any time again
```

Research can keep to a schedule, so the graphics card is free for games, films or other models when you use them: a
week of hours on this machine's clock, set from the Schedule screen in Crucible (a grid of the week to tap or paint, and
ready-made schedules: Overnight, While I'm at work, Nights and weekends, Weekends) or with `--schedule`, which reads days
(`mon`, `mon-fri`, `sat+sun`, `daily`, `weekdays`, `weekends`) followed by hour ranges (`01-07`, `22-06` runs past
midnight, `all day`). Outside its hours research waits and the apps say when it starts again; a file still being
researched when the hours end stops and is researched again in the next ones. Look for new files now runs one pass at
any time.

Search goes through a [SearXNG](https://docs.searxng.org) you run (turn its JSON format on) or Brave Search with your
own key (`--brave-key-file`). Enable several engines in SearXNG (Bing, Yahoo, DuckDuckGo, Mojeek): each limits how often
it may be asked, and SearXNG answers from the others while one rests. When every engine turns a search away, the server
asks again twice within a minute, and only then pauses research for ten minutes; the apps say which engines asked for
the break and when research goes on. Searches name what is in your files, such as "UFC 334 prelims" or a film's title; nothing
else from your library is sent, and the research does not start until you agree to where searches go. Pages are read
only from public addresses, checked again on every redirect.

Crucible on iPhone, iPad and Apple TV shows every requirement with whether it is met and how to meet it, lets the
owner choose libraries and what they hold, agree and switch research on, shows each file being researched and the step
the model is on, lists what it made of each file, and takes back a file or a library. With Nemotron 3.5 Bolt on
llama.cpp a file takes about a minute; the copies of a file and the other parts of a sports event reuse it (each scene
of a film is its own research, since it has its own title, cast and date), newest files go first, and with a model on
your own machines four are researched at once.

## Request downloads

Seerr says a title is approved, and then nothing until it is on Plex. With qBittorrent on the same computer, Crucible
fills the gap: the title's card reads **Downloading 55%** and **13.6 MB/s · Ready in 14 minutes**, or **Stalled at 40%**,
**Paused**, **Queued**, and **Downloaded** with *Waiting for Plex to add it* once the file is done. It works with Sonarr
and Radarr too, and without them.

Usually there is nothing to set up. If qBittorrent's Web UI is on (Tools, Options, Web UI) and lets this computer in
without a sign-in ("Bypass authentication for clients on localhost"), the server finds it on port 8080 or 8090 by
itself, even when qBittorrent starts later. Check what it finds:

```sh
crucible-server downloads
```

Anything else takes one command:

```sh
crucible-server downloads --username admin                         # it asks for a sign-in: you are asked for the password
crucible-server downloads --url http://nas.local:8080 --username admin   # qBittorrent on another computer
crucible-server downloads --off                                      # stop; requests show what Seerr says alone
```

Each checks that qBittorrent answers and lets the server in before it keeps anything, then restarts the server. The
password is kept beside the config, readable only by you; in Docker pass it with `--password-file`.
`crucible-server doctor` says whether it works.

Torrents are matched to requests by name: the title, then the movie's year or the show's season and episode, so
*Spider-Man: Brand New Day* finds `Spider.Man.Brand.New.Day.2026.2160p…`. Crucible only reads qBittorrent, never
changes it, and torrent names never leave the server: a device asks about the titles on its screen and hears back only
how each one's download stands.

## Subtitles

A video with subtitles only in another language, or none at all, gets them in yours on demand: in the player's
Subtitles menu on iPhone, iPad, Apple TV and Linux, choose **Make Subtitles in English** (or your device's language).
About a minute later they are on, and Plex lists them for every client. The player says what the server is
doing meanwhile (reading, listening, translating, checking, adding) and how far the lines have come; close it and open it
again, or ask from another device, and it shows the same work going on.

- **From the file's own subtitles** when it has them in another language: the studio's timing and text, read with the
  speaker labels of a track for the hard of hearing when there is one, so the model knows who says what.
- **From the speech** when it has none: a Whisper model on your model server (any model whose name says Whisper, or
  `[transcriber]` in the config) listens to the audio. On llama-swap, whisper.cpp's `whisper-server` with
  `--inference-path /v1/audio/transcriptions` and its Silero VAD works as is.
- **Translated by your model** a scene at a time, a few scenes at once, with the show, the episode's synopsis and the
  cast beside it, then read again line by line against the source to fix who is speaking to whom and idioms taken
  literally.
- **Styled to read at a glance**: a heavy sans with a soft dark edge and shadow, two balanced lines of at most 42
  characters, two speakers on dashed lines, songs in a warm italic, lines the source placed at the top kept there, a
  second on screen at least where the next line leaves room, and a short fade.

They are written beside the video as `Episode.en.ass`, which Plex reads like any subtitle file, and chosen for the
person who asked. Make them from the computer with Plex too, by rating key:

```sh
crucible-server subtitles 22735                    # English
crucible-server subtitles 22735 --language fi      # Finnish
crucible-server subtitles 22735 --from-speech      # listen even when the file has subtitles
```

With Optimus Crime on an RTX PRO 6000 a 24-minute episode takes about 80 seconds. A file the server did not write is
never replaced.

## Search in your own words

Type what you remember into Crucible's search: a scene, the plot, a line someone says, an actor, a title spelt wrong, in
any language. When no title matches the words, the server works out what you mean and the search shows the title with
one sentence on why it fits, a button that plays it from the scene, others it could be, and more like it. A film you
describe that isn't on your server is named, and with Seerr connected you can request it. Try it here:

```sh
crucible-server find "meredith's hair catches fire at the christmas party"
```

Your model reads the search beside your titles, then beside the synopses that fit it, so an answer takes about 3 to 10
seconds and is only ever something Plex shows the person asking. Libraries they keep out of search in Crucible stay
out, and so does every library Library Research holds as adult.

To know what is said in a video, the server reads the text subtitles of your library in the background, newest first,
resting as long as each one took. It keeps the lines in `dialogue.sqlite` beside its config: at most 256 MB, the least
used dropped first, and gone a month after the title leaves Plex. A video with only picture subtitles is found by its
synopsis, without its scene.

It needs a model on your own network. Every search reads your library's titles and synopses, more than the notice for a
[hosted model](#the-model) covers and more than you would want to pay a service for, so with a hosted model search stays
as it is.

- `POST /crucible/v1/find` takes `{"query": "...", "language": "en", "hidden": ["4"]}`, the libraries to leave out by
  their Plex section key, and answers `matches` (`ratingKey`, `kind`, `sure` as yes, likely or maybe, `reason`, and on the
  first one `moment` with `startMs` when its scene is known), `similar` and `outside`. Dropping the connection stops the
  work. `find` in `GET /crucible/v1/hello` says whether the server can.

## Montages

Crucible picks the moments of a title to show, from what you have watched or its opening, and the server cuts them with
ffmpeg: two seconds each, silent, 960×540, with HDR and Dolby Vision brought to normal colours. Each scene is read
straight from the file, so eight of them take a few seconds and the same ones again take none. At most four are cut at
once, so Plex keeps its processor. It keeps the scenes at most 30 days after they were last watched and in at most 512 MB,
the ones watched longest ago going first. It needs ffmpeg and no model.

- `POST /crucible/v1/montage` takes `{"scenes": [{"item": "1234", "atMs": 61000}]}`, up to 12 of them by rating key, and
  answers one MP4. `montage` in `GET /crucible/v1/hello` says whether the server can.

## Choices

What a person sets under **Spoilers & Scores** follows them. Each of their devices keeps its own copy, so nothing
waits for the server, and hands it over when the server is there:

- `GET /crucible/v1/choices` answers `{"revision": 7, "choices": {"cover.scores": {"value": "always", "changed":
  1798020614419}}}`. With `?since=7&wait=25` it answers when there is something later than revision 7, or after 25
  seconds, which is how the other devices change while you watch.
- `PUT /crucible/v1/choices` takes the same `choices` and keeps the later of each, by the moment it was made; a
  device whose clock runs ahead cannot win for longer than now. It answers everything kept.

They are kept by Plex account, so two devices signed in to one account share them and two people never do. Someone the
server is shared with, whom plex.tv does not name by their token for it, keeps them by that token. The server stores
names, values and times, at most 4,000 a person, and reads nothing into them.

## How it keeps you safe

- It answers only this machine, the home network and your tailnet, over HTTPS with its own certificate.
- Pairing moves a single-use 128-bit secret out of band (the QR code or a typed code). The server proves it knows
  the secret first, keyed to the fingerprint of the certificate the device actually sees, so a machine pretending
  to be your Plex server learns nothing; then the device proves it and gets a token, kept only as a hash here.
- An Apple TV gets its secret from a paired iPhone or iPad: over Apple's encrypted device-to-device link after you
  tap Allow, or by the iPhone passing on the secret the TV shows, over its pinned connection. Either secret pairs one
  device once, only while it is fresh, and only if the Plex account on the TV is one the server lets in. The iPhone
  follows pairing links only to addresses on the home network or the tailnet.
- Every request carries the person's own Plex token for this server, and Plex is asked as that person, so a
  restricted profile sees only what Plex already shows it. The owner chooses who may use the server: only them,
  their Plex Home (the members plex.tv lists with access to this server, asked again at most every ten minutes, or
  once a minute while someone it does not list keeps asking), or
  everyone the server is shared with. `crucible-server doctor` says how many people that is.
- A model outside your network is used only after you agree to what it is sent, with a key that never leaves your
  network over plain HTTP. `crucible-server doctor` says where the model is, and so does Crucible's own status line.
- Summaries use names only from the episode's dialogue, synopsis and cast; a summary that invents one, or a sentence
  the sources don't support, is rewritten or dropped.
- Library Research writes to Plex only for the libraries the owner chose, only as the owner, and only metadata, and keeps
  what it replaced so it can be taken back. It reads web pages only at public addresses, so a page cannot steer it into
  your network.

Licensed GPL-3.0, like Crucible.
