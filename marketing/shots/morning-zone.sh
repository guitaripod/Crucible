#!/usr/bin/env bash
# The time zone where it is past nine in the morning now, so the times on screen (the guide's, above all) agree with the
# status bar's 9:41 whatever the hour of the run. POSIX writes the zones east of Greenwich with a minus.
set -euo pipefail

hours=$((9 - 10#$(date -u +%H)))
[ "$hours" -ge -11 ] || hours=$((hours + 24))
if [ "$hours" -ge 0 ]; then echo "Etc/GMT-$hours"; else echo "Etc/GMT+$((-hours))"; fi
