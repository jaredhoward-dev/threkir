#!/usr/bin/env bash
#
# Play the App Preview script (integration_test/store/app_preview_capture.dart)
# on a booted device and screen-record it. Called by
# .github/workflows/store-screenshots.yml after the screenshot capture, on the
# same device and local Supabase stack (the demo seed loaded):
#
#   SUPABASE_ANON_KEY=<local stack anon key> \
#     bash assets/store/record-preview.sh <device-id> <output dir>
#
# STORE_APP=mobile_ios records an iOS simulator (xcrun simctl io), the
# footage the App Store preview must come from; the default, mobile_android,
# records the Android emulator (adb shell screenrecord) for Play's promo
# video. MAPTILER_KEY and SUPABASE_URL as in capture.sh.
#
# The suite prints THREKIR_PREVIEW_READY once the app is up and then waits
# five seconds. On that line this script grants the runtime permissions the
# Run screen asks for (so no system dialog is filmed) and starts the
# recorder, noting how long after READY it started. It writes:
#
#   recording.mp4   the raw footage
#   marks.json      each scene's start, seconds after READY (the suite's)
#   recording.json  {"offset_s": seconds after READY the recorder started}
#
# gen-app-preview.sh cuts the preview from those three.
#
set -euo pipefail

DEVICE="${1:?usage: record-preview.sh <device-id> <output dir>}"
OUT="${2:?usage: record-preview.sh <device-id> <output dir>}"
: "${SUPABASE_ANON_KEY:?set SUPABASE_ANON_KEY to the local stack anon key}"
STORE_APP="${STORE_APP:-mobile_android}"
case "$STORE_APP" in
  mobile_android) HOST=10.0.2.2; MODE=--profile ;;
  mobile_ios) HOST=localhost; MODE=--debug ;;
  *) echo "error: STORE_APP is mobile_android or mobile_ios, not $STORE_APP" >&2; exit 1 ;;
esac
SUPABASE_URL="${SUPABASE_URL:-http://$HOST:24321}"
BUNDLE=com.threkir.app

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
rm -f "$OUT/recording.mp4" "$OUT/marks.json" "$OUT/recording.json"

recorder=""
# Called from inside the read loop below, whose stdin is flutter drive's
# output: every command here reads /dev/null instead (adb shell -n), or a
# backgrounded adb shell swallows the rest of the stream, the exit marker with
# it, and a passing run reads as "exited without a status".
start_recording() {
  case "$STORE_APP" in
    mobile_android)
      for p in ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION POST_NOTIFICATIONS ACTIVITY_RECOGNITION; do
        adb -s "$DEVICE" shell -n pm grant "$BUNDLE" "android.permission.$p" </dev/null 2>/dev/null || true
      done
      # screenrecord stops itself at 180 s, far past the script's ~45 s.
      adb -s "$DEVICE" shell -n screenrecord --bit-rate 12000000 /sdcard/threkir-preview.mp4 </dev/null &
      ;;
    mobile_ios)
      xcrun simctl privacy "$DEVICE" grant location "$BUNDLE" </dev/null || true
      xcrun simctl privacy "$DEVICE" grant motion "$BUNDLE" </dev/null || true
      xcrun simctl io "$DEVICE" recordVideo --codec=h264 --force "$OUT/recording.mp4" </dev/null &
      ;;
  esac
  recorder=$!
}

stop_recording() {
  [ -n "$recorder" ] || return 0
  case "$STORE_APP" in
    mobile_android)
      adb -s "$DEVICE" shell pkill -INT screenrecord || true
      wait "$recorder" || true
      sleep 2
      adb -s "$DEVICE" pull /sdcard/threkir-preview.mp4 "$OUT/recording.mp4"
      ;;
    mobile_ios)
      kill -INT "$recorder" || true
      wait "$recorder" || true
      ;;
  esac
  recorder=""
}
trap stop_recording EXIT

cd "$REPO_ROOT/apps/$STORE_APP"
ready_at=""
drive_exit=""
# flutter drive's output is read line by line so the recorder starts on the
# suite's READY line; every line is echoed for the job log.
# The substitution inherits set -e, so its status is taken with || and not
# read from $? afterwards: a failed drive would end it before the marker.
while IFS= read -r line; do
  printf '%s\n' "$line"
  [[ "$line" == THREKIR_DRIVE_EXIT=* ]] && drive_exit="${line#*=}"
  if [ -z "$ready_at" ] && [[ "$line" == *THREKIR_PREVIEW_READY* ]]; then
    ready_at=$(date +%s.%N)
    start_recording
    started_at=$(date +%s.%N)
    python3 -c "import json,sys; json.dump({'offset_s': round(float(sys.argv[2]) - float(sys.argv[1]), 3)}, open(sys.argv[3], 'w'))" \
      "$ready_at" "$started_at" "$OUT/recording.json" </dev/null
  fi
done < <(STORE_PREVIEW_DIR="$OUT" flutter drive "$MODE" -d "$DEVICE" \
  --driver integration_test/store/app_preview_driver.dart \
  --target integration_test/store/app_preview_capture.dart \
  --dart-define=SUPABASE_URL="$SUPABASE_URL" \
  --dart-define=SUPABASE_ANON_KEY="$SUPABASE_ANON_KEY" \
  --dart-define=MAPTILER_KEY="${MAPTILER_KEY:-}" \
  --dart-define=WEB_BASE_URL="http://$HOST:7777" \
  --dart-define=DEV_USER_EMAIL=store-demo@threkir.test \
  --dart-define=DEV_USER_PASSWORD=storedemo 2>&1 && rc=0 || rc=$?; printf '\nTHREKIR_DRIVE_EXIT=%s\n' "$rc")
stop_recording

[ "$drive_exit" = 0 ] || { echo "error: flutter drive exited ${drive_exit:-without a status}; the preview script failed (its log is above)" >&2; exit 1; }
[ -n "$ready_at" ] || { echo "error: the suite never printed THREKIR_PREVIEW_READY, so nothing was recorded" >&2; exit 1; }
for name in recording.mp4 marks.json recording.json; do
  [ -s "$OUT/$name" ] || { echo "error: the preview run wrote no $name" >&2; exit 1; }
done
echo "preview footage in $OUT"
