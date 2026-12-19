#!/usr/bin/env bash
#
# Build the two iOS store apps ahead of the simulator, for capture.sh and
# record-preview.sh to drive through STORE_APP_BINARY:
#
#   SUPABASE_ANON_KEY=<local stack anon key> \
#     bash assets/store/build-ios-apps.sh <output dir>
#
# writes <output dir>/capture/Runner.app (store_screenshots_capture.dart) and
# <output dir>/preview/Runner.app (app_preview_capture.dart), each built with
# the dart-defines drive_env.sh gives the drive. MAPTILER_KEY and SUPABASE_URL
# as in capture.sh.
#
# `flutter build ios --simulator` asks xcodebuild for the build settings of
# the generic simulator platform; flutter drive asks for them against the
# booted device, and on the Intel runner that query timed out twice (one
# minute each, flutter's limit) while the new simulator was still busy, which
# is what started the hang drive_env.sh describes. Building here, for the
# generic simulator platform, takes both out of the capture; the workflow
# boots the simulator first, so its first-boot indexing overlaps this build.
#
set -euo pipefail

OUT="${1:?usage: build-ios-apps.sh <output dir>}"
STORE_APP=mobile_ios
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=drive_env.sh
. "$SCRIPT_DIR/drive_env.sh"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"

cd "$REPO_ROOT/apps/mobile_ios"
for pair in capture:store_screenshots_capture preview:app_preview_capture; do
  name="${pair%%:*}"
  target="integration_test/store/${pair#*:}.dart"
  rm -rf build/ios/iphonesimulator/Runner.app "${OUT:?}/$name"
  if ! flutter build ios --simulator "$MODE" --target "$target" "${STORE_DEFINES[@]}"; then
    echo "error: $target did not build for the simulator (its log is above)" >&2
    exit 1
  fi
  [ -d build/ios/iphonesimulator/Runner.app ] || { echo "error: building $target left no build/ios/iphonesimulator/Runner.app" >&2; exit 1; }
  mkdir -p "$OUT/$name"
  cp -R build/ios/iphonesimulator/Runner.app "$OUT/$name/Runner.app"
  echo "built $target into $OUT/$name/Runner.app"
done
