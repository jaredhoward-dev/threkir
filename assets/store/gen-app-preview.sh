#!/usr/bin/env bash
#
# Cut the App Preview / promo video from record-preview.sh's output, one file
# per locale, through app_preview.py (cut, frame, caption, then an ffprobe
# check against the spec):
#
#   bash assets/store/gen-app-preview.sh --footage <dir> --target appstore|play --out <dir> [--locale en ...]
#
# Writes <out>/<locale>/<target>-preview.mp4. Every locale with a file in
# preview/captions/ when no --locale is given. Needs ffmpeg (with libx264 and
# drawtext) and python3.
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FOOTAGE="" TARGET="" OUT="" LOCALES=()
while [ $# -gt 0 ]; do
  case "$1" in
    --footage) FOOTAGE="$2"; shift 2 ;;
    --target) TARGET="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    --locale) LOCALES+=("$2"); shift 2 ;;
    *) echo "error: unknown argument $1" >&2; exit 1 ;;
  esac
done
[ -n "$FOOTAGE" ] && [ -n "$TARGET" ] && [ -n "$OUT" ] || {
  echo "usage: gen-app-preview.sh --footage <dir> --target appstore|play --out <dir> [--locale <l> ...]" >&2; exit 1; }
command -v ffmpeg >/dev/null && command -v ffprobe >/dev/null || { echo "error: needs ffmpeg and ffprobe" >&2; exit 1; }
if [ "${#LOCALES[@]}" -eq 0 ]; then
  for f in "$SCRIPT_DIR"/preview/captions/*.json; do LOCALES+=("$(basename "$f" .json)"); done
fi
for locale in "${LOCALES[@]}"; do
  mkdir -p "$OUT/$locale"
  python3 "$SCRIPT_DIR/app_preview.py" \
    --video "$FOOTAGE/recording.mp4" --marks "$FOOTAGE/marks.json" \
    --recording "$FOOTAGE/recording.json" --target "$TARGET" \
    --locale "$locale" --out "$OUT/$locale/$TARGET-preview.mp4"
done
