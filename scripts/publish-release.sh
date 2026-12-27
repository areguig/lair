#!/bin/sh
# Publishes a disk image as a GitHub release, with the app's update feed: scripts/publish-release.sh v0.8.0 Lair.dmg
# A full release starts a new feed. A release candidate (v0.8.0-rc.1) is added to the feed of the latest full release, in
# the "rc" channel, where only those who asked for candidates see it.
# Signs with SPARKLE_PRIVATE_KEY. One at a time: two at once could overwrite each other's feed (build.yml sees to it).
set -eu
tag="$1"
image="$2"
repo=$(cd "$(dirname "$0")/.." && pwd)
generate="${LAIR_GENERATE_APPCAST:-$repo/.build/artifacts/sparkle/Sparkle/bin/generate_appcast}"
downloads="https://github.com/areguig/lair/releases/download/$tag/"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/release" "$work/before"
dmg="$work/release/Lair-$tag.dmg"
feed="$work/release/appcast.xml"
cp "$image" "$dmg"

fail() { echo "error: $1" >&2; exit 1; }

channel=""
case "$tag" in *-rc.*)
  channel=rc
  # Asked once: the feed goes back to the release it came from.
  latest=$(gh release view --json tagName --jq .tagName)
  gh release download "$latest" --pattern appcast.xml --dir "$work/before"
  cp "$work/before/appcast.xml" "$feed"
esac
# Every version stays in the feed: by default old ones are dropped.
printf '%s' "$SPARKLE_PRIVATE_KEY" | "$generate" --ed-key-file - --download-url-prefix "$downloads" \
  --maximum-versions 0 ${channel:+--channel "$channel"} "$work/release"

item="//item[enclosure/@url='${downloads}Lair-$tag.dmg']"
[ "$(xmllint --xpath "count($item)" "$feed")" = 1 ] || fail "$tag isn't in the feed once"
[ "$(xmllint --xpath "string($item/*[local-name()='channel'])" "$feed")" = "$channel" ] || fail "$tag is in the wrong channel"

if [ -z "$channel" ]; then
  gh release create "$tag" "$dmg" "$feed" --title "Lair $tag" --generate-notes --latest
else
  # Everyone else updates from this feed too: nothing already in it may change.
  if grep '<enclosure' "$work/before/appcast.xml" | grep -vxFf "$feed"; then fail "$tag changed what the feed already had"; fi
  # The disk image first: the feed must never point to a file that isn't there.
  gh release create "$tag" "$dmg" --title "Lair $tag" --generate-notes --prerelease
  gh release upload "$latest" "$feed" --clobber
fi
