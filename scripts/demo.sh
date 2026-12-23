#!/bin/sh
# Renders the demo from a script (demo agents, the real views and on-device voices): site/demo.mp4 with sound, its poster
# site/img/demo.jpg, and site/img/demo-loop.webp, a short silent loop for the README.
# Needs ffmpeg, img2webp (brew install webp), and the voice engine of an installed Lair (or LAIR_POCKET_TTS).
set -eu
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

swift build -c release --package-path "$repo" --product Lair
# A copy: Lair stops an engine left running from the same file, which would be the installed app's own.
cp "${LAIR_POCKET_TTS:-/Applications/Lair.app/Contents/Helpers/pocket-tts}" "$work/pocket-tts"
LAIR_POCKET_TTS="$work/pocket-tts" \
  "$(swift build -c release --package-path "$repo" --show-bin-path)/Lair" --demo "$work"

ffmpeg -loglevel error -y -i "$work/demo.mov" -i "$work/demo.wav" \
  -c:v libx264 -preset slow -crf 25 -pix_fmt yuv420p -af loudnorm=I=-16:TP=-1.5 -c:a aac -b:a 128k -ar 48000 -movflags +faststart -shortest \
  "$repo/site/demo.mp4"
ffmpeg -loglevel error -y -ss 3 -i "$work/demo.mov" -frames:v 1 -vf scale=1440:-2 -q:v 3 "$repo/site/img/demo.jpg"

mkdir "$work/loop"
ffmpeg -loglevel error -y -i "$work/demo.mov" -an \
  -vf "select='$(cat "$work/loop.txt")',setpts=N/30/TB,fps=10,scale=960:-2:flags=lanczos" "$work/loop/%04d.png"
img2webp -loop 0 -lossy -q 60 -m 4 -d 100 "$work"/loop/*.png -o "$repo/site/img/demo-loop.webp" >/dev/null
echo "Wrote site/demo.mp4, site/img/demo.jpg and site/img/demo-loop.webp"
