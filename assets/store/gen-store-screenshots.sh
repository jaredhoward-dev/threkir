#!/usr/bin/env bash
#
# Compose the captioned Play and App Store screenshots from the raw captures
# the store-screenshots workflow uploads (see README.md beside this file).
#
#   bash assets/store/gen-store-screenshots.sh --captures play-phone=DIR \
#     [--captures appstore-6.9=DIR | --appstore-from-android] --out DIR \
#     [--locale en] [--target T] [--keep-svg]
#
# Requires: inkscape, python3, the Manrope TTFs in packages/ui_kit/fonts and
# the Japanese fallback face in assets/store/fonts (gen-noto-jp-panels.py).
#
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
# shellcheck source=assets/fonts/manrope-fontconfig.sh
EXTRA_FONT_DIR="$SCRIPT_DIR/fonts"
source "$REPO_ROOT/assets/fonts/manrope-fontconfig.sh"
fc-list : family | grep -qx "Noto Sans JP Panels" || {
  echo "error: Noto Sans JP Panels not found; run assets/fonts/gen-noto-jp-panels.py" >&2; exit 1; }

python3 "$SCRIPT_DIR/render_panels.py" "$@"
