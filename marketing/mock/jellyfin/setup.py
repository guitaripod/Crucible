"""Takes a new Jellyfin or Emby server through its first start and gives it the fictional library: the owner Marcus, a second viewer,
the libraries, its collections and playlists, and what has been watched, as the Plex mock has it.

    python3 marketing/mock/jellyfin/setup.py http://127.0.0.1:18096 [/media [KEYS.json]]

Prints the access token of the owner, and writes what each of the mock's keys is
there, for tests that know a title by it. The password is a fixture of this throwaway server."""
import json
import pathlib
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent))
import library  # noqa: E402

BASE = sys.argv[1].rstrip("/")
MEDIA = sys.argv[2] if len(sys.argv) > 2 else "/media"
PASSWORD = "fixture"
CLIENT = 'MediaBrowser Client="Crucible", Device="Mock", DeviceId="crucible-mock", Version="3.0"'


def says_emby():
    with urllib.request.urlopen(BASE + "/System/Info/Public", timeout=60) as response:
        return "Jellyfin" not in json.loads(response.read()).get("ProductName", "")


EMBY = says_emby()


def embys(path, query):
    """`path` as Emby has it, which keeps what is a viewer's own under that viewer."""
    user = query.pop("userId", None) if not path.startswith(("/Playlists", "/Shows")) else None
    if not user:
        return path
    head, _, rest = path[1:].partition("/")
    return {
        "UserViews": f"/Users/{user}/Views",
        "UserItems": f"/Users/{user}/Items/{rest}",
        "Items": f"/Users/{user}{path}",
    }[head]


def call(method, path, body=None, token=None, **query):
    if EMBY:
        path = embys(path, query)
    url = BASE + path + ("?" + urllib.parse.urlencode(query, doseq=True) if query else "")
    request = urllib.request.Request(url, method=method, data=None if body is None else json.dumps(body).encode())
    request.add_header("Content-Type", "application/json")
    request.add_header("Accept", 'application/json; profile="PascalCase"')
    request.add_header("Authorization", CLIENT + (f', Token="{token}"' if token else ""))
    with urllib.request.urlopen(request, timeout=60) as response:
        data = response.read()
    return json.loads(data) if data.strip()[:1] in (b"{", b"[") else None


def is_new():
    """Only a server at its first start answers how it is set up without asking who wants to know."""
    try:
        call("GET", "/Startup/Configuration")
        return True
    except urllib.error.HTTPError:
        return False


def first_start():
    call("GET", "/Startup/User")
    call("POST", "/Startup/Configuration", {"UICulture": "en-US", "MetadataCountryCode": "US", "PreferredMetadataLanguage": "en"})
    call("POST", "/Startup/User", {"Name": "Marcus", "Password": PASSWORD})
    call("POST", "/Startup/RemoteAccess", {"EnableRemoteAccess": True, "EnableAutomaticPortMapping": False})
    call("POST", "/Startup/Complete")


def keep_every_place(token):
    """Plex keeps a place from the first minute; Jellyfin forgets one in a title's first twentieth unless told not to,
    and Emby is told when a library is made."""
    if EMBY:
        return
    settings = call("GET", "/System/Configuration", None, token)
    call("POST", "/System/Configuration", {**settings, "MinResumePct": 0, "MinResumeDurationSeconds": 0}, token)


def add_libraries(token):
    local = {"MinResumePct": 0, "MinResumeDurationSeconds": 0, "MaxResumePct": 95, "EnableMarkerDetection": False, "ThumbnailImagesIntervalSeconds": -1,
             "Enabled": True, "EnableRealtimeMonitor": False, "EnableInternetProviders": False, "SaveLocalMetadata": False,
             "ExtractTrickplayImagesDuringLibraryScan": False, "EnableTrickplayImageExtraction": False, "EnableChapterImageExtraction": False}
    for name, kind in (("Movies", "movies"), ("TV Shows", "tvshows"), ("Documentaries", "movies")):
        types = [{"Type": t, "MetadataFetchers": [], "ImageFetchers": [], "MetadataFetcherOrder": [], "ImageFetcherOrder": []}
                 for t in ("Movie", "Series", "Season", "Episode")]
        folder = {"LibraryOptions": {**local, "PathInfos": [{"Path": f"{MEDIA}/{name}"}], "TypeOptions": types}}
        if EMBY:
            call("POST", "/Library/VirtualFolders", {**folder, "Name": name, "CollectionType": kind, "RefreshLibrary": False, "Paths": [f"{MEDIA}/{name}"]}, token)
        else:
            call("POST", "/Library/VirtualFolders", folder, token, name=name, collectionType=kind, refreshLibrary="false")
    call("POST", "/Library/Refresh", None, token)


