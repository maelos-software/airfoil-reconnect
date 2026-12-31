#!/bin/bash
# Build airfoil-reconnect, install it to ~/.local/bin, and (re)load its LaunchAgent.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
label="local.airfoil-reconnect"
binary="$HOME/.local/bin/airfoil-reconnect"
log_dir="$HOME/Library/Logs/airfoil-reconnect"
log_file="$log_dir/airfoil-reconnect.log"
plist="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$(id -u)"

mkdir -p "$log_dir" "$(dirname "$binary")" "$(dirname "$plist")"

echo "Building..."
"$here/build.sh"
install -m 0755 "$here/.build/airfoil-reconnect" "$binary"

# plutil writes the paths as proper plist strings, so no shell or XML escaping is needed.
cp "$here/$label.plist" "$plist"
# Rebuild the array: -replace on an array index inserts rather than replaces.
plutil -replace ProgramArguments -array "$plist"
plutil -insert ProgramArguments.0 -string "$binary" "$plist"
plutil -replace StandardOutPath -string "$log_file" "$plist"
plutil -replace StandardErrorPath -string "$log_file" "$plist"
plutil -lint "$plist" >/dev/null

# Unload any running copy and wait for launchd to drop it before loading the new one. A copy that
# is reconnecting a room finishes that first, which the plist's ExitTimeOut caps at 60 seconds.
if launchctl print "$domain/$label" >/dev/null 2>&1; then
    launchctl bootout "$domain/$label" 2>/dev/null || true
    for _ in $(seq 1 320); do
        launchctl print "$domain/$label" >/dev/null 2>&1 || break
        sleep 0.2
    done
    if launchctl print "$domain/$label" >/dev/null 2>&1; then
        echo "error: $label is still loaded after bootout; try again in a few seconds" >&2
        exit 1
    fi
fi
launchctl enable "$domain/$label"
launchctl bootstrap "$domain" "$plist"

echo "Installed $binary"
echo "LaunchAgent: $plist"
echo "Log: $log_file"
