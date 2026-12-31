#!/bin/bash
# Unload the airfoil-reconnect LaunchAgent and remove the installed binary and plist.
# The log directory is left in place.
set -euo pipefail

label="local.airfoil-reconnect"
domain="gui/$(id -u)"

if launchctl print "$domain/$label" >/dev/null 2>&1; then
    # A copy that is reconnecting a room finishes that first, which the plist's ExitTimeOut caps at
    # 60 seconds.
    launchctl bootout "$domain/$label" 2>/dev/null || true
    for _ in $(seq 1 320); do
        launchctl print "$domain/$label" >/dev/null 2>&1 || break
        sleep 0.2
    done
    if launchctl print "$domain/$label" >/dev/null 2>&1; then
        echo "error: $label is still loaded after bootout; nothing was removed" >&2
        exit 1
    fi
fi
rm -f "$HOME/Library/LaunchAgents/$label.plist" "$HOME/.local/bin/airfoil-reconnect"

echo "Uninstalled. Log kept at $HOME/Library/Logs/airfoil-reconnect/"
