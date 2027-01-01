# The app on a Jellyfin library

The UI tests of iPhone, iPad and Apple TV run unchanged against a real Jellyfin server. `JellyfinTranslator` in Core answers what
the app asks a Plex server; here it runs behind the Plex mock, which goes on answering for plex.tv, Trakt and the rest.

    app -> server.py (MOCK_JELLYFIN) -> JellyfinRelay -> JellyfinTranslator -> Jellyfin

1. `python3 make_library.py DIRECTORY` writes the mock's library as files with NFO details and pictures, under two gigabytes.
2. Start Jellyfin with that directory as `/media`, then `python3 setup.py http://127.0.0.1:18096 /media keys.json > token`. It goes
   through the first start, adds the libraries, collections and playlists, and marks what the mock has watched.
3. `CRUCIBLE_CORE_ONLY=1 CRUCIBLE_JELLYFIN_TRIAL=1 swift build --product JellyfinRelay`, then
   `JellyfinRelay http://127.0.0.1:18096 http://ADDRESS-THE-DEVICES-REACH:18096 token relay.log`. It prints its address. Every
   question the translator has no answer to is a `MISSING` line in `relay.log`, every one Jellyfin refused a `FAILED` one.
4. `PORT=32615 MOCK_JELLYFIN=<that address> MOCK_JELLYFIN_KEYS=keys.json python3 ../server.py`, and give the tests that port
   (`CRUCIBLE_PHONE_MOCK`, or `MOCK_PORT` on Apple TV).

Pictures, subtitles and video go from Jellyfin to the device by a redirect, so they are read as the app would read them.

Emby goes the same way: start it with the same `/media` and give `setup.py` its address. Both scripts see from the server's greeting
which of the two it is.

The live tests talk to the same servers, without the mock:

    CRUCIBLE_JELLYFIN=http://127.0.0.1:18096 CRUCIBLE_JELLYFIN_TOKEN=token swift test --filter JellyfinLiveTests

The one about subtitles wants the library made with `make_library.py DIRECTORY --subtitles`, and is silent without it. The same films
are for looking at subtitles in the apps: line n of each text begins at second 5n - 4, so a line that comes late shows at once. Emby's
container has no font to draw the styled ones with: put Noto Sans in its `/config/fonts`.
