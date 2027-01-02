#!/usr/bin/env bash
# Makes the iPad simulator of a shoot ready before its first run: booted, every app over the whole screen, on its side. It stays so until
# it is shut down.
#
#   NAME=CrucibleShotsPad marketing/shots/turn-ipad.sh
#
# The simulator is the one marketing/shots/run.sh made for NAME with DEVICE_TYPE="iPad Pro 13-inch (M5)". The UI tests that do it are
# those ios/scripts/ios.sh built last on the Mac, in Dev/ios/$TESTS (CrucibleIOS).
set -euo pipefail

MAC=${MAC:-mac}
ssh "$MAC" bash -s -- "CrucibleShots-${NAME:-CrucibleShots}" "${TESTS:-CrucibleIOS}" << 'REMOTE'
set -euo pipefail
cd ~/Dev/ios/"$2"
udid=$(xcrun simctl list devices | grep -F "    $1 (" | grep -oE '[0-9A-F-]{36}' | head -1)
xcrun simctl boot "$udid" 2> /dev/null || true
xcrun simctl bootstatus "$udid" -b > /dev/null
TEST_RUNNER_CRUCIBLE_TURN=1 xcodebuild -project ios/CrucibleIOS.xcodeproj -scheme CrucibleIOS -destination "platform=iOS Simulator,id=$udid" \
  -derivedDataPath .dd-iosapp -only-testing:CrucibleIOSUITests/SidewaysDevice test-without-building ARCHS=arm64 ONLY_ACTIVE_ARCH=YES 2>&1 \
  | grep -E "error:|Test Case.*(passed|failed|skipped)|TEST (SUCCEEDED|FAILED)" | sort -u
REMOTE
