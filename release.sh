#!/bin/bash
# Build the last commit as a signed release that Apple has notarized, and leave the zip in .build/.
# With --publish, also create the GitHub release for the version in Info.plist.
# Needs the maintainer's Developer ID and a notarytool login saved in the keychain. NOTARY_PROFILE
# names the login.
set -euo pipefail

if [[ $# -gt 1 || ($# -eq 1 && $1 != --publish) ]]; then
    echo "usage: $0 [--publish]" >&2
    exit 2
fi
publish=$#

cd "$(dirname "$0")"
profile="${NOTARY_PROFILE:-trampoline}"
commit="$(git rev-parse HEAD)"
version="$(git show "$commit:Info.plist" | plutil -extract CFBundleShortVersionString raw -)"
tag="v$version"

if ((publish)); then
    git fetch --quiet --tags origin main
    main="$(git rev-parse origin/main)"
    changes="$(git status --porcelain)"
    if [[ -n $changes || $commit != "$main" ]]; then
        echo "error: commit and push everything to main first" >&2
        exit 1
    fi
    if git rev-parse --quiet --verify "refs/tags/$tag" >/dev/null; then
        echo "error: $tag exists already; raise the version in Info.plist" >&2
        exit 1
    fi
fi

# Built from a copy of the commit, so nothing that changes in this folder meanwhile gets in.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git archive "$commit" | tar -x -C "$work"
app="$work/.build/Airfoil Reconnect.app"
zip="$work/Airfoil-Reconnect-$version.zip"

"$work/test.sh"
ARCHS="arm64 x86_64" "$work/build.sh"
signature="$(codesign -dv --verbose=2 "$app" 2>&1)"
if [[ $signature != *"Authority=Developer ID Application"* ]]; then
    echo "error: the Developer ID for signing is not in the keychain" >&2
    exit 1
fi

ditto -c -k --keepParent "$app" "$zip"
xcrun notarytool submit "$zip" --keychain-profile "$profile" --wait
# Fails unless Apple accepted the app. The ticket goes into the app, so the zip has to be made again.
xcrun stapler staple "$app"
rm "$zip"
ditto -c -k --keepParent "$app" "$zip"
spctl --assess --type execute --verbose "$app"
mkdir -p .build
cp "$zip" .build/
echo "Ready: .build/$(basename "$zip"), from commit $commit"

if ((publish)); then
    git fetch --quiet origin main
    if [[ $(git rev-parse origin/main) != "$commit" ]]; then
        echo "error: main has moved on since the build; not published" >&2
        exit 1
    fi
    gh release create "$tag" "$zip" --target "$commit" --title "$version" --generate-notes
fi
