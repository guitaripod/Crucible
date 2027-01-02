import collections
import http.client
import json
import os
import queue
import random
import re
import socketserver
import string
import struct
import subprocess
import sys
import threading
import time
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlparse

import library
import fightnight
import livetv
import original

HERE = os.path.dirname(os.path.abspath(__file__))
ASSETS = os.path.join(HERE, "assets")
PORT = int(os.environ.get("PORT", "32400"))
JELLYFIN = os.environ.get("MOCK_JELLYFIN")
JELLYFIN_KEYS = json.load(open(os.environ["MOCK_JELLYFIN_KEYS"])) if os.environ.get("MOCK_JELLYFIN_KEYS") else {}
JELLYFIN_NAMES = {name.encode(): key.removeprefix("section:").encode() for key, name in JELLYFIN_KEYS.items()}
JELLYFIN_PATHS = re.compile(r"^/(library|hubs|playlists|status|photo|video|actions|:/(scrobble|unscrobble|rate|progress|timeline)$)")
PIN_POLLS = int(os.environ.get("MOCK_PIN_POLLS", "3"))
PIN_LIFETIME = int(os.environ.get("MOCK_PIN_EXPIRES_S", "900"))
PLEXTV_SERVERS = os.environ.get("MOCK_PLEXTV_SERVERS", "")
REJECT_TOKEN = False
OVERRIDES = {}
DEAD_ROUTE = "http://127.0.0.1:9"


def initial_flags():
    return {
        "latency_ms": int(os.environ.get("MOCK_LATENCY_MS", "0")),
        "fail_parts": os.environ.get("MOCK_FAIL_PARTS") == "1",
        "fail_transcode": os.environ.get("MOCK_FAIL_TRANSCODE") == "1",
        "clip_markers": os.environ.get("MOCK_CLIP_MARKERS") == "1",
        "fail_metadata_once": os.environ.get("MOCK_FAIL_METADATA_ONCE", ""),
        "no_credits": os.environ.get("MOCK_NO_CREDITS") == "1",
        "early_credits": os.environ.get("MOCK_EARLY_CREDITS") == "1",
        "plex_timeline": os.environ.get("MOCK_PLEX_TIMELINE") == "1",
        "no_indexes": os.environ.get("MOCK_NO_INDEXES") == "1",
        "original": os.environ.get("MOCK_ORIGINAL", ""),
        "torn": os.environ.get("MOCK_TORN", ""),
    }


FLAGS = initial_flags()

STILLS = {}
STILL_INTERVAL_S = 2


