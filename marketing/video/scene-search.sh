#!/usr/bin/env bash
# The README's film: on Apple TV a scene is described, found and played, as tv/UITests/SearchTests.testFilmOfASearchInOwnWords
# walks it over the mock library while the simulator is recorded.
#
#   scene-search.sh footage                                record what the episode shows (lighthouse.py) and start a mock server
#                                                          that plays it, on MOCK_PORT
#   scene-search.sh take <take.mov> [Class/test]           record one walk, that one unless another test is named (LandingFilmTests has
#                                                          the site's); NAME and MAC as tv/scripts/tv.sh takes them
#   scene-search.sh cut <take.mov> <out> <from:to[:speed]>…  those stretches of the take joined, as an animated picture GitHub
#                                                          plays by itself (<out>.webp) and as a film (<out>.mp4)
#   scene-search.sh clear                                  stop that mock server and delete what footage and take left on the Mac
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
MAC=${MAC:-mac}
export NAME=${NAME:-CrucibleFilm}
REMOTE_TAKE=/tmp/crucible-scene-search.mov
export MOCK_PORT=${MOCK_PORT:-32614}
FILM_MOCK=Dev/ios/crucible-film-mock
WIDTH=${WIDTH:-1000}
RATE=${RATE:-20}

udid() {
  ssh -o BatchMode=yes "$MAC" "xcrun simctl list devices" < /dev/null | sed -nE "s/^ +CrucibleTV-$NAME \(([0-9A-F-]{36})\).*/\1/p" | head -1
}

take() {
  local sim
  sim=$(udid)
  ssh -o BatchMode=yes "$MAC" "rm -f $REMOTE_TAKE; exec xcrun simctl io $sim recordVideo --codec=hevc --force $REMOTE_TAKE" < /dev/null &
  sleep 2
  "$ROOT/tv/scripts/tv.sh" uitest -only "${2:-SearchTests/testFilmOfASearchInOwnWords}" || true
  ssh -o BatchMode=yes "$MAC" "pkill -INT -f '[r]ecordVideo.*crucible-scene-search'; sleep 3" < /dev/null
  wait || true
  scp -q "$MAC:$REMOTE_TAKE" "$1"
  ffprobe -v error -show_entries stream=width,height,nb_frames,duration -of csv=p=0 "$1"
}

footage() {
  local loop
  loop=$(mktemp --suffix=.mp4)
  python3 "$ROOT/marketing/video/lighthouse.py" "$ROOT/marketing/mock/assets/backdrop_2001.jpg" "$loop"
  ssh -o BatchMode=yes "$MAC" "mkdir -p ~/$FILM_MOCK" < /dev/null
  rsync -a --exclude clip.mp4 --exclude __pycache__ "$ROOT/marketing/mock/" "$MAC:$FILM_MOCK/"
  scp -q "$loop" "$MAC:$FILM_MOCK/loop.mp4"
  rm "$loop"
  ssh -o BatchMode=yes "$MAC" "export PATH=/opt/homebrew/bin:\$PATH; cd ~/$FILM_MOCK \
    && ffmpeg -v error -y -stream_loop 59 -i loop.mp4 -c copy -movflags +faststart assets/clip.mp4 && rm loop.mp4 \
    && { env PORT=$MOCK_PORT nohup python3 server.py > server.log 2>&1 < /dev/null & echo \$! > film.pid; }" < /dev/null
}

film() {
  local take=$1 out=$2 piece from to speed graph="" joined="" count=0
  shift 2
  for piece in "$@"; do
    IFS=: read -r from to speed <<< "$piece"
    graph+="[0:v]trim=$from:$to,setpts=(PTS-STARTPTS)/${speed:-1}[p$count];"
    joined+="[p$count]"
    count=$((count + 1))
  done
  ffmpeg -v error -y -i "$take" -filter_complex "$graph${joined}concat=n=$count,fps=60,scale=1920:-2:flags=lanczos" \
    -c:v libx264 -crf 17 -pix_fmt yuv420p -movflags +faststart -an "$out.mp4"
  ffmpeg -v error -y -i "$out.mp4" -vf "fps=$RATE,scale=$WIDTH:-2:flags=lanczos" -c:v libwebp_anim -quality "${QUALITY:-70}" \
    -compression_level 6 -loop 0 -an "$out.webp"
  ls -l "$out.webp" "$out.mp4"
}

clear_mac() {
  ssh -o BatchMode=yes "$MAC" "[ -f ~/$FILM_MOCK/film.pid ] && kill \$(cat ~/$FILM_MOCK/film.pid); rm -rf ~/$FILM_MOCK $REMOTE_TAKE" < /dev/null
}

case ${1:-} in
  footage) footage ;;
  take) take "$2" "${3:-}" ;;
  cut) shift; film "$@" ;;
  clear) clear_mac ;;
  *) sed -n '2,13p' "$0"; exit 2 ;;
esac
