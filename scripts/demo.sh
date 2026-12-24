#!/bin/sh
# Renders the site's videos from scripts (demo agents, the real views and on-device voices): demo.mp4, the short clips and
# their posters, and site/img/demo-loop.webp, a short silent loop for the README.
# Needs ffmpeg, img2webp (brew install webp), the voice engine of an installed Lair (or LAIR_POCKET_TTS), and in
# LAIR_DEMO_FILM the folder of the filmed opening, which isn't in the repo: before.mp4, after.mp4, and before.wav, mono
# at 24 kHz.
set -eu
repo=$(cd "$(dirname "$0")/.." && pwd)
for file in before.mp4 after.mp4 before.wav; do
  [ -f "${LAIR_DEMO_FILM:-}/$file" ] || { echo "error: no $file in LAIR_DEMO_FILM (${LAIR_DEMO_FILM:-not set})" >&2; exit 1; }
done
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

swift build -c release --package-path "$repo" --product Lair
lair="$(swift build -c release --package-path "$repo" --show-bin-path)/Lair"

# video <clip> <width> <second of its poster>
video() {
  mkdir "$work/$1"
  # A copy each: Lair stops an engine left running from the same file, which would be the installed app's or another clip's.
  cp "${LAIR_POCKET_TTS:-/Applications/Lair.app/Contents/Helpers/pocket-tts}" "$work/$1/pocket-tts"
  LAIR_POCKET_TTS="$work/$1/pocket-tts" "$lair" --demo "$work/$1" "$1" >"$work/$1/log" || { cat "$work/$1/log" >&2; return 1; }
  ffmpeg -loglevel error -y -i "$work/$1/$1.mov" -i "$work/$1/$1.wav" -vf "scale=$2:-2:flags=lanczos" \
    -c:v libx264 -preset slow -crf 25 -pix_fmt yuv420p -af loudnorm=I=-16:TP=-1.5 -c:a aac -b:a 128k -ar 48000 -movflags +faststart -shortest \
    "$repo/site/$1.mp4"
  ffmpeg -loglevel error -y -ss "$3" -i "$work/$1/$1.mov" -frames:v 1 -vf "scale=$(($2 * 3 / 4)):-2" -q:v 3 "$repo/site/img/$1.jpg"
}

# The long one beside the short ones, one after the other.
video demo 1920 17 & story=$!
video where-were-we 1280 1
video french 1280 1
video hands-free 1280 1
wait "$story"

mkdir "$work/loop"
ffmpeg -loglevel error -y -i "$work/demo/demo.mov" -an \
  -vf "select='$(cat "$work/demo/loop.txt")',setpts=N/30/TB,fps=10,scale=960:-2:flags=lanczos" "$work/loop/%04d.png"
img2webp -loop 0 -lossy -q 60 -m 4 -d 100 "$work"/loop/*.png -o "$repo/site/img/demo-loop.webp" >/dev/null
echo "Wrote the videos to site/, their posters and demo-loop.webp to site/img/"