def index_still(offset_ms):
    """The preview still nearest offset_ms, as a server with video preview thumbnails every 2 s serves it: a 320x180
    frame of clip.mp4 (looped over its 150 s), cut once by ffmpeg and kept in memory."""
    second = (offset_ms // 1000 + STILL_INTERVAL_S // 2) // STILL_INTERVAL_S * STILL_INTERVAL_S % 150
    with LOCK:
        if second in STILLS:
            return STILLS[second]
    cut = subprocess.run(["ffmpeg", "-v", "error", "-ss", str(second), "-i", os.path.join(ASSETS, "clip.mp4"), "-frames:v", "1",
                          "-vf", "scale=320:180", "-f", "image2pipe", "-vcodec", "mjpeg", "-q:v", "5", "-"], capture_output=True)
    still = cut.stdout if cut.returncode == 0 and cut.stdout else None
    with LOCK:
        STILLS[second] = still
    return still



INDEX_FILE = None
INDEX_SECONDS = 3 * 3600


def index_file():
    """The whole preview index a server keeps for a part, in one BIF file: the clip's stills over and over for three
    hours, which outlasts every title here. Built once and kept in memory, and served by byte range like a server's."""
    global INDEX_FILE
    with LOCK:
        if INDEX_FILE is not None:
            return INDEX_FILE
    cycle = [index_still(second * 1000) for second in range(0, 150, STILL_INTERVAL_S)]
    if not all(cycle):
        return None
    count = INDEX_SECONDS // STILL_INTERVAL_S
    stills = [cycle[frame % len(cycle)] for frame in range(count)]
    table = bytearray(b"\x89BIF\r\n\x1a\n" + struct.pack("<III", 0, count, STILL_INTERVAL_S * 1000) + bytes(44))
    offset = 64 + (count + 1) * 8
    for frame, still in enumerate(stills):
        table += struct.pack("<II", frame, offset)
        offset += len(still)
    table += struct.pack("<II", 0xFFFFFFFF, offset)
    built = bytes(table) + b"".join(stills)
    with LOCK:
        INDEX_FILE = built
    return built


def apply_flags():
    library.CLIP_MARKERS = FLAGS["clip_markers"]
    library.NO_CREDITS = FLAGS["no_credits"]
    library.EARLY_CREDITS = FLAGS["early_credits"]
    original.stand_in(LIB.items, FLAGS["original"], FLAGS["torn"])


REQUEST_LOG = collections.deque(maxlen=30000)
REAPED_SESSIONS = set()
SESSION_TIMELINES = {}
SESSION_FILMS = {}
CLIENT_TRANSCODES = {}
PATH_LOG = collections.deque(maxlen=30000)
HLS_TYPES = {".m3u8": "application/vnd.apple.mpegurl", ".m4s": "video/iso.segment", ".mp4": "video/mp4"}
MOCK_TOKEN = "mock-token"
PUBLIC_ADDRESS = "203.0.113.7"
LIB = library.Library()
apply_flags()
LOCK = threading.Lock()
threading.Thread(target=index_file, daemon=True).start()
SCANS = {}
STOPPED = set()
SHOW_PREFS = {}
SHOW_SETTINGS = [
    ("episodeSort", "Episode sorting", "int", "-1", "-1:Library default|0:Oldest first|1:Newest first"),
    ("flattenSeasons", "Seasons", "int", "-1", "-1:Library default|0:Show|1:Hide"),
    ("audioLanguage", "Preferred audio language", "text", "", ":Account default|en:English|es:Spanish|ja:Japanese"),
    ("subtitleMode", "Auto-select subtitle mode", "int", "-1", "-1:Account default|0:Manually selected|1:Shown with foreign audio|2:Always enabled"),
    ("autoDeletionItemPolicyWatchedLibrary", "Delete episodes after playing", "int", "0", "0:Never|1:After a day|7:After a week|100:On next refresh"),
    ("useOriginalTitle", "Use original titles", "bool", "false", None),
]
SCAN_SECONDS = 10
EVENT_LISTENERS = []
EVENT_LOCK = threading.Lock()


def publish(kind, payload):
    """Sends one notification to every open /:/eventsource/notifications stream, wrapped the way a Plex Media Server wraps it."""
    body = json.dumps({"NotificationContainer": dict(type=kind, size=1, **payload)}, separators=(",", ":"))
    with EVENT_LOCK:
        for listener in EVENT_LISTENERS:
            listener.put((kind, body))


def publish_scan(sid, event, progress):
    title = library.SECTIONS.get(sid, (sid, ""))[0]
    publish("activity", {"ActivityNotification": [{"event": event, "uuid": f"mock-scan-{sid}", "Activity": {
        "uuid": f"mock-scan-{sid}", "type": "library.update.section", "cancellable": True, "title": f"Scanning {title}",
        "progress": progress, "Context": {"librarySectionID": sid}}}]})


def end_scan(sid, started):
    with LOCK:
        if SCANS.get(sid) != started:
            return
    publish_scan(sid, "ended", 100)
PINS = {}

DETAIL_ERROR_KEY = "9404"
DETAIL_GONE_KEY = "9410"
DETAIL_FLAKY_KEY = "9405"
DETAIL_FLAKY_SOURCE = "1002"
DETAIL_FLAKY_FAILURES = 1
DETAIL_FLAKY = {"left": DETAIL_FLAKY_FAILURES}
DETAIL_SLOW_KEY = "9406"
DETAIL_SLOW_SOURCE = "1001"
DETAIL_SLOW_SECONDS = 12
DETAIL_LONG_KEY = "9407"
DETAIL_SEASON_MODES = {}
DETAIL_PROGRESS_KEY = "4095"
DETAIL_PROGRESS_OFFSET = LIB.items[DETAIL_PROGRESS_KEY].get("viewOffset")

def reset_state():
    """Returns the mock to how it was started: a fresh library and history, no stopped streams or running scans, no runtime overrides, and every flag and plex.tv setting at its default."""
    global LIB, HUBS_MODE, PIN_POLLS, PIN_LIFETIME, PLEXTV_SERVERS, REJECT_TOKEN
    livetv.reset()
    with LOCK:
        LIB = library.Library()
        PINS.clear()
        DETAIL_SEASON_MODES.clear()
        DETAIL_FLAKY["left"] = DETAIL_FLAKY_FAILURES
        OVERRIDES.clear()
        REQUEST_LOG.clear()
        REAPED_SESSIONS.clear()
        CLIENT_TRANSCODES.clear()
        PATH_LOG.clear()
        SCANS.clear()
        SERVER_TOKENS.clear()
        STOPPED.clear()
        SHOW_PREFS.clear()
        HUBS_MODE = os.environ.get("MOCK_HUBS_MODE", "ok")
        PIN_POLLS = int(os.environ.get("MOCK_PIN_POLLS", "3"))
        PIN_LIFETIME = int(os.environ.get("MOCK_PIN_EXPIRES_S", "900"))
        PLEXTV_SERVERS = os.environ.get("MOCK_PLEXTV_SERVERS", "")
        REJECT_TOKEN = False
        FLAGS.clear()
        FLAGS.update(initial_flags())
        apply_flags()


SRT = (
    "1\n00:00:02,000 --> 00:00:05,000\nWe should not be out here.\n\n"
    "2\n00:00:06,000 --> 00:00:09,500\nThe tide turns in an hour. Then we go.\n\n"
    "3\n00:00:12,000 --> 00:00:15,000\nSomeone has been down there before us.\n\n"
)

SORT_KEYS = {
    "titleSort": lambda i: i["titleSort"],
    "title": lambda i: i["titleSort"],
    "addedAt": lambda i: i["addedAt"],
    "year": lambda i: i.get("year", 0),
    "rating": lambda i: i.get("rating", 0),
    "userRating": lambda i: i.get("userRating", 0),
    "viewCount": lambda i: i.get("viewCount", 0),
    "audienceRating": lambda i: i.get("audienceRating", 0),
    "lastViewedAt": lambda i: i.get("lastViewedAt", 0),
    "originallyAvailableAt": lambda i: i.get("originallyAvailableAt", ""),
    "duration": lambda i: i.get("duration", 0),
    "viewOffset": lambda i: i.get("viewOffset", 0),
    "unviewedLeafCount": lambda i: i.get("leafCount", 0) - i.get("viewedLeafCount", 0),
    "episode.addedAt": lambda i: i["addedAt"],
    "mediaHeight": lambda i: max((m.get("height", 0) for m in i.get("Media", [])), default=0),
    "mediaBitrate": lambda i: max((m.get("bitrate", 0) for m in i.get("Media", [])), default=0),
}


def iso(moment):
    return moment.strftime("%Y-%m-%dT%H:%M:%SZ")


def new_pin(strong, product, client_id):
    pin_id = 1000000 + len(PINS) + 1
    alphabet = string.ascii_lowercase + string.digits if strong else string.ascii_uppercase
    code = "".join(random.choice(alphabet) for _ in range(24 if strong else 4))
    created = datetime.now(timezone.utc)
    PINS[pin_id] = {"id": pin_id, "code": code, "product": product, "clientIdentifier": client_id,
                    "createdAt": created, "polls": 0, "approved": False}
    return PINS[pin_id]


def pin_payload(pin, token=None):
    return {"id": pin["id"], "code": pin["code"], "product": pin["product"], "trusted": False,
            "qr": f"https://plex.tv/api/v2/pins/qr/{pin['code']}", "clientIdentifier": pin["clientIdentifier"],
            "location": {"code": "FI", "european_union_member": True, "continent_code": "EU", "country": "Finland",
                         "city": "Helsinki", "time_zone": "Europe/Helsinki", "postal_code": "00100",
                         "in_privacy_restricted_country": False, "in_privacy_restricted_region": False,
                         "subdivisions": "Uusimaa", "coordinates": "60.1699, 24.9384"},
            "expiresIn": PIN_LIFETIME, "createdAt": iso(pin["createdAt"]),
            "expiresAt": iso(pin["createdAt"] + timedelta(seconds=PIN_LIFETIME)), "authToken": token,
            "newRegistration": None}


def configure_plextv(query):
    global PIN_POLLS, PIN_LIFETIME, PLEXTV_SERVERS, REJECT_TOKEN
    if "reject_token" in query:
        REJECT_TOKEN = query["reject_token"][0] == "1"
    if "pin_polls" in query:
        PIN_POLLS = int(query["pin_polls"][0])
    if "pin_expires" in query:
        PIN_LIFETIME = int(query["pin_expires"][0])
    if "servers" in query:
        PLEXTV_SERVERS = query["servers"][0]
    PINS.clear()
    return {"pin_polls": PIN_POLLS, "pin_expires": PIN_LIFETIME, "servers": PLEXTV_SERVERS, "reject_token": REJECT_TOKEN}


def pin_expired(pin):
    age = (datetime.now(timezone.utc) - pin["createdAt"]).total_seconds()
    return age > PIN_LIFETIME and not pin["approved"]


def poll_pin(pin):
    pin["polls"] += 1
    approved = pin["approved"] or pin["polls"] > PIN_POLLS
    return pin_payload(pin, MOCK_TOKEN if approved else None)


HOME_USERS = [
    {"id": 1, "uuid": "9d1c5b7a3e2f4a60", "title": "Marcus", "username": "marcus", "thumb": "", "admin": True,
     "guest": False, "restricted": False, "protected": False, "home": True},
    {"id": 31, "uuid": "kids-31a7", "title": "Kids", "username": "", "thumb": "", "admin": False,
     "guest": False, "restricted": True, "protected": False, "home": True},
    {"id": 32, "uuid": "sam-32c9", "title": "Sam", "username": "sam", "thumb": "", "admin": False,
     "guest": False, "restricted": False, "protected": True, "home": True},
]
HOME_PINS = {"sam-32c9": "1234"}
FRIEND = {"id": 41, "title": "Robin", "username": "robin", "serverToken": "mock-server-friend-41"}
PROFILE_TOKEN_PREFIX = "mock-profile-"
SERVER_TOKENS = collections.deque(maxlen=200)


def home_users():
    """The account's Plex Home: the owner, a managed Kids profile and Sam, whose PIN is 1234. MOCK_HOME=none leaves the
    account outside any Home."""
    users = HOME_USERS[:1] if env("MOCK_HOME") == "none" else HOME_USERS
    return {"id": 7, "name": "Marcus's Home", "guestUserID": None, "subscription": True, "users": users}


def plextv_users_xml():
    """plex.tv's XML list of the people the owner shares with: the Home's Kids and Sam, and Robin, a friend outside it."""
    members = [] if env("MOCK_HOME") == "none" else [u for u in HOME_USERS if not u["admin"]]
    rows = [f'<User id="{u["id"]}" title="{u["title"]}" username="{u["username"]}" home="1" restricted="{int(u["restricted"])}"/>'
            for u in members]
    rows.append(f'<User id="{FRIEND["id"]}" title="{FRIEND["title"]}" username="{FRIEND["username"]}" home="0" restricted="0"/>')
    return f'<MediaContainer friendlyName="myPlex" identifier="com.plexapp.plugins.myplex" totalSize="{len(rows)}">{"".join(rows)}</MediaContainer>'


def plextv_shares_xml():
    """plex.tv's XML list of this server's shares, each with the token its person uses for the server."""
    shares = [(u["id"], "mock-server-" + u["uuid"]) for u in HOME_USERS if not u["admin"]] + [(FRIEND["id"], FRIEND["serverToken"])]
    rows = [f'<SharedServer id="{n}" userID="{user}" accessToken="{token}" owned="0"/>' for n, (user, token) in enumerate(shares, 1)]
    return f'<MediaContainer friendlyName="myPlex" machineIdentifier="{library.MACHINE_ID}">{"".join(rows)}</MediaContainer>'


def switch_home_user(uuid, pin):
    """The switched profile and its plex.tv token, or None for a wrong PIN or an unknown profile."""
    user = next((u for u in HOME_USERS if u["uuid"] == uuid), None)
    if not user or (user["protected"] and HOME_PINS.get(uuid) != pin):
        return None
    token = MOCK_TOKEN if user["admin"] else PROFILE_TOKEN_PREFIX + uuid
    return dict(user, authToken=token, authenticationToken=token)


def plextv_resources(token=None):
    machine = library.MACHINE_ID
    seen = iso(datetime.now(timezone.utc))
    server = {"name": library.SERVER_NAME, "product": "Plex Media Server", "productVersion": "1.41.4.9463-630c9f557",
              "platform": "Linux", "platformVersion": "6.8.0", "device": "PC", "clientIdentifier": machine,
              "createdAt": "2024-03-02T10:14:09Z", "lastSeenAt": seen, "provides": "server", "ownerId": 1,
              "sourceTitle": None, "publicAddress": PUBLIC_ADDRESS, "accessToken": "mock-server-token",
              "owned": True, "home": True, "synced": False, "relay": True, "presence": True, "httpsRequired": False,
              "publicAddressMatches": True, "dnsRebindingProtection": False, "natLoopbackSupported": False,
              "connections": [
                  {"protocol": "http", "address": "127.0.0.1", "port": PORT, "uri": f"http://127.0.0.1:{PORT}",
                   "local": True, "relay": False, "IPv6": False},
                  {"protocol": "https", "address": "172.16.2.9", "port": 8443,
                   "uri": f"https://172-16-2-9.{machine}.plex.direct:8443", "local": False, "relay": True,
                   "IPv6": False},
                  {"protocol": "http", "address": PUBLIC_ADDRESS, "port": PORT,
                   "uri": f"http://{PUBLIC_ADDRESS}:{PORT}", "local": False, "relay": False, "IPv6": False},
              ]}
    if token and token.startswith(PROFILE_TOKEN_PREFIX):
        server = dict(server, accessToken="mock-server-" + token.removeprefix(PROFILE_TOKEN_PREFIX), owned=False)
    if PLEXTV_SERVERS == "none":
        return []
    if PLEXTV_SERVERS == "unreachable":
        server["connections"] = [dead_connection()]
    if PLEXTV_SERVERS == "multiple":
        return [server, spare_server(seen)]
    if PLEXTV_SERVERS == "several":
        return [server, spare_server(seen, reachable=True), spare_server(seen, name="Attic-Pi", machine="e51c7a09b3d84f26a0c9d4e8f1b7a352")]
    player = {"name": "Marcus-iPhone", "product": "Crucible", "productVersion": "2.0.1", "platform": "iOS",
              "platformVersion": "26.5", "device": "iPhone", "clientIdentifier": "3f0b8e4c-0c6a-4d5e-9a67-52f1c1b0a9d2",
              "createdAt": "2025-09-12T08:01:44Z", "lastSeenAt": seen, "provides": "client,player,pubsub-player",
              "ownerId": None, "sourceTitle": None, "publicAddress": PUBLIC_ADDRESS, "owned": True, "home": False,
              "synced": False, "relay": False, "presence": False, "httpsRequired": False,
              "publicAddressMatches": True, "dnsRebindingProtection": False, "natLoopbackSupported": False,
              "connections": []}
    return [server, player]


def dead_connection():
    return {"protocol": "http", "address": "127.0.0.1", "port": 9, "uri": DEAD_ROUTE, "local": True, "relay": False,
            "IPv6": False}


def spare_server(seen, name="Garage-NAS", machine="b8a4f01c6d2e4973a5c0e7f19d3b2a64", reachable=False):
    route = {"protocol": "http", "address": "127.0.0.1", "port": PORT, "uri": f"http://127.0.0.1:{PORT}", "local": True,
             "relay": False, "IPv6": False} if reachable else dead_connection()
    return {"name": name, "product": "Plex Media Server", "productVersion": "1.41.4.9463-630c9f557",
            "platform": "Linux", "platformVersion": "6.8.0", "device": "NAS",
            "clientIdentifier": machine, "createdAt": "2024-05-11T18:22:40Z",
            "lastSeenAt": seen, "provides": "server", "ownerId": 2, "sourceTitle": "Sam", "publicAddress": PUBLIC_ADDRESS,
            "accessToken": "mock-server-token-2", "owned": False, "home": False, "synced": False, "relay": True,
            "presence": True, "httpsRequired": False, "publicAddressMatches": True, "dnsRebindingProtection": False,
            "natLoopbackSupported": False, "connections": [route]}


def plextv_user():
    return {"id": 1, "uuid": "9d1c5b7a3e2f4a60", "username": "marcus", "title": "Marcus", "friendlyName": "Marcus",
            "email": "marcus@example.test", "locale": None, "confirmed": True, "emailOnlyAuth": False,
            "hasPassword": True, "protected": False, "thumb": "", "authToken": MOCK_TOKEN}


def container(**fields):
    return {"MediaContainer": fields}


def env(name, default=""):
    """A MOCK_* setting: the runtime override from /mock/env when there is one, else the process environment."""
    return OVERRIDES.get(name, os.environ.get(name, default))


def lengthen_first_continue_item(continue_hub):
    """MOCK_HOME_LONG_HERO=1: the first Continue Watching item (the Home hero) gets a title and a synopsis
    long enough to fill every line the hero block allows."""
    first = continue_hub["Metadata"][0]
    first["grandparentTitle"] = "The Extraordinarily Long Winded Chronicles of the Salt Road and Everything Beyond It"
    first["summary"] = ("The tide drops lower than it has in a century and exposes the hull everyone was told was never "
                        "there, and Mara goes down alone while the harbour lights go out one by one behind her, "
                        "leaving only the sound of the water and a promise she made to someone who is no longer "
                        "around to hold her to it, so she keeps walking out across the open seabed.")


def keep_long_titles(hubs, minutes=70):
    """MOCK_HOME_LONG_ONLY=1: Home keeps only titles that need more than `minutes` to finish, so a Tonight I have budget of
    half an hour or an hour sets every one of them aside."""
    for h in hubs:
        h["Metadata"] = [i for i in h["Metadata"] if i.get("duration", 0) - i.get("viewOffset", 0) > minutes * 60000]
        h["size"] = len(h["Metadata"])


OWN_FORTNIGHT = ((1, 0.13), (1, 0.17), (1, 2.2), (0, 0.08), (5, 1.2), (5, 1.3), (5, 1.4), (1, 8.1), (5, 9.3), (8, 10.2), (8, 10.3))
"""What the account itself played: a place among the household's titles and how many days ago."""


def household_rows():
    """MOCK_HOUSEHOLD=1: three more people on the server watched over the last fortnight, so Home's Top 10 has a household to
    rank. Eleven titles, half films and half shows, take this week's places in a fixed order, eight of them also played the
    week before in another order, so the board shows titles that are new, that rose, that fell and that held their place.
    The account's own fortnight is written here too, in place of its everyday history, which depends on the day of the week.
    The rows count back from the last full ten minutes, so the board is the same on every day and for a mock that ran for long."""
    now = int(time.time()) // 600 * 600
    movies = [m for m in LIB.movies][:6]
    shows = [s for s in LIB.shows if any(se["_episodes"] for se in s["_seasons"])][:6]
    titles = [t for pair in zip(movies, shows) for t in pair][:11]
    last_week_rank = [3, 0, 6, 2, None, 1, None, 5, 4, None, 7]
    rows = []

    def play(title, account, days_ago, n):
        if title["type"] == "show":
            episodes = [e for se in title["_seasons"] for e in se["_episodes"]]
            item = episodes[n % len(episodes)]
        else:
            item = title
        row = LIB._entry(item, now - int(days_ago * 86400))
        row["accountID"] = account
        row["historyKey"] = f"/status/sessions/history/household-{len(rows) + 1}"
        rows.append(row)

    for place, title in enumerate(titles):
        viewers = [2, 3, 4][: max(1, 3 - place // 4)]
        for k, account in enumerate(viewers):
            for extra in range(1 + (place + k) % 2):
                play(title, account, 0.3 + ((place * 0.53 + k * 1.7 + extra * 0.41) % 6.2), place + k + extra)
        before = last_week_rank[place]
        if before is not None:
            for k, account in enumerate([2, 3, 4][: max(1, 3 - before // 3)]):
                play(title, account, 7.4 + ((before * 0.61 + k * 1.3) % 6.0), before + k)
    for place, days in OWN_FORTNIGHT:
        play(titles[place], 1, days, place)
    return sorted([r for r in LIB.history if r["viewedAt"] < now - 14 * 86400] + rows, key=lambda r: -r["viewedAt"])


def env_sections(name):
    return set(env(name).split(","))


def padded(items, count):
    """Repeats the section's movies as numbered titles of their own (two thirds unwatched) until it holds `count` items."""
    out = list(items)
    for n in range(len(items), count):
        base = items[n % len(items)]
        clone = dict(base)
        clone["ratingKey"] = str(900000 + n)
        clone["key"] = f"/library/metadata/{clone['ratingKey']}"
        clone["guid"] = f"plex://movie/{clone['ratingKey']}"
        clone["title"] = f"{base['title']} {n // len(items) + 1}"
        clone["titleSort"] = f"{base['titleSort']} {n // len(items) + 1}"
        if n % 3:
            clone.pop("viewCount", None)
            clone.pop("viewOffset", None)
        out.append(clone)
    return out


def section_items(section_id):
    if section_id == library.CLIPS_SECTION:
        return list(LIB.clips)
    kind = library.SECTIONS[section_id][1]
    pool = LIB.movies if kind == "movie" else LIB.shows
    items = [i for i in pool if str(i["librarySectionID"]) == section_id]
    pad = int(env("MOCK_LIBRARY_PAD", "0") or 0)
    if pad and section_id == "1" and items:
        items = padded(items, pad)
    return items


def filter_watch(items, q):
    if (q.get("unwatched") or ["0"])[0] == "1":
        items = [i for i in items if not i.get("viewCount") and not i.get("viewOffset")]
    if (q.get("inProgress") or ["0"])[0] == "1":
        items = [i for i in items if i.get("viewOffset", 0) > 0 and not i.get("viewCount")]
    return items


def paged(items, q, **extra):
    start = int(q.get("X-Plex-Container-Start", ["0"])[0])
    size = int(q.get("X-Plex-Container-Size", ["50"])[0])
    page = items[start:start + size]
    return dict(size=len(page), totalSize=len(items), offset=start, **extra), page


def sorted_items(items, sort):
    field, _, direction = (sort or "titleSort:asc").partition(":")
    key = SORT_KEYS.get(field, SORT_KEYS["titleSort"])
    return sorted(items, key=key, reverse=direction == "desc")


def filter_genre(items, genre):
    if not genre:
        return items
    wanted = set()
    for g in genre.split(","):
        wanted.add(next((n for n, i in library.GENRE_ID.items() if i == g), g))
    return [i for i in items if wanted & set(i["_genres"])]


def facet_value(facet, it):
    if facet == "decade":
        return str(it["year"] // 10 * 10) if it.get("year") else None
    if facet == "contentRating":
        return it.get("contentRating")
    if facet == "resolution":
        media = it.get("_media")
        height = media[0]["height"] if media else None
        return None if height is None else ("4k" if height >= 2160 else "1080")
    return None


def filter_facets(items, q):
    for facet in ("decade", "contentRating", "resolution"):
        wanted = (q.get(facet) or [None])[0]
        if wanted:
            items = [i for i in items if facet_value(facet, i) == wanted]
    return items


def filter_actor(items, actor):
    if not actor:
        return items
    return [i for i in items if any(str(r["id"]) == actor for r in LIB._roles(i["_cast"]))]


def hub(identifier, title, items, kind="mixed"):
    return {"type": kind, "hubIdentifier": identifier, "title": title, "size": len(items), "more": False,
            "promoted": True, "Metadata": [LIB.render(i) for i in items]}


def folder_buckets(section_id):
    return [("A-F", "A", "F"), ("G-M", "G", "M"), ("N-S", "N", "S"), ("T-Z", "T", "Z")]


def search_rank(item, q):
    t = item["title"].lower()
    if t.startswith(q):
        return (0, len(t), t)
    if any(w.startswith(q) for w in re.split(r"\W+", t)):
        return (1, len(t), t)
    return (2, len(t), t)


def search_hubs(query):
    """Titles with the words in them, and, as Plex answers a longer query, the title of several words that stands in it."""
    q = query.lower().strip()
    if not q:
        return []

    def has(item):
        title = item["title"].lower()
        return q in title or " " in title and title in q

    movies = sorted((m for m in LIB.movies if has(m)), key=lambda i: search_rank(i, q))
    shows = sorted((s for s in LIB.shows if has(s)), key=lambda i: search_rank(i, q))
    eps = sorted((e for e in LIB.items.values() if e["type"] == "episode" and has(e)),
                 key=lambda i: search_rank(i, q))
    hubs = []
    for ident, title, kind, items in (("movie", "Movies", "movie", movies), ("show", "Shows", "show", shows),
                                      ("episode", "Episodes", "episode", eps)):
        if items:
            hubs.append(hub(ident, title, items[:30], kind))
    return hubs


def resolve_image(path):
    path = unquote(urlparse(path).path)
    m = re.match(r"^/library/metadata/(\d+)/(thumb|art|clearLogo)(?:/\d+)?$", path)
    if m:
        rk, kind = m.groups()
        it = LIB.items.get(rk)
        if not it:
            return None
        if kind == "clearLogo":
            return os.path.join(ASSETS, f"logo_{rk}.png")
        if it.get("_own_art"):
            return it["_own_art"]
        if kind == "art":
            owner = LIB.items[it["_show"]] if it["_kind"] in ("season", "episode") else it
            name = f"backdrop_{owner.get('_art_owner', owner['ratingKey'])}.jpg"
        elif it.get("_image"):
            name = it["_image"]
        elif it["_kind"] == "episode":
            name = f"still_{rk}.jpg"
        else:
            name = f"poster_{rk}.jpg"
        return os.path.join(ASSETS, name)
    m = re.match(r"^/actors/([a-z0-9-]+)\.jpg$", path)
    if m:
        return os.path.join(ASSETS, f"actor_{m.group(1)}.jpg")
    return None


def film_of(rating_key):
    """The folder a converted stream of this title comes from: its own (`assets/hls_<rating key>`) where somebody made one, else the clip
    every title shares."""
    own = f"hls_{rating_key}"
    return own if os.path.isdir(os.path.join(ASSETS, own)) else "hls"


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "Plex Media Server"

    def log_message(self, fmt, *args):
        REQUEST_LOG.append("%s %s" % (self.command, self.path))
        sys.stderr.write("%s %s\n" % (self.command, self.path))

    def send_json(self, payload, status=200):
        body = json.dumps(payload, separators=(",", ":")).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def is_staged(self, path):
        """Whether a test asked this answer to fail or to be late, or only the mock has the title: then the mock answers itself."""
        if path == "/hubs":
            return env("MOCK_HUBS_MODE", "ok") != "ok"
        title = re.match(r"^/library/metadata/(\d+)(?:/(children|allLeaves))?$", path)
        if not title:
            return False
        key, below = title.groups()
        return key not in JELLYFIN_KEYS or key == FLAGS["fail_metadata_once"] or (key if below == "children" else f"{key}/{below}") in DETAIL_SEASON_MODES

    def with_markers(self, body):
        """Jellyfin's intros and credits come from a plugin this server has none of: the mock's own stand in for them."""
        answer = json.loads(body)
        for title in answer["MediaContainer"].get("Metadata", []):
            with LOCK:
                mine = LIB.items.get(title["ratingKey"])
                markers = LIB.render(mine, full=True).get("Marker") if mine else None
            if markers:
                title["Marker"] = markers
        return json.dumps(answer).encode()

    def ask_jellyfin(self):
        """Hands what only the media server answers to the Jellyfin relay (jellyfin/README.md), and its answer back, with the mock's own
        key for every title both have: the tests know titles by it."""
        relay = http.client.HTTPConnection(urlparse(JELLYFIN).netloc, timeout=60)
        path = re.sub(r"(/library/sections/|librarySectionID=)(\d+)\b", lambda m: m[1] + JELLYFIN_KEYS.get("section:" + m[2], m[2]), self.path)
        path = re.sub(r"(?<!year)(?<!decade)(/|=|,|%2F|%2C)(\d{4,6})\b", lambda m: m[1] + JELLYFIN_KEYS.get(m[2], m[2]), path)
        relay.request(self.command, path, body=getattr(self, "body", b"") or None, headers={"X-Plex-Token": self.headers.get("X-Plex-Token") or ""})
        answer = relay.getresponse()
        body = re.sub(rb"[0-9a-f]{32}|\b\d{15,16}\b", lambda m: JELLYFIN_NAMES.get(m[0], m[0]), answer.read())
        if "includeMarkers=1" in self.path and answer.status == 200:
            body = self.with_markers(body)
        self.send_response(answer.status)
        for name in ("Content-Type", "Location"):
            if answer.getheader(name):
                self.send_header(name, answer.getheader(name))
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)
        relay.close()

    def set_hubs_mode(self, mode):
        if mode not in ("ok", "empty", "error", "unavailable", "slow"):
            return self.send_json(container(size=0, error="unknown mode"), 400)
        OVERRIDES["MOCK_HUBS_MODE"] = mode
        self.send_json(container(size=0, mode=mode))

    def send_empty(self, status=200):
        self.send_response(status)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def not_found(self):
        self.send_json(container(size=0, error="not found"), 404)

    def send_bytes(self, body, content_type):
        """Bytes held in memory, whole or the slice a Range header asks for."""
        size = len(body)
        start, end, status = 0, size - 1, 200
        m = re.match(r"bytes=(\d+)-(\d*)", self.headers.get("Range") or "")
        if m:
            start = int(m.group(1))
            end = min(int(m.group(2)), size - 1) if m.group(2) else size - 1
            if start >= size or start > end:
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{size}")
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            status = 206
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(end - start + 1))
        self.send_header("Accept-Ranges", "bytes")
        if status == 206:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.end_headers()
        if self.command != "HEAD":
            try:
                self.wfile.write(body[start:end + 1])
            except (BrokenPipeError, ConnectionResetError):
                pass

    def send_picture(self, path):
        return self.send_file(path, "image/png" if (path or "").endswith(".png") else "image/jpeg")

    def send_file(self, path, content_type, ranged=False):
        if not path or not os.path.isfile(path):
            return self.not_found()
        size = os.path.getsize(path)
        start, end, status = 0, size - 1, 200
        rng = self.headers.get("Range") if ranged else None
        if rng:
            m = re.match(r"bytes=(\d*)-(\d*)", rng)
            if m:
                a, b = m.groups()
                if a == "" and b:
                    start = max(0, size - int(b))
                elif a:
                    start = int(a)
                    end = min(int(b), size - 1) if b else size - 1
                if start >= size or start > end:
                    self.send_response(416)
                    self.send_header("Content-Range", f"bytes */{size}")
                    self.send_header("Content-Length", "0")
                    self.end_headers()
                    return
                status = 206
        length = end - start + 1
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(length))
        self.send_header("Accept-Ranges", "bytes")
        if status == 206:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.end_headers()
        if self.command == "HEAD":
            return
        try:
            with open(path, "rb") as f:
                f.seek(start)
                remaining = length
                while remaining > 0:
                    chunk = f.read(min(262144, remaining))
                    if not chunk:
                        break
                    self.wfile.write(chunk)
                    remaining -= len(chunk)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def is_a_stranger(self, path, query_token):
        """Whether a request to the Plex server itself carries no token the mock handed out, as a real Plex server
        that asks everyone to sign in would see it. Crucible Server's setup checks that Plex refuses these."""
        if path in ("/identity", "/") or path.startswith(("/api/", "/mock/", "/crucible/")):
            return False
        token = self.headers.get("X-Plex-Token") or query_token
        return not (token or "").startswith("mock-")

    def do_HEAD(self):
        self.route()

    def do_GET(self):
        self.route()

    def do_POST(self):
        self.drain()
        self.route()

    def do_PUT(self):
        self.drain()
        self.route()

    def form(self):
        fields = parse_qs(self.body.decode("utf-8", "replace"))
        fields.update(parse_qs(urlparse(self.path).query))
        return fields

    def do_DELETE(self):
        self.route()

    body = b""

    def drain(self):
        n = int(self.headers.get("Content-Length") or 0)
        self.body = self.rfile.read(n) if n else b""

    def route(self):
        try:
            self.dispatch()
        except (BrokenPipeError, ConnectionResetError):
            pass
        except Exception as exc:
            sys.stderr.write(f"ERROR {self.path}: {exc!r}\n")
            try:
                self.send_json(container(size=0, error=str(exc)), 500)
            except Exception:
                pass

    def event_stream(self):
        """The server's live notifications as server-sent events: everything published while the client stays, and a
        comment every 15 seconds so an idle connection is not taken for a dead one."""
        events = queue.Queue()
        with EVENT_LOCK:
            EVENT_LISTENERS.append(events)
        self.close_connection = True
        try:
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Cache-Control", "no-cache")
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(b": connected\n\n")
            self.wfile.flush()
            while True:
                try:
                    kind, body = events.get(timeout=15)
                    chunk = f"event: {kind}\ndata: {body}\n\n"
                except queue.Empty:
                    chunk = ": ping\n\n"
                self.wfile.write(chunk.encode())
                self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError, OSError):
            pass
        finally:
            with EVENT_LOCK:
                EVENT_LISTENERS.remove(events)

    def owner_tools(self, p, one):
        """The server owner's tools: scans and refreshes (a scan shows under /activities for a few seconds), Fix Match,
        Edit Details, artwork, stopping a stream and the dashboard's load and update. Deleting is refused unless
        MOCK_ALLOW_DELETE=1, the way a server with media deletion off refuses it. Returns whether it answered."""
        m = re.match(r"^/library/sections/(\d+)/(refresh|analyze|emptyTrash)$", p)
        if m:
            if m.group(2) == "refresh":
                started = time.time()
                with LOCK:
                    SCANS[m.group(1)] = started
                publish_scan(m.group(1), "started", 0)
                threading.Timer(SCAN_SECONDS, end_scan, args=(m.group(1), started)).start()
            self.send_empty()
            return True
        if re.match(r"^/library/sections/\d+/all$", p) and self.command == "PUT":
            with LOCK:
                it = LIB.items.get(one("id", ""))
                if it:
                    for field in ("title", "titleSort", "originalTitle", "summary"):
                        if one(f"{field}.value") is not None:
                            it[field] = one(f"{field}.value")
                    if (one("year.value") or "").isdigit():
                        it["year"] = int(one("year.value"))
            self.send_empty() if it else self.not_found()
            return True
        m = re.match(r"^/library/metadata/(\d+)/(refresh|analyze|unmatch|match|matches|posters|arts|poster|art)$", p)
        if m and not (m.group(2) == "art" and self.command in ("GET", "HEAD")):
            rk, action = m.groups()
            with LOCK:
                it = LIB.items.get(rk)
                if not it:
                    self.not_found()
                    return True
                if action == "matches":
                    kind = "show" if it["type"] == "show" else "movie"
                    name = one("title") or it["title"]
                    year = int(one("year") or it.get("year") or 2020)
                    results = [
                        {"guid": it.get("guid") or f"plex://{kind}/mock-{rk}", "name": it["title"], "year": it.get("year", year), "score": 100, "matched": True},
                        {"guid": f"plex://{kind}/mock-{rk}-1", "name": name, "year": year - 11, "score": 84, "matched": False},
                        {"guid": f"plex://{kind}/mock-{rk}-2", "name": f"{name}: Behind the Scenes", "year": year, "score": 57, "matched": False},
                    ]
                    self.send_json(container(size=len(results), SearchResult=results))
                elif action in ("posters", "arts"):
                    field = "thumb" if action == "posters" else "art"
                    others = [i[field] for k, i in LIB.items.items() if k != rk and i["type"] == it["type"] and i.get(field)][:6]
                    paths = [it[field]] + others if it.get(field) else others
                    choices = [{"key": path, "ratingKey": f"mock-{field}-{n}|{path}", "thumb": path, "selected": n == 0,
                                "provider": "local" if n == 0 else "mock"} for n, path in enumerate(paths)]
                    self.send_json(container(size=len(choices), Metadata=choices))
                elif action in ("poster", "art"):
                    it["thumb" if action == "poster" else "art"] = (one("url") or "").split("|")[-1] or it.get("thumb")
                    self.send_empty()
                else:
                    self.send_empty()
            return True
        m = re.match(r"^/library/metadata/(\d+)/prefs$", p)
        if m and self.command == "PUT":
            with LOCK:
                it = LIB.items.get(m.group(1))
                if not it or it["type"] != "show":
                    self.not_found()
                    return True
                for spec in SHOW_SETTINGS:
                    if one(spec[0]) is not None:
                        SHOW_PREFS.setdefault(m.group(1), {})[spec[0]] = one(spec[0])
            self.send_empty()
            return True
        m = re.match(r"^/library/metadata/(\d+)$", p)
        if m and self.command == "GET" and one("includePreferences") == "1":
            with LOCK:
                it = LIB.items.get(m.group(1))
                if not it:
                    self.not_found()
                    return True
                full = LIB.render(it, full=True)
                if it["type"] == "show":
                    saved = SHOW_PREFS.get(m.group(1), {})
                    settings = []
                    for sid, label, kind, default, choices in SHOW_SETTINGS:
                        setting = {"id": sid, "label": label, "summary": "", "type": kind, "default": default,
                                   "value": saved.get(sid, default), "hidden": False, "advanced": False}
                        if choices:
                            setting["enumValues"] = choices
                        settings.append(setting)
                    full["Preferences"] = {"Setting": settings}
            self.send_json(container(size=1, Metadata=[full]))
            return True
        if re.match(r"^/library/metadata/\d+$", p) and self.command == "DELETE":
            if env("MOCK_ALLOW_DELETE") == "1":
                self.send_empty()
            else:
                self.send_json({"errors": [{"code": 1, "message": "Media deletion is not allowed on this server"}]}, 403)
            return True
        m = re.match(r"^/status/sessions/history/(\d+)$", p)
        if m and self.command == "DELETE":
            with LOCK:
                before = len(LIB.history)
                LIB.history = [r for r in LIB.history if r.get("historyKey") != p]
                found = len(LIB.history) < before
            self.send_empty() if found else self.not_found()
            return True
        if p == "/status/sessions/terminate":
            with LOCK:
                STOPPED.add(one("sessionId", ""))
            self.send_empty()
            return True
        if p == "/activities" or p.startswith("/activities/"):
            with LOCK:
                if self.command == "DELETE":
                    sid = p.rsplit("/", 1)[-1].removeprefix("mock-scan-")
                    if SCANS.pop(sid, None) is not None:
                        publish_scan(sid, "ended", 100)
                    self.send_empty()
                    return True
                now = time.time()
                rows = [{"uuid": f"mock-scan-{sid}", "type": "library.update.section", "cancellable": True,
                         "title": f"Scanning {library.SECTIONS.get(sid, (sid, ''))[0]}",
                         "progress": int((now - at) / SCAN_SECONDS * 100)}
                        for sid, at in SCANS.items() if now - at < SCAN_SECONDS]
            self.send_json(container(size=len(rows), Activity=rows))
            return True
        if p == "/updater/status" and env("MOCK_NO_UPDATE") == "1":
            self.send_json(container(size=0, canInstall=False))
            return True
        if p == "/updater/status":
            self.send_json(container(size=1, canInstall=False, Release=[{
                "version": "1.43.6.10123", "state": "notify",
                "added": "Faster scanning of large libraries.\nBetter matching of anime episodes.",
                "fixed": "Subtitles could start a second late after a seek."}]))
            return True
        if p in ("/updater/check", "/updater/apply"):
            self.send_empty()
            return True
        if p == "/statistics/resources":
            self.send_json(container(size=1, StatisticsResources=[{
                "at": int(time.time()), "timespan": 6, "hostCpuUtilization": 18.4, "processCpuUtilization": 9.2,
                "hostMemoryUtilization": 41.0, "processMemoryUtilization": 6.5}]))
            return True
        return False

    def dispatch(self):
        u = urlparse(self.path)
        p = u.path.rstrip("/") or "/"
        q = parse_qs(u.query)
        one = lambda k, d=None: q.get(k, [d])[0]

        latency_ms = int(env("MOCK_LATENCY_MS", str(FLAGS["latency_ms"])))
        if latency_ms and not p.startswith("/mock/"):
            time.sleep(latency_ms / 1000)

        if not p.startswith("/mock/"):
            with LOCK:
                PATH_LOG.append(self.path)
                if not p.startswith("/api/") and self.headers.get("X-Plex-Token"):
                    SERVER_TOKENS.append(self.headers.get("X-Plex-Token"))

        if p == "/mock/requests":
            needle = one("contains", "")
            with LOCK:
                return self.send_json({"count": sum(1 for entry in PATH_LOG if needle in entry)})
        if REJECT_TOKEN and p not in ("/identity", "/") and not p.startswith("/mock/") and not p.startswith("/api/v2/pins"):
            return self.send_json({"errors": [{"code": 1001, "message": "User could not be authenticated"}]}, 401)

        if env("MOCK_REQUIRE_TOKEN") == "1" and self.is_a_stranger(p, one("X-Plex-Token", "")):
            return self.send_json({"errors": [{"code": 1001, "message": "User could not be authenticated"}]}, 401)

        if p == "/mock/hubs":
            return self.set_hubs_mode(one("mode", "ok"))
        if p == "/crucible/card":
            return self.send_json(fightnight.card(f"http://{self.headers.get('Host') or f'127.0.0.1:{PORT}'}"))
        if p.startswith("/crucible/fighters/"):
            photo = fightnight.photo_path(os.path.basename(p).rsplit(".", 1)[0])
            return self.send_file(photo, "image/webp") if os.path.isfile(photo) else self.send_empty(404)

        if livetv.handle(self, p, q, f"http://{self.headers.get('Host') or f'127.0.0.1:{PORT}'}"):
            return

        if JELLYFIN and JELLYFIN_PATHS.match(p) and not self.is_staged(p):
            return self.ask_jellyfin()

        if p.startswith("/api/v2/") or p.startswith("/mock/"):
            return self.plextv(p, q)

        if p == "/api/users":
            return self.send_text(plextv_users_xml(), "application/xml")
        if re.match(r"^/api/servers/[^/]+/shared_servers$", p):
            return self.send_text(plextv_shares_xml(), "application/xml")

        if p == "/:/eventsource/notifications":
            return self.event_stream()

        if p in ("/identity", "/"):
            return self.send_json({**container(size=0, claimed=True, machineIdentifier=library.MACHINE_ID,
                                               version="1.41.4.9463-630c9f557", friendlyName=library.SERVER_NAME), **livetv.provider()})

        if p in ("/:/scrobble", "/:/unscrobble") and env("MOCK_FAIL_WATCHED") == "1":
            return self.not_found()

        if p.startswith("/:/"):
            with LOCK:
                self.handle_state(p, q)
            return self.send_empty()

        if self.owner_tools(p, one):
            return

        if p == "/library/sections":
            delay_ms = int(env("MOCK_SECTIONS_DELAY_MS", "0") or 0)
            if delay_ms:
                time.sleep(delay_ms / 1000)
            hidden = env_sections("MOCK_HIDDEN_SECTIONS")
            mixed = env("MOCK_MIXED_ARTWORK", "0") == "1"
            listed = [(k, v) for k, v in library.SECTIONS.items() if k != library.CLIPS_SECTION]
            if mixed:
                listed.insert(0, (library.CLIPS_SECTION, library.SECTIONS[library.CLIPS_SECTION]))
            dirs = [{"key": k, "type": t, "title": n, "agent": "tv.plex.agents.none" if k == library.CLIPS_SECTION else f"tv.plex.agents.{t}",
                     "language": "en-US", "refreshing": False, "uuid": f"0000{k}-aaaa-4bbb-8ccc-000000000{k}",
                     "hidden": 1 if k in hidden else 0}
                    for k, (n, t) in listed]
            if env("MOCK_SECTIONS_EMPTY", "0") == "1":
                dirs = []
            return self.send_json(container(size=len(dirs), allowLibraryOrder=True, title1="Plex Library", Directory=dirs))

        m = re.match(r"^/library/sections/(\d+)/collections$", p)
        if m and m.group(1) in library.SECTIONS:
            with LOCK:
                found = [c for c in LIB.collections if c["section"] == m.group(1)]
                page_meta, page = paged(found, q, librarySectionID=int(m.group(1)))
                page_meta["Metadata"] = [LIB.collection_json(c) for c in page]
            return self.send_json({"MediaContainer": page_meta})

        m = re.match(r"^/library/collections/(\d+)/children$", p)
        if m:
            with LOCK:
                collection = next((c for c in LIB.collections if c["ratingKey"] == m.group(1)), None)
                if not collection:
                    return self.not_found()
                page_meta, page = paged(collection["members"], q, key=m.group(1), title1=collection["title"])
                page_meta["Metadata"] = [LIB.render(LIB.items[k]) for k in page]
            return self.send_json({"MediaContainer": page_meta})

        if p == "/library/sections/watchlist/all":
            with LOCK:
                rows = LIB.watchlist_json()
            return self.send_json(container(size=len(rows), totalSize=len(rows), offset=0, Metadata=rows))

        if p == "/actions/removeFromContinueWatching":
            with LOCK:
                found = LIB.remove_from_continue(one("ratingKey", ""))
            return self.send_empty() if found else self.not_found()

        if p in ("/actions/addToWatchlist", "/actions/removeFromWatchlist"):
            with LOCK:
                LIB.change_watchlist(one("ratingKey", ""), p.endswith("addToWatchlist"))
            return self.send_empty()

        if p == "/status/sessions":
            with LOCK:
                rows = []
                for key, user, device, product, state, transcodes in (
                    ("1001", "Maren", "Living Room Apple TV", "Plex for Apple TV", "playing", False),
                    ("4012", "Idris", "Office", "Plex Web", "paused", True),
                ):
                    if f"mock-{key}" in STOPPED:
                        continue
                    row = LIB.render(LIB.items[key])
                    row["Session"] = {"id": f"mock-{key}", "location": "lan"}
                    row["viewOffset"] = row.get("duration", 0) // 3
                    row["User"] = {"id": "2", "title": user}
                    row["Player"] = {"title": device, "product": product, "state": state, "local": True}
                    if transcodes:
                        row["TranscodeSession"] = {"videoDecision": "transcode", "audioDecision": "copy"}
                    rows.append(row)
            return self.send_json(container(size=len(rows), Metadata=rows))

        if p == "/playlists" or p.startswith("/playlists/"):
            return self.playlists(p, q)

        m = re.match(r"^/library/sections/(\d+)(?:/(all|genre|decade|contentRating|resolution|folder|firstCharacter)(?:/([A-Za-z0-9-]+))?)?$", p)
        if m and m.group(1) in library.SECTIONS:
            return self.section(m.group(1), m.group(2), m.group(3), q)

        m = re.match(r"^/library/metadata/(\d+)/subtitles$", p)
        if m:
            with LOCK:
                it = LIB.items.get(m.group(1))
                if not it or "_media" not in it:
                    return self.not_found()
                language = one("language", "en")
                names = {"en": "English", "fi": "Finnish", "es": "Spanish", "fr": "French", "de": "German", "sv": "Swedish"}
                name = names.get(language, language.upper())
                if self.command == "GET":
                    rk = it["ratingKey"]
                    found = [
                        {"key": f"/library/metadata/{rk}/subtitles/{language}/{n}", "codec": "srt", "format": "srt", "language": name,
                         "languageCode": language, "providerTitle": provider, "title": f"{name}{' SDH' if sdh else ''} (SRT)",
                         "score": score, "perfectMatch": perfect, "hearingImpaired": sdh, "forced": False}
                        for n, (provider, score, perfect, sdh) in enumerate(
                            (("OpenSubtitles", 96, True, False), ("OpenSubtitles", 81, False, True), ("Podnapisi", 44, False, False)), 1)
                    ]
                    return self.send_json(container(size=len(found), Stream=found))
                if self.command == "PUT":
                    streams = it["_media"][0]["Part"][0]["Stream"]
                    new_id = int(it["ratingKey"]) * 10 + 20 + sum(1 for s in streams if s["id"] >= int(it["ratingKey"]) * 10 + 20)
                    streams.append({"id": new_id, "streamType": 3, "codec": "srt", "format": "srt", "language": name,
                                    "languageCode": language, "languageTag": language, "default": False, "forced": False,
                                    "selected": False, "displayTitle": f"{name} (SRT)", "key": f"/library/streams/{new_id}"})
                    return self.send_empty()
            return self.not_found()

        m = re.match(r"^/library/metadata/(\d+(?:,\d+)+)$", p)
        if m:
            with LOCK:
                found = [LIB.render(LIB.items[k]) for k in m.group(1).split(",") if k in LIB.items]
            if not found:
                return self.not_found()
            return self.send_json(container(size=len(found), Metadata=found))

        m = re.match(r"^/library/metadata/(\d+)(?:/(children|allLeaves))?$", p)
        if m:
            rk, sub = m.groups()
            fault = DETAIL_SEASON_MODES.get(rk if sub == "children" else f"{rk}/{sub}")
            if fault:
                mode, seconds = fault
                if mode == "fail":
                    return self.not_found()
                time.sleep(seconds)
            if sub is None and FLAGS["fail_metadata_once"] == rk:
                FLAGS["fail_metadata_once"] = ""
                return self.send_json(container(size=0, error="mock metadata failure"), 404)
            if sub is None and rk in (DETAIL_ERROR_KEY, DETAIL_GONE_KEY, DETAIL_FLAKY_KEY, DETAIL_SLOW_KEY, DETAIL_LONG_KEY):
                return self.detail_fault(rk)
            with LOCK:
                it = LIB.items.get(rk)
                if not it:
                    return self.not_found()
                if sub == "allLeaves":
                    leaves = [ep for season in (LIB.children_of(rk) or []) for ep in (LIB.children_of(season["ratingKey"]) or [])]
                    payload = container(size=len(leaves), totalSize=len(leaves), key=rk, title1=it["title"],
                                        title2=it["title"], viewGroup="episode", Metadata=[LIB.render(k) for k in leaves])
                elif sub == "children":
                    kids = LIB.children_of(rk) or []
                    payload = container(size=len(kids), totalSize=len(kids), key=rk, title1=it.get("grandparentTitle") or it["title"],
                                        title2=it["title"], viewGroup=("season" if it["type"] == "show" else "episode"),
                                        Metadata=[LIB.render(k) for k in kids])
                else:
                    payload = container(size=1, Metadata=[LIB.render(it, full=True)])
            return self.send_json(payload)

        m = re.match(r"^/library/metadata/\d+/(thumb|art|clearLogo)(?:/\d+)?$", p) or re.match(r"^/actors/[a-z0-9-]+\.jpg$", p)
        if m:
            return self.send_picture(resolve_image(p))

        if p == "/photo/:/transcode":
            return self.send_picture(resolve_image(one("url", "")))

        if re.match(r"^/library/parts/\d+/\d+/(?:file|original)\.\w+$", p):
            if FLAGS["fail_parts"]:
                return self.send_json(container(size=0, error="mock part failure"), 500)
            if p.endswith("/original.mkv"):
                if original.is_torn(p):
                    return self.send_bytes(original.TORN_FILE, "video/x-matroska")
                return self.send_file(original.FILM, "video/x-matroska", ranged=True)
            return self.send_file(os.path.join(ASSETS, "clip.mp4"), "video/mp4", ranged=True)

        if re.match(r"^/library/parts/\d+/indexes/sd$", p):
            index = None if FLAGS["no_indexes"] else index_file()
            return self.send_bytes(index, "application/octet-stream") if index else self.not_found()

        m = re.match(r"^/library/parts/\d+/indexes/sd/(\d+)$", p)
        if m:
            still = None if FLAGS["no_indexes"] else index_still(int(m.group(1)))
            if not still:
                return self.not_found()
            self.send_response(200)
            self.send_header("Content-Type", "image/jpeg")
            self.send_header("Content-Length", str(len(still)))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(still)
            return

        m = re.match(r"^/library/parts/(\d+)$", p)
        if m:
            if self.command == "PUT":
                number = lambda name: int(q[name][0]) if q.get(name) else None
                with LOCK:
                    LIB.select_streams(int(m.group(1)), audio=number("audioStreamID"), subtitle=number("subtitleStreamID"))
            return self.send_empty()

        m = re.match(r"^/library/streams/(\d+)$", p)
        if m:
            body = (original.subtitle() if original.holds(m.group(1)) else SRT).encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)
            return

        if p == "/hubs":
            hubs_mode = env("MOCK_HUBS_MODE", "ok")
            if hubs_mode == "error":
                return self.send_json(container(size=0, error="mock hubs error"), 404)
            if hubs_mode == "unavailable":
                return self.send_json(container(size=0, error="mock hubs unavailable"), 503)
            if hubs_mode == "slow":
                time.sleep(4)
            if hubs_mode == "empty":
                return self.send_json(container(size=0, allowSync=True, identifier="com.plexapp.plugins.library", Hub=[]))
            count = int(one("count", "20"))
            with LOCK:
                continuing = [] if env("MOCK_HOME_NO_CONTINUE") == "1" else LIB.continue_watching()[:count]
                hubs = [hub("home.continue", "Continue Watching", continuing),
                        hub("home.ondeck", "On Deck", [LIB.items[r] for r in LIB.deck_keys()][:count]),
                        hub("home.recentlyadded", "Recently Added", LIB.recently_added()[:max(count, 16)])]
                if env("MOCK_HOME_LONG_HERO") == "1":
                    lengthen_first_continue_item(hubs[0])
                if env("MOCK_HOME_LONG_ONLY") == "1":
                    keep_long_titles(hubs)
                payload = container(size=len(hubs), allowSync=True, identifier="com.plexapp.plugins.library", Hub=hubs)
            return self.send_json(payload)

        m = re.match(r"^/hubs/sections/(\d+)$", p)
        if m and m.group(1) in library.SECTIONS:
            sid = m.group(1)
            kind = library.SECTIONS[sid][1]
            pool = {i["ratingKey"] for i in section_items(sid)}
            with LOCK:
                cont = [i for i in LIB.continue_watching()
                        if i["ratingKey"] in pool or i.get("grandparentRatingKey") in pool]
                deck = [LIB.items[r] for r in LIB.deck_keys()
                        if LIB.items[r].get("grandparentRatingKey") in pool or r in pool]
                recent = [i for i in LIB.recently_added() if i["ratingKey"] in pool][:16]
                pre = "movie" if kind == "movie" else "tv"
                hubs = [hub(f"{pre}.inprogress", "Continue Watching", cont, kind)]
                if kind == "show":
                    hubs.append(hub("tv.ondeck", "On Deck", deck, "episode"))
                hubs.append(hub(f"{pre}.recentlyadded", "Recently Added", recent, kind))
                payload = container(size=len(hubs), librarySectionID=int(sid), librarySectionTitle=library.SECTIONS[sid][0],
                                    Hub=hubs)
            return self.send_json(payload)

        if p == "/library/onDeck":
            with LOCK:
                items = [LIB.render(LIB.items[r]) for r in LIB.deck_keys()]
            return self.send_json(container(size=len(items), totalSize=len(items), Metadata=items))

        if p == "/library/recentlyAdded":
            with LOCK:
                c, page = paged(LIB.recently_added(), q)
                c["Metadata"] = [LIB.render(i) for i in page]
            return self.send_json({"MediaContainer": c})

        if p == "/hubs/search":
            if env("MOCK_FAIL_SEARCH") == "1":
                return self.not_found()
            hubs = search_hubs(one("query", ""))
            return self.send_json(container(size=len(hubs), Hub=hubs))

        if p == "/status/sessions/history/all":
            if env("MOCK_HISTORY_ERROR") == "1":
                return self.send_json(container(size=0), 404)
            slow_sections = env_sections("MOCK_SLOW_HISTORY_SECTIONS")
            if one("librarySectionID") in slow_sections or ("all" in slow_sections and not one("librarySectionID")):
                time.sleep(int(env("MOCK_SLOW_HISTORY_MS", "0") or 0) / 1000)
            with LOCK:
                rows = list(LIB.history)
                if env("MOCK_HOUSEHOLD") == "1":
                    rows = household_rows()
                if env("MOCK_NO_HISTORY") == "1":
                    rows = []
                sid = one("librarySectionID")
                if sid:
                    rows = [r for r in rows if str(r["librarySectionID"]) == sid]
                if (one("sort") or "viewedAt:desc").endswith(":asc"):
                    rows.sort(key=lambda r: r["viewedAt"])
                c, page = paged(rows, q)
                c["Metadata"] = page
            return self.send_json({"MediaContainer": c})

        if p.startswith("/video/:/transcode/universal/"):
            return self.transcode(p, q)

        self.not_found()

    def transcode(self, p, q):
        """The universal transcoder: start.m3u8 opens a session whose segments live under session/<id>/, like a real server's,
        so a session reaped with /mock/reap answers 404 for its segments and pings, as a server answers for a session it dropped.
        The newest session a client started is the one a stopped timeline report from that client ends, as Plex ends it."""
        rest = p[len("/video/:/transcode/universal/"):]
        session = (q.get("session") or [""])[0]
        if rest.startswith("session/"):
            parts = rest.split("/", 2)
            if len(parts) < 3 or parts[1] in REAPED_SESSIONS:
                return self.not_found()
            if parts[2].startswith("vtt-"):
                return self.send_subtitle_rendition(parts[2])
            if parts[2] == "index.m3u8" and parts[1] in SESSION_TIMELINES:
                return self.send_text(self.plex_timeline_playlist("", *SESSION_TIMELINES[parts[1]]), HLS_TYPES[".m3u8"])
            return self.send_hls_file(parts[2], SESSION_FILMS.get(parts[1], "hls"))
        name = rest.rsplit("/", 1)[-1]
        if name == "ping":
            return self.not_found() if session in REAPED_SESSIONS else self.send_empty()
        if name == "start.m3u8":
            if FLAGS["fail_transcode"]:
                return self.send_json(container(size=0, error="mock transcode failure"), 500)
            REAPED_SESSIONS.discard(session)
            client = (q.get("X-Plex-Client-Identifier") or [self.headers.get("X-Plex-Client-Identifier", "")])[0]
            if client:
                CLIENT_TRANSCODES[client] = session
            path = (q.get("path") or [""])[0]
            if FLAGS["plex_timeline"]:
                SESSION_TIMELINES[session] = (path.rsplit("/", 1)[-1], int((q.get("offset") or ["0"])[0] or 0))
            else:
                SESSION_TIMELINES.pop(session, None)
            SESSION_FILMS[session] = film_of(path.rsplit("/", 1)[-1])
            subtitle = None
            if (q.get("subtitles") or ["auto"])[0] != "none":
                with LOCK:
                    subtitle = LIB.streamed_subtitle(path.rsplit("/", 1)[-1])
            return self.send_master(session, subtitle)
        if name == "stop":
            return self.send_empty()
        if name == "decision":
            return self.send_decision(q)
        return self.send_hls_file(name)

    def send_decision(self, q):
        """The transcoder's decision for a stream about to start. MOCK_REFUSE_STREAM=1 refuses it the way a server refuses a
        remote stream that no pass covers."""
        if env("MOCK_REFUSE_STREAM") == "1":
            return self.send_json(container(size=0, generalDecisionCode=2000,
                                            generalDecisionText="Remote streaming requires a Plex Pass or a Remote Watch Pass."))
        burn = (q.get("subtitles") or ["auto"])[0] == "burn"
        streams = [{"streamType": 1, "decision": "transcode" if burn else "copy"}, {"streamType": 2, "decision": "copy"}]
        if burn:
            streams.append({"streamType": 3, "decision": "burn"})
        return self.send_json(container(size=1, generalDecisionCode=1001, generalDecisionText="Direct play not available; Conversion OK.",
                                        transcodeDecisionCode=1001, transcodeDecisionText="Direct play not available; Conversion OK.",
                                        Metadata=[{"Media": [{"Part": [{"decision": "transcode", "Stream": streams}]}]}]))

    def send_hls_file(self, name, film="hls"):
        hls = os.path.join(ASSETS, film, name)
        kind = HLS_TYPES.get(os.path.splitext(hls)[1])
        if kind and os.path.isfile(hls):
            return self.send_file(hls, kind)
        return self.send_empty()

    def send_master(self, session, subtitle=None):
        """A master playlist like a real server's: the session's media playlist under session/<id>/, which a downloader follows
        to the segment list, plus, when a text subtitle is selected and the client takes WebVTT, the subtitle as a WebVTT
        rendition declared after the variant as the server writes it."""
        if not subtitle:
            if session not in SESSION_TIMELINES and not os.path.isfile(os.path.join(ASSETS, "hls", "index.m3u8")):
                return self.not_found()
            lines = ["#EXTM3U", "#EXT-X-STREAM-INF:PROGRAM-ID=1,BANDWIDTH=2802000,RESOLUTION=1920x1080", f"session/{session}/index.m3u8"]
            return self.send_text("\n".join(lines) + "\n", HLS_TYPES[".m3u8"])
        lines = [
            "#EXTM3U",
            '#EXT-X-STREAM-INF:PROGRAM-ID=1,BANDWIDTH=2802000,RESOLUTION=1920x1080,SUBTITLES="vtt-base"',
            f"session/{session}/index.m3u8",
            f'#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="vtt-base",LANGUAGE="{subtitle["languageCode"]}",NAME="Default",DEFAULT=YES,'
            f'AUTOSELECT=YES,FORCED=NO,URI="session/{session}/vtt-{subtitle["id"]}/index.m3u8"',
        ]
        self.send_text("\n".join(lines) + "\n", HLS_TYPES[".m3u8"])

    def send_subtitle_rendition(self, name):
        """The WebVTT rendition of a session: one segment that holds every cue of the clip."""
        folder, _, file = name.partition("/")
        if file == "index.m3u8":
            body = ("#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:150\n#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:VOD\n"
                    "#EXTINF:150.0,\n0.vtt\n#EXT-X-ENDLIST\n")
            return self.send_text(body, HLS_TYPES[".m3u8"])
        if file == "0.vtt":
            label = folder.removeprefix("vtt-")
            cues = [block.split("\n", 1)[1].replace(",", ".", 2) for block in SRT.strip().split("\n\n")]
            cues = [cue.replace("We should not be out here.", f"We should not be out here. [{label}]") for cue in cues]
            return self.send_text("WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:0,LOCAL:00:00:00.000\n\n" + "\n\n".join(cues) + "\n", "text/vtt")
        return self.not_found()

    def send_text(self, text, kind):
        body = text.encode("utf-8")
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def plex_timeline_playlist(self, prefix, rk, offset):
        """A media playlist shaped like a real server's (`plex_timeline=1`): it spans the whole item, the clip repeated
        behind discontinuities until it covers the item's duration, and starts the player at the transcode's offset, so
        the player's clock reads the item's own position rather than zero at the offset."""
        with open(os.path.join(ASSETS, "hls", "index.m3u8"), encoding="utf-8") as playlist:
            lines = [line.strip() for line in playlist.read().splitlines()]
        segments, pending, init = [], None, None
        for line in lines:
            if line.startswith("#EXT-X-MAP:") and 'URI="' in line:
                init = line.split('URI="', 1)[1].split('"', 1)[0]
            elif line.startswith("#EXTINF:"):
                pending = float(line[len("#EXTINF:"):].split(",", 1)[0])
            elif line and not line.startswith("#") and pending is not None:
                segments.append((pending, line))
                pending = None
        clip = sum(duration for duration, _ in segments) or 1
        with LOCK:
            item_ms = (LIB.items.get(rk) or {}).get("duration") or 2_700_000
        repeats = max(1, int(-(-(item_ms / 1000) // clip)))
        out = ["#EXTM3U", "#EXT-X-VERSION:7", f"#EXT-X-TARGETDURATION:{int(max(d for d, _ in segments)) + 1}",
               "#EXT-X-MEDIA-SEQUENCE:0", "#EXT-X-PLAYLIST-TYPE:VOD"]
        if offset > 0:
            out.append(f"#EXT-X-START:TIME-OFFSET={offset},PRECISE=YES")
        for index in range(repeats):
            if index > 0:
                out.append("#EXT-X-DISCONTINUITY")
            if init:
                out.append(f'#EXT-X-MAP:URI="{prefix}{init}"')
            for duration, uri in segments:
                out += [f"#EXTINF:{duration:.6f},", prefix + uri]
        out.append("#EXT-X-ENDLIST")
        return "\n".join(out) + "\n"

    def detail_fault(self, rk):
        if rk == DETAIL_ERROR_KEY:
            return self.not_found()
        if rk == DETAIL_GONE_KEY:
            return self.send_json(container(size=0))
        if rk in (DETAIL_SLOW_KEY, DETAIL_LONG_KEY):
            if rk == DETAIL_SLOW_KEY:
                time.sleep(DETAIL_SLOW_SECONDS)
            with LOCK:
                payload = LIB.render(LIB.items[DETAIL_SLOW_SOURCE], full=True)
            if rk == DETAIL_LONG_KEY:
                payload["summary"] = " ".join([payload["summary"]] * 4)
            payload["ratingKey"] = rk
            return self.send_json(container(size=1, Metadata=[payload]))
        with LOCK:
            if DETAIL_FLAKY["left"] > 0:
                DETAIL_FLAKY["left"] -= 1
                return self.not_found()
            payload = LIB.render(LIB.items[DETAIL_FLAKY_SOURCE], full=True)
        payload["ratingKey"] = rk
        return self.send_json(container(size=1, Metadata=[payload]))

    def plextv(self, p, q):
        if p == "/api/v2/pins" and self.command == "POST":
            fields = self.form()
            strong = fields.get("strong", ["false"])[0].lower() == "true"
            product = fields.get("X-Plex-Product", ["Crucible"])[0]
            client_id = fields.get("X-Plex-Client-Identifier", [self.headers.get("X-Plex-Client-Identifier", "")])[0]
            with LOCK:
                pin = new_pin(strong, product, client_id)
                return self.send_json(pin_payload(pin), 201)
        m = re.match(r"^/api/v2/pins/(\d+)$", p)
        if m and self.command == "GET":
            with LOCK:
                pin = PINS.get(int(m.group(1)))
                if not pin:
                    return self.send_json({"errors": [{"code": 1020, "message": "Code not found or expired"}]}, 404)
                if pin_expired(pin):
                    return self.send_json({"errors": [{"code": 1020, "message": "Code not found or expired"}]}, 404)
                return self.send_json(poll_pin(pin))
        if p == "/api/v2/resources":
            return self.send_json(plextv_resources(self.headers.get("X-Plex-Token")))
        if p == "/api/v2/home/users":
            return self.send_json(home_users())
        m = re.match(r"^/api/v2/home/users/([^/]+)/switch$", p)
        if m and self.command == "POST":
            fields = self.form()
            switched = switch_home_user(m.group(1), (fields.get("pin") or [None])[0])
            if switched is None:
                return self.send_json({"errors": [{"code": 1041, "message": "Invalid PIN"}]}, 401)
            return self.send_json(switched, 201)
        if p == "/mock/tokens":
            with LOCK:
                if (q.get("clear") or [""])[0] == "1":
                    SERVER_TOKENS.clear()
                return self.send_json({"tokens": list(dict.fromkeys(SERVER_TOKENS))})
        if p == "/api/v2/user":
            return self.send_json(plextv_user())
        if p == "/mock/reset":
            reset_state()
            return self.send_json({"reset": True})
        if p == "/mock/eventsource":
            with EVENT_LOCK:
                return self.send_json({"listeners": len(EVENT_LISTENERS)})
        if p == "/mock/event":
            kind = (q.get("kind") or [""])[0]
            item = (q.get("item") or [""])[0]
            if kind == "library":
                it = LIB.items.get(item, {})
                types = {"movie": 1, "show": 2, "season": 3, "episode": 4}
                publish("timeline", {"TimelineEntry": [{"identifier": "com.plexapp.plugins.library",
                                                        "sectionID": str(it.get("librarySectionID", "")), "itemID": item,
                                                        "type": types.get(it.get("type"), 1), "title": it.get("title", ""),
                                                        "state": 5}]})
            elif kind == "stopped":
                publish("playing", {"PlaySessionStateNotification": [{"sessionKey": "9", "clientIdentifier": (q.get("client") or ["elsewhere"])[0],
                                                                       "ratingKey": item, "key": f"/library/metadata/{item}",
                                                                       "viewOffset": 0, "state": "stopped"}]})
            else:
                return self.send_json({"error": "kind is library or stopped"}, 400)
            return self.send_json({"published": kind})
        if p == "/mock/reap":
            session = (q.get("session") or [""])[0]
            if session:
                REAPED_SESSIONS.add(session)
            return self.send_json({"reaped": sorted(REAPED_SESSIONS)})
        if p == "/mock/env":
            if q.get("reset", [""])[0] == "1":
                OVERRIDES.clear()
            for name, values in q.items():
                if name.startswith("MOCK_"):
                    if values[0] == "":
                        OVERRIDES.pop(name, None)
                    else:
                        OVERRIDES[name] = values[0]
            return self.send_json(OVERRIDES)
        if p == "/mock/log":
            needle = (q.get("q") or [""])[0]
            return self.send_json([line for line in list(REQUEST_LOG) if needle in line])
        if p == "/mock/flags":
            for name in FLAGS:
                if name in q:
                    value = q[name][0]
                    if name == "latency_ms":
                        FLAGS[name] = int(value)
                    elif name in ("fail_metadata_once", "original", "torn"):
                        FLAGS[name] = "" if value == "0" else value
                    else:
                        FLAGS[name] = value == "1"
            apply_flags()
            return self.send_json(FLAGS)
        if p == "/mock/plextv-config":
            with LOCK:
                return self.send_json(configure_plextv(q))
        if p == "/mock/detail-reset":
            with LOCK:
                DETAIL_FLAKY["left"] = DETAIL_FLAKY_FAILURES
                DETAIL_SEASON_MODES.clear()
                progress = LIB.items[DETAIL_PROGRESS_KEY]
                progress.pop("viewCount", None)
                progress["viewOffset"] = DETAIL_PROGRESS_OFFSET
            return self.send_json({"reset": True})
        if p == "/mock/detail-season":
            key = q.get("key", [""])[0]
            mode = q.get("mode", ["ok"])[0]
            seconds = float(q.get("seconds", ["5"])[0])
            with LOCK:
                if mode == "ok":
                    DETAIL_SEASON_MODES.pop(key, None)
                else:
                    DETAIL_SEASON_MODES[key] = (mode, seconds)
            return self.send_json({"season": key, "mode": mode})
        if p == "/mock/arrive":
            with LOCK:
                episode = LIB.items.get((q.get("ratingKey") or [""])[0])
                if not episode or episode.get("type") != "episode":
                    return self.send_json({"arrived": False, "error": "no such episode"}, 404)
                now = int(time.time())
                episode["addedAt"] = now
                episode.pop("viewCount", None)
                episode.pop("viewOffset", None)
                for key in (episode.get("parentRatingKey"), episode.get("grandparentRatingKey")):
                    if key in LIB.items:
                        LIB.items[key]["addedAt"] = now
            return self.send_json({"arrived": True, "ratingKey": episode["ratingKey"], "addedAt": now})
        if p == "/mock/approve":
            code = (q.get("code", [""])[0]).lower()
            with LOCK:
                pin = next((x for x in PINS.values() if x["code"].lower() == code), None)
                if not pin:
                    return self.send_json({"approved": False, "error": "unknown code"}, 404)
                pin["approved"] = True
            return self.send_json({"approved": True, "id": pin["id"]})
        self.not_found()

    def playlists(self, p, q):
        method = self.command
        parts = p.strip("/").split("/")
        one = lambda k, d=None: q.get(k, [d])[0]
        keys_of = lambda uri: [k for k in (uri.split("/library/metadata/")[-1].split(",") if "/library/metadata/" in uri else []) if k]
        with LOCK:
            if method == "GET" and len(parts) == 1:
                return self.send_json(container(size=len(LIB.playlists), Metadata=[LIB.playlist_json(x) for x in LIB.playlists]))
            if method == "POST" and len(parts) == 1:
                keys = keys_of(one("uri", ""))
                if not one("title") or not keys:
                    return self.send_empty(400)
                made = LIB.add_playlist(one("title"), keys)
                return self.send_json(container(size=1, Metadata=[LIB.playlist_json(made)]))
            playlist = next((x for x in LIB.playlists if x["ratingKey"] == parts[1]), None)
            if not playlist:
                return self.not_found()
            if method == "DELETE" and len(parts) == 2:
                LIB.playlists.remove(playlist)
                return self.send_empty()
            if method == "PUT" and len(parts) == 2:
                playlist["summary"] = one("summary", "")
                return self.send_empty()
            if len(parts) >= 3 and parts[2] == "items":
                entries = playlist["entries"]
                if method == "GET" and len(parts) == 3:
                    rows = []
                    for e in entries:
                        row = LIB.render(LIB.items[e["ratingKey"]])
                        row["playlistItemID"] = e["itemID"]
                        rows.append(row)
                    start = int(one("X-Plex-Container-Start", "0"))
                    size = int(one("X-Plex-Container-Size", str(len(rows) or 1)))
                    page = rows[start:start + size]
                    return self.send_json(container(size=len(page), totalSize=len(rows), offset=start, key=playlist["ratingKey"],
                                                    title=playlist["title"], Metadata=page))
                if method == "PUT" and len(parts) == 3:
                    LIB.add_to_playlist(playlist, keys_of(one("uri", "")))
                    return self.send_json(container(size=1, Metadata=[LIB.playlist_json(playlist)]))
                if method == "DELETE" and len(parts) == 4:
                    playlist["entries"] = [e for e in entries if str(e["itemID"]) != parts[3]]
                    return self.send_empty()
                if method == "PUT" and len(parts) == 5 and parts[4] == "move":
                    moved = next((e for e in entries if str(e["itemID"]) == parts[3]), None)
                    if not moved:
                        return self.not_found()
                    entries.remove(moved)
                    after = one("after")
                    index = next((i + 1 for i, e in enumerate(entries) if str(e["itemID"]) == after), 0) if after else 0
                    entries.insert(index, moved)
                    return self.send_empty()
        self.not_found()

    def handle_state(self, p, q):
        one = lambda k, d=None: q.get(k, [d])[0]
        if p == "/:/scrobble":
            rk = one("key", "")
            LIB.mark_watched(rk, True)
            it = LIB.items.get(rk)
            if it and it["type"] in ("movie", "episode"):
                entry = LIB._entry(it, int(time.time()))
                last = max((int(r["historyKey"].rsplit("/", 1)[-1]) for r in LIB.history if r.get("historyKey")), default=0)
                entry["historyKey"] = f"/status/sessions/history/{last + 1}"
                LIB.history.insert(0, entry)
        elif p == "/:/unscrobble":
            LIB.mark_watched(one("key", ""), False)
        elif p == "/:/rate":
            it = LIB.items.get(one("key", ""))
            half_stars = int(one("rating", "-1"))
            if it and 1 <= half_stars <= 10:
                it["userRating"] = float(half_stars)
            elif it:
                it.pop("userRating", None)
        elif p == "/:/timeline":
            LIB.set_progress(one("ratingKey", ""), int(one("time", "0")), int(one("duration", "0")), one("state", ""))
            rk = one("ratingKey", "")
            if one("state", "") == "stopped":
                self.end_client_transcode()
            publish("playing", {"PlaySessionStateNotification": [{
                "sessionKey": "1", "clientIdentifier": self.headers.get("X-Plex-Client-Identifier", ""), "ratingKey": rk,
                "key": f"/library/metadata/{rk}", "viewOffset": int(one("time", "0")), "state": one("state", "")}]})
        elif p == "/:/progress":
            rk = (one("key", "") or "").rsplit("/", 1)[-1]
            it = LIB.items.get(rk)
            if it:
                LIB.set_progress(rk, int(one("time", "0")), it.get("duration", 0), "playing")

    def end_client_transcode(self):
        """Plex keeps one streaming session per client and a stopped report ends it, whichever item the report names: the
        transcode the client started last is stopped even when it plays another item than the one reported stopped."""
        session = CLIENT_TRANSCODES.pop(self.headers.get("X-Plex-Client-Identifier", ""), None)
        if session:
            REAPED_SESSIONS.add(session)

    def section(self, sid, what, bucket, q):
        title, kind = library.SECTIONS[sid]
        with LOCK:
            items = section_items(sid)
            if what is None:
                return self.send_json(container(size=1, Directory=[{"key": sid, "type": kind, "title": title}]))
            if what == "all" and (q.get("type") or [""])[0] == "4":
                if q.get("show.id"):
                    episodes = [ep for season in (LIB.children_of(q["show.id"][0]) or []) for ep in (LIB.children_of(season["ratingKey"]) or [])]
                else:
                    episodes = [ep for ep in (LIB.items.get(key) for key in (q.get("id") or [""])[0].split(",")) if ep]
                c, page = paged(episodes, q, librarySectionID=int(sid), viewGroup="episode")
                c["Metadata"] = [LIB.render(i) for i in page]
                return self.send_json({"MediaContainer": c})
            if what == "all":
                if env("MOCK_FAIL_GENRE") == "1" and q.get("genre"):
                    return self.not_found()
                items = filter_facets(filter_actor(filter_genre(items, (q.get("genre") or [None])[0]), (q.get("actor") or [None])[0]), q)
                if sid in env_sections("MOCK_FAIL_SECTIONS"):
                    return self.not_found()
                items = filter_watch(filter_genre(items, (q.get("genre") or [None])[0]), q)
                if q.get("id"):
                    wanted = set(q["id"][0].split(","))
                    items = [i for i in items if i["ratingKey"] in wanted]
                items = sorted_items(items, (q.get("sort") or [None])[0])
                c, page = paged(items, q, librarySectionID=int(sid), librarySectionTitle=title, title1=title,
                                viewGroup=kind)
                c["Metadata"] = [LIB.render(i) for i in page]
                return self.send_json({"MediaContainer": c})
            if what == "firstCharacter":
                counts = {}
                for i in items:
                    letter = i["titleSort"][:1].upper()
                    letter = letter if letter.isalpha() else "#"
                    counts[letter] = counts.get(letter, 0) + 1
                dirs = [{"key": k, "title": k, "size": counts[k]} for k in sorted(counts, key=lambda k: ("\uffff" if k == "#" else k))]
                return self.send_json(container(size=len(dirs), title1=title, Directory=dirs))
            if what in ("decade", "contentRating", "resolution"):
                values = sorted({v for v in (facet_value(what, i) for i in items) if v}, reverse=(what == "decade"))
                dirs = [{"key": v, "title": f"{v}s" if what == "decade" else v} for v in values]
                return self.send_json(container(size=len(dirs), title1=title, Directory=dirs))
            if what == "genre":
                present = sorted({g for i in items for g in i["_genres"]})
                dirs = [{"key": library.GENRE_ID[g], "title": g, "type": "genre",
                         "fastKey": f"/library/sections/{sid}/all?genre={library.GENRE_ID[g]}"} for g in present]
                return self.send_json(container(size=len(dirs), allowSync=False, title1=title, Directory=dirs))
            if what == "folder":
                if bucket is None:
                    dirs = [{"key": f"/library/sections/{sid}/folder/{b[0]}", "title": b[0]}
                            for b in folder_buckets(sid) if any(b[1] <= i["titleSort"][:1].upper() <= b[2] for i in items)]
                    return self.send_json(container(size=len(dirs), title1=title, Directory=dirs))
                b = next((b for b in folder_buckets(sid) if b[0] == bucket), None)
                if not b:
                    return self.not_found()
                sel = sorted((i for i in items if b[1] <= i["titleSort"][:1].upper() <= b[2]), key=lambda i: i["titleSort"])
                return self.send_json(container(size=len(sel), title1=title, title2=bucket, Metadata=[LIB.render(i) for i in sel]))
        self.not_found()


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = "localhost", self.server_address[1]


def main():
    srv = Server(("0.0.0.0", PORT), Handler)
    threading.Thread(target=livetv.ensure_assets, daemon=True).start()
    sys.stderr.write(f"Mock Plex server '{library.SERVER_NAME}' on :{PORT}, {len(LIB.items)} items, {len(LIB.history)} history rows\n")
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