def wait_for_scan(token, titles):
    for _ in range(300):
        counts = call("GET", "/Items/Counts", None, token)
        running = [t for t in call("GET", "/ScheduledTasks", None, token) if t.get("Key") == "RefreshLibrary" and t["State"] != "Idle"]
        if not running and counts["MovieCount"] + counts["EpisodeCount"] >= titles:
            return counts
        time.sleep(1)
    raise SystemExit("the library was not read in time")


def same_titles(token, user, types="Movie,Episode"):
    """Every film and episode of the server by the key the mock has it under: both carry the same IMDb id."""
    page = call("GET", "/Items", None, token, userId=user, recursive="true", includeItemTypes=types, fields="ProviderIds", limit=5000)
    return {(item.get("ProviderIds", {}).get("Imdb") or "")[4:]: item["Id"] for item in page["Items"]}


def keys(token, user):
    """Which title of the server each of the mock's keys is, its seasons by their show and number, and its libraries by their name."""
    found = same_titles(token, user, "Movie,Episode,Series")
    for item in library.Library().items.values():
        show = found.get(item.get("parentRatingKey")) if item["type"] == "season" else None
        if show:
            seasons = call("GET", f"/Shows/{show}/Seasons", None, token, userId=user)["Items"]
            found.update({item["ratingKey"]: s["Id"] for s in seasons if s.get("IndexNumber") == item["index"]})
    names = {title: number for number, (title, _) in library.SECTIONS.items()}
    for view in call("GET", "/UserViews", None, token, userId=user)["Items"]:
        if view["Name"] in names:
            found["section:" + names[view["Name"]]] = str(int(view["Id"][:13], 16))
    return found


def group(token, user):
    """The mock's collections and playlists, unless they are there."""
    mock, titles = library.Library(), same_titles(token, user)
    there = {i["Name"] for i in call("GET", "/Items", None, token, userId=user, recursive="true", includeItemTypes="BoxSet,Playlist")["Items"]}
    for collection in mock.collections:
        if collection["title"] not in there:
            call("POST", "/Collections", None, token, name=collection["title"], ids=",".join(titles[k] for k in collection["members"] if k in titles))
    for playlist in mock.playlists:
        if playlist["title"] not in there:
            ids = [titles[e["ratingKey"]] for e in playlist["entries"] if e["ratingKey"] in titles]
            if EMBY:
                call("POST", "/Playlists", None, token, Name=playlist["title"], Ids=",".join(ids), MediaType="Video")
            else:
                call("POST", "/Playlists", {"Name": playlist["title"], "Ids": ids, "UserId": user, "MediaType": "Video"}, token)


def watch(token, user):
    """What the mock has watched or begun."""
    items = library.Library().items
    marked = 0
    for key, title in same_titles(token, user).items():
        mine = items.get(key)
        if mine and (mine.get("viewCount") or mine.get("viewOffset")):
            data = {"Played": bool(mine.get("viewCount")), "PlayCount": mine.get("viewCount", 0), "PlaybackPositionTicks": mine.get("viewOffset", 0) * 10_000}
            when = mine.get("lastViewedAt")
            if when:
                data["LastPlayedDate"] = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(when))
            call("POST", f"/UserItems/{title}/UserData", data, token, userId=user)
            marked += 1
    return marked


def main():
    if is_new():
        first_start()
    signed = call("POST", "/Users/AuthenticateByName", {"Username": "Marcus", "Pw": PASSWORD})
    token, user = signed["AccessToken"], signed["User"]["Id"]
    if not call("GET", "/Library/VirtualFolders", None, token):
        add_libraries(token)
    keep_every_place(token)
    titles = sum(1 for i in library.Library().items.values() if i["type"] in ("movie", "episode") and str(i.get("librarySectionID")) != library.CLIPS_SECTION)
    counts = wait_for_scan(token, titles)
    if not any(u["Name"] == "Noor" for u in call("GET", "/Users", None, token)):
        noor = call("POST", "/Users/New", {"Name": "Noor", "Password": PASSWORD}, token)["Id"]
        if EMBY:
            call("POST", f"/Users/{noor}/Password", {"CurrentPw": "", "NewPw": PASSWORD}, token)
    group(token, user)
    print(f"{counts['MovieCount']} films, {counts['SeriesCount']} shows, {counts['EpisodeCount']} episodes, {watch(token, user)} watched or begun", file=sys.stderr)
    if len(sys.argv) > 3:
        pathlib.Path(sys.argv[3]).write_text(json.dumps(keys(token, user)))
    print(token)


if __name__ == "__main__":
    main()
