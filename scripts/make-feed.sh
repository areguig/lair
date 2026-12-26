#!/bin/sh
# Writes the update feed for the disk image in a folder: scripts/make-feed.sh v0.8.0 folder
# A release candidate (v0.8.0-rc.1) is added to the live feed, in the "rc" channel; a full release starts a new feed.
# Signs with SPARKLE_PRIVATE_KEY. LAIR_FEED_URL replaces the live feed, for tests.
set -eu
tag="$1"
folder="$2"
repo=$(cd "$(dirname "$0")/.." && pwd)
releases="https://github.com/areguig/lair/releases"
live="$folder/../live-appcast.xml"

# Every version stays in the feed: by default old ones are dropped.
set -- --maximum-versions 0
case "$tag" in *-rc.*)
  curl -fsSL "${LAIR_FEED_URL:-$releases/latest/download/appcast.xml}" -o "$live"
  cp "$live" "$folder/appcast.xml"
  set -- "$@" --channel rc
esac
printf '%s' "$SPARKLE_PRIVATE_KEY" | "$repo/.build/artifacts/sparkle/Sparkle/bin/generate_appcast" --ed-key-file - \
  --download-url-prefix "$releases/download/$tag/" "$@" "$folder"

case "$tag" in *-rc.*)
  # Everyone else updates from this feed too: nothing already in it may change.
  if grep '<enclosure' "$live" | grep -vxFf "$folder/appcast.xml"; then
    echo "error: the release candidate changed what the feed already had" >&2
    exit 1
  fi
  if ! grep -q '<sparkle:channel>rc</sparkle:channel>' "$folder/appcast.xml"; then
    echo "error: the release candidate isn't in its own channel" >&2
    exit 1
  fi
esac
