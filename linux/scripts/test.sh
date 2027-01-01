#!/bin/bash
# Runs the package's tests (arguments go to `swift test`) with libmpv on the path and a throwaway XDG_CONFIG_HOME and
# XDG_DATA_HOME, so the UserDefaults suites and app state (the web queue) land in a temporary directory instead of piling
# up in ~/.config and ~/.local/share.
# The tests run one at a time: Foundation on Linux now and then reads a setting stale for a moment after it was written while
# other threads use theirs, which failed a test or two in every tenth run.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$root"
linux/scripts/build-mpv.sh --if-stale
[ -f linux/.build/mpv/lib/libaccesskit.a ] || linux/scripts/build-accesskit.sh
export PKG_CONFIG_PATH="$root/linux/.build/mpv/lib/pkgconfig" LD_LIBRARY_PATH="$root/linux/.build/mpv/lib"
swift build --build-tests
config="$(mktemp -d)"
trap 'rm -rf "$config"' EXIT
XDG_CONFIG_HOME="$config" XDG_DATA_HOME="$config" swift test --skip-build --no-parallel "$@"
