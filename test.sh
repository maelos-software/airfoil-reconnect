#!/bin/bash
# Compile the decision logic with its tests and run them. Exits non-zero on any failure.
# The tests use fakes, so they never contact Airfoil or a speaker.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$here/.build"

swiftc -swift-version 6 -o "$here/.build/airfoil-reconnect-tests" \
    "$here/Sources/RoomTracker.swift" "$here/Sources/Reconnector.swift" "$here/Sources/Sonos.swift" \
    "$here/Sources/RetryStep.swift" "$here/Sources/Overview.swift" "$here"/Tests/*.swift
"$here/.build/airfoil-reconnect-tests"
