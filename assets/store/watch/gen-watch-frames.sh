#!/usr/bin/env bash
#
# Render the store panels' two watch frames from their committed sources:
# watch-frame-round.svg (the Play set's Wear OS screen) and
# watch-frame-rect.svg (the App Store set's watchOS screen), each to a PNG
# beside it at twice its size, as gen-device-frame.sh does for the phone.
# The screen is a hole, so each PNG keeps its alpha. Deterministic,
# idempotent, safe to re-run; commit the SVGs and PNGs together.
#
#   bash assets/store/watch/gen-watch-frames.sh [OUT_DIR]
#
# Requires: ImageMagick 7 (magick) with its librsvg delegate. The frames have
# no text, so they need no font setup.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT_DIR="${1:-$SCRIPT_DIR}"

command -v magick >/dev/null 2>&1 || { echo "error: 'magick' (ImageMagick 7) not on PATH" >&2; exit 1; }
mkdir -p "$OUT_DIR"

for shape in round rect; do
  svg="$SCRIPT_DIR/watch-frame-$shape.svg"
  out="$OUT_DIR/watch-frame-$shape.png"
  [[ -f "$svg" ]] || { echo "error: source not found at $svg" >&2; exit 1; }
  # 192 dpi over the SVG's 96 px/in is 2x. -strip and the excluded chunks
  # keep the bytes free of timestamps, so an unchanged source renders
  # identically.
  magick -background none -density 192 "RSVG:$svg" -strip \
    -define png:exclude-chunks=date,time -define png:color-type=6 "PNG32:$out"
  # The capture shows through the screen, which is centred in both frames.
  alpha="$(magick "$out" -format '%[fx:p{w/2,h/2}.a]' info:)"
  [[ "$alpha" == "0" ]] || { echo "error: $out is not transparent at the screen centre (alpha $alpha)" >&2; exit 1; }
  echo "wrote $out ($(magick identify -format '%wx%h' "$out"))"
done
