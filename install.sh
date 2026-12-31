#!/bin/bash
# Build Airfoil Reconnect, install it to /Applications and start it.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
app="/Applications/Airfoil Reconnect.app"

"$here/build.sh"

# A copy that is reconnecting a room finishes that before it quits, which can take a minute.
if pkill -TERM -f "^$app/"; then
    for _ in $(seq 1 320); do
        pgrep -f "^$app/" >/dev/null || break
        sleep 0.2
    done
    if pgrep -f "^$app/" >/dev/null; then
        echo "error: Airfoil Reconnect is still running; quit it and try again" >&2
        exit 1
    fi
fi
rm -rf "$app"
ditto "$here/.build/Airfoil Reconnect.app" "$app"
open "$app"

echo "Installed and started $app"
