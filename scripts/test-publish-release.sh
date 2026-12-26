#!/bin/sh
# Tests publish-release.sh without the network: stand-ins for gh and Sparkle's generate_appcast.
set -eu
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export WORK="$work" SPARKLE_PRIVATE_KEY=test LAIR_GENERATE_APPCAST="$work/generate" PATH="$work:$PATH"
echo image > "$work/Lair.dmg"

# Holds the feed of the latest full release, and writes down what is published. Asked again, the latest is another one.
cat > "$work/gh" <<'GH'
#!/bin/sh
case "$2" in
  view) if [ -e "$WORK/asked" ]; then echo v0.9.0; else touch "$WORK/asked"; echo v0.7.0; fi ;;
  download) cp "$WORK/live.xml" "$7/appcast.xml"; echo "download $3" >> "$WORK/log" ;;
  create)
    line="create $3"
    for a; do case "$a" in *.dmg|*.xml) line="$line $(basename "$a")" ;; --latest|--prerelease) line="$line $a" ;; esac; done
    echo "$line" >> "$WORK/log" ;;
  upload) echo "upload $3 $(basename "$4")" >> "$WORK/log"; cp "$4" "$WORK/live.xml" ;;
esac
GH
# Adds the disk image to the feed as Sparkle does; BREAK makes it go wrong.
cat > "$work/generate" <<'GEN'
#!/bin/sh
cat > /dev/null
channel=""
while [ $# -gt 1 ]; do
  case "$1" in --download-url-prefix) prefix="$2" ;; --channel) channel="<sparkle:channel>$2</sparkle:channel>" ;; esac
  shift
done
feed="$1/appcast.xml"
[ -e "$feed" ] || printf '<rss xmlns:sparkle="s"><channel>\n</channel></rss>\n' > "$feed"
case "${BREAK:-}" in
  missing) exit 0 ;;
  channel) channel="" ;;
  old) sed -i.bak 's/length="7"/length="1"/' "$feed" ;;
esac
item="<item>$channel\\
<enclosure url=\"$prefix$(basename "$1"/*.dmg)\" length=\"5\"/>\\
</item>"
sed -i.bak "s|^</channel>|$item\\
</channel>|" "$feed"
GEN
chmod +x "$work/gh" "$work/generate"

# The live feed already has a valid candidate, so checks that only look for any candidate would pass.
start() {
  rm -f "$work/log" "$work/asked"
  cat > "$work/live.xml" <<'XML'
<rss xmlns:sparkle="s"><channel>
<item><sparkle:channel>rc</sparkle:channel>
<enclosure url="https://github.com/areguig/lair/releases/download/v0.8.0-rc.1/Lair-v0.8.0-rc.1.dmg" length="6"/>
</item>
<item>
<enclosure url="https://github.com/areguig/lair/releases/download/v0.7.0/Lair-v0.7.0.dmg" length="7"/>
</item>
</channel></rss>
XML
}
publish() { "$repo/scripts/publish-release.sh" "$1" "$work/Lair.dmg" 2> "$work/errors"; }
expect() { [ "$2" = "$3" ] || { printf 'FAILED: %s\nexpected:\n%s\ngot:\n%s\n' "$1" "$2" "$3" >&2; cat "$work/errors" >&2; exit 1; }; echo "ok: $1"; }

start; publish v0.8.0-rc.2
expect "a candidate goes out before the feed, which returns to the release it came from" \
  "download v0.7.0
create v0.8.0-rc.2 Lair-v0.8.0-rc.2.dmg --prerelease
upload v0.7.0 appcast.xml" "$(cat "$work/log")"
rm "$work/asked"; publish v0.8.0-rc.3
expect "the next candidate keeps the ones before it" 4 "$(grep -c '<enclosure' "$work/live.xml")"

start; publish v0.8.0
expect "a full release starts a new feed" "create v0.8.0 Lair-v0.8.0.dmg appcast.xml --latest" "$(cat "$work/log")"

for BREAK in missing channel old; do
  export BREAK
  start; if publish v0.8.0-rc.2 > /dev/null; then result=published; else result=refused; fi
  expect "a feed with a wrong '$BREAK' is refused, and nothing is published" "refused, download v0.7.0" "$result, $(cat "$work/log")"
done

expect "a release that waits for another isn't cancelled by a third" 1 "$(grep -c '^      queue: max$' "$repo/.github/workflows/build.yml")"
