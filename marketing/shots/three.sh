#!/usr/bin/env bash
# The screens 3.0 brings, from the mock Plex server and a real Jellyfin server with the made-up library.
#
#   CRUCIBLE_JELLYFIN=http://ADDRESS:18096 marketing/shots/three.sh
#
# The Jellyfin server is the one of marketing/mock/jellyfin/README.md, at an address the Mac reaches. It stands beside Nimbus as Harbor.
# APP_LANGUAGE, APP_LOCALE, NAME and the rest go on to run.sh; CRUCIBLE_ONLY=01-home,25-original takes only those. An iPad is
# DEVICE_TYPE="iPad Pro 13-inch (M5)", made ready beforehand by turn-ipad.sh; an iPhone Duo is
# DEVICE_TYPE="iPhone Duo" with a DUO_STATE of duo-run.sh. Two runs at once need a Jellyfin server each, as Noor hosts on one at a time.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
: "${CRUCIBLE_JELLYFIN:?the address of a Jellyfin server the Mac reaches}"

seat=$(python3 - "$CRUCIBLE_JELLYFIN" << 'PY'
import json
import sys
import urllib.parse
import urllib.request

address = sys.argv[1].rstrip("/")
client = 'MediaBrowser Client="Crucible", Device="Pictures", DeviceId="crucible-pictures", Version="3.0"'
asked = urllib.request.Request(address + "/Users/AuthenticateByName", json.dumps({"Username": "Marcus", "Pw": "fixture"}).encode(),
                               {"Authorization": client, "Content-Type": "application/json"})
with urllib.request.urlopen(asked, timeout=30) as answer:
    account = json.load(answer)


def tell(method, path, body=None):
    """Says something to the server as the viewer, for what a run before this one left behind."""
    said = urllib.request.Request(address + path, json.dumps(body or {}).encode() if method == "POST" else None,
                                  {"Authorization": client + f', Token="{account["AccessToken"]}"', "Content-Type": "application/json"}, method=method)
    with urllib.request.urlopen(said, timeout=30) as heard:
        return json.loads(heard.read() or "null")


def film(name):
    """The film of that name, or nothing."""
    found = tell("GET", f"/Items?recursive=true&includeItemTypes=Movie&searchTerm={urllib.parse.quote(name)}")["Items"]
    return next((item for item in found if item["Name"] == name), None)


for begun in tell("GET", "/UserItems/Resume?searchTerm=Deep%20Field&limit=20")["Items"]:
    if begun["Name"] == "Deep Field":
        tell("DELETE", f'/UserPlayedItems/{begun["Id"]}')
for name, part in {"Undertow": 0.35, "Orbit Hotel": 0.6, "Northern Lights Out": 0.2}.items():
    if item := film(name):
        tell("POST", f'/UserItems/{item["Id"]}/UserData', {"PlaybackPositionTicks": int(item["RunTimeTicks"] * part), "Played": False})
print("|".join(["jellyfin", "Harbor", address, account["ServerId"], account["User"]["Id"], account["AccessToken"]]))
PY
)

node "$ROOT/marketing/shots/noor.mjs" "$CRUCIBLE_JELLYFIN" "Deep Field" 52 &
noor=$!
trap 'kill $noor 2> /dev/null || true' EXIT

only=${CRUCIBLE_ONLY:+CRUCIBLE_ONLY=$CRUCIBLE_ONLY}
SHOT_SCRIPT=three MOCK_ORIGINAL=1003 MOCK_ORIGINAL_DISC=1 LAUNCH_ENV="CRUCIBLE_PRO=lifetime CRUCIBLE_FIND=picture CRUCIBLE_SHOT_SERVERS=$seat $only" "$ROOT/marketing/shots/run.sh"
