#!/usr/bin/env bash
# The sidebar's demo video: the iPhone app in its own demo, walked by PhoneDebugWalk on the Mac's simulator while everything
# runs SLOW times slower than life (MIDGAR_FILM_SLOW, MidgarFilmPace), played back at life speed so no frame repeats, set in
# Apple's bezel by the frames CLI and laid over the store panels' backdrop with a caption (marketing/video/plate.py).
#
#   sidebar.sh take                              build, pose the demo, record the walk and print the take's runs of motion
#   sidebar.sh cut <out.mp4> <t0:dur> [<t0:dur>…]  join those stretches of the take, each from <t0> for <dur> life seconds,
#                                                frame them, caption them and write <out.mp4>
#
# A take's seconds are SLOW times life's: a run of motion that starts 36 s into a take slowed 12 times starts at 3 life
# seconds. A tab changes in one frame and its screen fills in a frame or two later, which the pacing gate reads as a stall,
# so a cut leaves those frames out: one stretch ends on the settled screen before, the next starts on the settled one after.
# NAME picks the checkout and simulator as ios/scripts/ios.sh does (default CrucibleFilm); MAC the build Mac; SLOW the pace
# (12); WALK the walk, in the film's seconds; HEADLINE and SUBHEAD the caption. The app is filmed under the version the
# store listing is staged for (VERSION) on a simulator named DEVICE_NAME for the take, since the sidebar and Crucible
# Server's page show both. Nothing is uploaded anywhere.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
MAC=${MAC:-mac}
export NAME=${NAME:-CrucibleFilm}
SLOW=${SLOW:-12}
WALK=${WALK:-"1.6:sidebar=drag,5.0:sidebar=library.1,7.4:sidebar=drag,9.4:sidebar=you.watchlist,11.6:tab=search,13.0:sidebar=drag,14.8:sidebar=end,16.6:sidebar=crucibleServer"}
WALK_SECONDS=${WALK_SECONDS:-21}
VERSION=${VERSION:-$(ls "$ROOT/store/metadata/ios/version" | sort -V | tail -1)}
DEVICE_NAME=${DEVICE_NAME:-iPhone}
HEADLINE=${HEADLINE:-"The sidebar, from every tab"}
SUBHEAD=${SUBHEAD:-"Every library, your lists and Crucible Server, one swipe away"}
BUNDLE_ID=com.guitaripod.crucible
REMOTE=Dev/ios/$NAME
FILM=$REMOTE/.ioslogs/film
APP=$REMOTE/.dd-iosapp/Build/Products/Debug-iphonesimulator/Crucible.app
SSH=(ssh -o BatchMode=yes)

remote() {
  "${SSH[@]}" "$MAC" "export PATH=\$HOME/.local/bin:/opt/homebrew/bin:\$PATH && cd ~ && $*" < /dev/null
}

udid() {
  remote "xcrun simctl list devices iOS" | sed -nE "s/^ +CrucibleIOS-$NAME \(([0-9A-F-]{36})\).*/\1/p" | head -1
}

# Launches the app with the given SIMCTL_CHILD_ variables, replacing a running one.
launch() {
  remote "xcrun simctl terminate $SIM $BUNDLE_ID 2>/dev/null; env $* xcrun simctl launch $SIM $BUNDLE_ID" > /dev/null
}

