#!/usr/bin/env bash
#
# Run the store capture suite against a booted device and a local Supabase
# stack that has assets/store/demo/store_demo_seed.sql loaded. Called by
# .github/workflows/store-screenshots.yml; runnable by hand the same way.
#
#   SUPABASE_ANON_KEY=<local stack anon key> \
#     bash assets/store/capture.sh <device-id> <output dir>
#
# Optional: STORE_APP=mobile_ios to capture the App Store set on a booted iOS
# simulator (default mobile_android, the Play set on an emulator);
# MAPTILER_KEY (without it the map falls back to OSM tiles); SUPABASE_URL
# (default: the device's route to the host stack, 10.0.2.2 from the Android
# emulator, localhost from the iOS simulator, as apps/mobile_ios/local_testing.md runs it);
# STORE_APP_BINARY (the capture app build-ios-apps.sh built ahead; the
# workflow always passes one on iOS, see drive_env.sh for why).
#
# It writes the captures, bounds.json and numbers.json to the output dir
# (assets/store/README.md), and fails if any of them is missing.
#
set -euo pipefail

DEVICE="${1:?usage: capture.sh <device-id> <output dir>}"
OUT="${2:?usage: capture.sh <device-id> <output dir>}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# shellcheck source=drive_env.sh
. "$SCRIPT_DIR/drive_env.sh"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"

BUNDLE=com.threkir.app

# The live-run capture taps START, which asks for the Run screen's runtime
# permissions; ungranted, each is a system dialog the test cannot answer. The
# suite prints THREKIR_GRANT_RUN_PERMISSIONS before it opens the Run screen,
# by then the app is installed, and this grants them (the list is
# kRunPermissions in store_capture_kit.dart; a unit test holds the two
# together). The suite then checks they landed, so a failed grant fails there.
# The iOS grants are made before the app launches instead
# (store_grant_ios_permissions in drive_env.sh): one of them terminates a
# running app.
grant_run_permissions() {
  case "$STORE_APP" in
    mobile_android)
      for p in ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION POST_NOTIFICATIONS ACTIVITY_RECOGNITION; do
        adb -s "$DEVICE" shell -n pm grant "$BUNDLE" "android.permission.$p" </dev/null \
          || echo "warning: pm grant android.permission.$p failed" >&2
      done
      ;;
  esac
}

cd "$REPO_ROOT/apps/$STORE_APP"
store_clear_stale_ios_app
store_grant_ios_permissions "$DEVICE"
# flutter drive's output is read line by line for the grant line; every line
# is echoed for the job log. The loop ends on the exit marker, not at the end
# of the stream, which a process the drive leaves behind can hold open.
# The substitution inherits set -e, so its status is taken with || and not
# read from $? afterwards: a failed drive would end it before the marker.
drive_exit=""
while IFS= read -r line; do
  printf '%s\n' "$line"
  if [[ "$line" == THREKIR_DRIVE_EXIT=* ]]; then
    drive_exit="${line#*=}"
    break
  fi
  if [[ "$line" == *THREKIR_GRANT_RUN_PERMISSIONS* ]]; then
    grant_run_permissions
  fi
done < <(STORE_SCREENSHOTS_DIR="$OUT" flutter drive "$MODE" -d "$DEVICE" \
  --driver integration_test/store/store_screenshots_driver.dart \
  --target integration_test/store/store_screenshots_capture.dart \
  ${STORE_BINARY_ARGS[@]+"${STORE_BINARY_ARGS[@]}"} \
  "${STORE_DEFINES[@]}" 2>&1 && rc=0 || rc=$?; printf '\nTHREKIR_DRIVE_EXIT=%s\n' "$rc")
[ "$drive_exit" = 0 ] || { echo "error: flutter drive exited ${drive_exit:-without a status}; the capture failed (its log is above)" >&2; exit 1; }

for name in run-zones.png run-splits.png run-pacing.png progress.png plan.png coach.png session-plan.png gym-routine.png club.png park-course.png live-run.png bounds.json numbers.json; do
  [ -s "$OUT/$name" ] || { echo "error: the capture wrote no $name" >&2; exit 1; }
done
echo "captures in $OUT"
