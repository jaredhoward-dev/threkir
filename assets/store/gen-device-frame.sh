#!/usr/bin/env bash
#
# Render the store panels' phone frame (device-frame.png) from its committed
# source, device-frame.svg, at twice its size so the largest App Store panel
# only ever scales it down. The screen is a hole, so the PNG keeps its alpha.
# Deterministic, idempotent, safe to re-run; commit both files together.
#
# Requires: ImageMagick 7 (magick) with its librsvg delegate. The frame has
# no text, so it needs no font setup.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SVG="$SCRIPT_DIR/device-frame.svg"
OUT="${1:-$SCRIPT_DIR/device-frame.png}"

[[ -f "$SVG" ]] || { echo "error: source not found at $SVG" >&2; exit 1; }
command -v magick >/dev/null 2>&1 || { echo "error: 'magick' (ImageMagick 7) not on PATH" >&2; exit 1; }

# 192 dpi over the SVG's 96 px/in is 2x. -strip and the excluded chunks keep
# the bytes free of timestamps, so an unchanged source renders identically.
magick -background none -density 192 "RSVG:$SVG" -strip \
  -define png:exclude-chunks=date,time -define png:color-type=6 "PNG32:$OUT"

# The capture shows through the screen, so its centre must be clear.
alpha="$(magick "$OUT" -format '%[fx:p{w/2,h/2}.a]' info:)"
[[ "$alpha" == "0" ]] || { echo "error: $OUT is not transparent at the screen centre (alpha $alpha)" >&2; exit 1; }
echo "wrote $OUT ($(magick identify -format '%wx%h' "$OUT"))"