# The demo started from a fresh install with its welcome sheet and the sidebar's first look behind it, then the walk recorded.
take() {
  "$ROOT/ios/scripts/ios.sh" build
  SIM=$(udid)
  remote "xcrun simctl shutdown $SIM 2>/dev/null; xcrun simctl rename $SIM '$DEVICE_NAME'"
  trap 'remote "xcrun simctl rename $SIM CrucibleIOS-$NAME"' EXIT
  remote "mkdir -p $FILM && rm -rf $FILM/Crucible.app && cp -R $APP $FILM/Crucible.app \
    && plutil -replace CFBundleShortVersionString -string $VERSION $FILM/Crucible.app/Info.plist \
    && xcrun simctl bootstatus $SIM -b > /dev/null && xcrun simctl ui $SIM appearance dark \
    && xcrun simctl status_bar $SIM override --time 9:41 --batteryState charged --batteryLevel 100 --cellularMode active --cellularBars 4 --wifiBars 3 --operatorName '' \
    && xcrun simctl install $SIM $FILM/Crucible.app"
  launch SIMCTL_CHILD_CRUCIBLE_FRESH=1 SIMCTL_CHILD_CRUCIBLE_DEMO=pro "SIMCTL_CHILD_CRUCIBLE_WALK='5:sidebar,8:sidebar=close'"
  sleep 16
  remote "xcrun simctl terminate $SIM $BUNDLE_ID; rm -f $FILM/take.mov; uptime"
  remote "(xcrun simctl io $SIM recordVideo --codec=hevc --mask=ignored --force $FILM/take.mov > /dev/null 2>&1 & echo \$! > $FILM/recorder.pid); sleep 2"
  launch SIMCTL_CHILD_MIDGAR_FILM_SLOW=$SLOW "SIMCTL_CHILD_CRUCIBLE_WALK='$WALK'"
  sleep $((WALK_SECONDS * SLOW + 8))
  remote "kill -INT \$(cat $FILM/recorder.pid); while kill -0 \$(cat $FILM/recorder.pid) 2>/dev/null; do sleep 0.3; done; rm $FILM/recorder.pid; \
    xcrun simctl terminate $SIM $BUNDLE_ID; python3 Dev/preview-kit/motion.py $FILM/take.mov"
}

# The take's stretches at life speed, joined, in the bezel, over the plate.
cut_film() {
  local out=$1 place stretch number=0
  shift
  scp -q -o BatchMode=yes "$ROOT/marketing/video/plate.py" "$ROOT/marketing/store/compose.py" "$MAC:$FILM/"
  remote "cd $FILM && rm -rf framed part-*.mov parts.txt"
  for stretch in "$@"; do
    number=$((number + 1))
    remote "cd $FILM && python3 ~/Dev/preview-kit/speedup.py take.mov part-$number.mov --slow $SLOW --t0 ${stretch%%:*} --dur ${stretch#*:} \
      && echo \"file 'part-$number.mov'\" >> parts.txt"
  done
  remote "cd $FILM && ffmpeg -v error -y -f concat -safe 0 -i parts.txt -c copy master.mov \
    && frames video --codec prores --alpha --color Black --output framed master.mov > /dev/null \
    && ffmpeg -v error -y -i framed/\$(ls framed | head -1) -frames:v 1 first.png"
  place=$(remote "cd $FILM && python3 plate.py first.png plate.png '$HEADLINE' '$SUBHEAD'")
  read -r x y width height <<< "$place"
  remote "cd $FILM && ffmpeg -v error -y -loop 1 -framerate 60 -i plate.png -i framed/\$(ls framed | head -1) -filter_complex \
    '[0:v]scale=out_color_matrix=bt709:out_range=tv,format=yuv420p[plate];[1:v]scale=$width:$height:flags=lanczos[device];[plate][device]overlay=$x:$y:shortest=1:format=auto,format=yuv420p' \
    -r 60 -c:v libx264 -preset slow -crf 15 -pix_fmt yuv420p -color_primaries bt709 -color_trc iec61966-2-1 -colorspace bt709 -color_range tv \
    -movflags +faststart film.mp4 && python3 ~/Dev/preview-kit/pacing.py film.mp4"
  scp -q -o BatchMode=yes "$MAC:$FILM/film.mp4" "$out"
  printf '%s\n' "$out"
}

case "${1:-}" in
  take) take ;;
  cut) [[ $# -ge 3 ]] || { sed -n '2,17p' "$0"; exit 2; }; shift; cut_film "$@" ;;
  *) sed -n '2,17p' "$0"; exit 2 ;;
esac
