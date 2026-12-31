#!/bin/bash
# Compile airfoil-reconnect to .build/airfoil-reconnect. install.sh runs this.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
label="local.airfoil-reconnect"
binary="$here/.build/airfoil-reconnect"

mkdir -p "$here/.build"
swiftc -O -swift-version 6 -o "$binary" "$here"/Sources/*.swift \
    -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$here/Info.plist"
# The linker's own signature does not cover the embedded Info.plist.
codesign --force --sign - --identifier "$label" "$binary"
