#!/bin/bash
# Point the Homebrew cask to a published release, the latest one unless a tag is given. release.sh runs
# this. It can be repeated.
set -euo pipefail

cd "$(dirname "$0")"
read -r tag digest < <(gh release view ${1:+"$1"} --json tagName,assets \
    --jq '"\(.tagName) \(.assets[] | select(.name | endswith(".zip")) | .digest)"')
sum="${digest#sha256:}"
if [[ ! $tag =~ ^v[0-9]+(\.[0-9]+)+$ || ! $sum =~ ^[0-9a-f]{64}$ ]]; then
    echo "error: could not read the release and the checksum of its zip" >&2
    exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git clone --quiet https://github.com/maelos-software/homebrew-tap.git "$work"
cask="$work/Casks/airfoil-reconnect.rb"
sed -i '' -e "s/^  version \".*\"$/  version \"${tag#v}\"/" -e "s/^  sha256 \".*\"$/  sha256 \"$sum\"/" "$cask"
if ! grep -qF "\"${tag#v}\"" "$cask" || ! grep -qF "\"$sum\"" "$cask"; then
    echo "error: the cask doesn't have the lines to change" >&2
    exit 1
fi
if git -C "$work" diff --quiet; then
    echo "The Homebrew cask is at ${tag#v} already"
    exit 0
fi
git -C "$work" -c user.name="$(git config user.name)" -c user.email="$(git config user.email)" \
    commit --quiet --all --message "feat: update Airfoil Reconnect to ${tag#v}"
git -C "$work" push --quiet
echo "Updated the Homebrew cask to ${tag#v}"
