# shellcheck shell=bash disable=SC2034
# Sourced, not run, by capture.sh, record-preview.sh and build-ios-apps.sh:
# from STORE_APP and SUPABASE_ANON_KEY it sets HOST, MODE, SUPABASE_URL and
# STORE_DEFINES, the dart-defines every store run passes. They live in one
# place because an iOS app built ahead by build-ios-apps.sh carries the
# defines it was built with, and flutter drive ignores its own for a prebuilt
# app, so the build and the drive must not drift apart.
#
# WEB_BASE_URL points at a loopback port where nothing listens, so the coach's
# capability read fails closed instead of reaching production. The account is
# the local demo one from store_demo_seed.sql, signed in by the app's own
# loopback-only dev auto-login.

: "${SUPABASE_ANON_KEY:?set SUPABASE_ANON_KEY to the local stack anon key}"
STORE_APP="${STORE_APP:-mobile_android}"
case "$STORE_APP" in
  # An iOS simulator cannot run a profile build, so iOS captures in debug.
  # The captures are the screen's own layer either way (store_capture_kit.dart).
  mobile_android) HOST=10.0.2.2; MODE=--profile ;;
  mobile_ios) HOST=localhost; MODE=--debug ;;
  *) echo "error: STORE_APP is mobile_android or mobile_ios, not $STORE_APP" >&2; exit 1 ;;
esac
SUPABASE_URL="${SUPABASE_URL:-http://$HOST:24321}"
STORE_DEFINES=(
  --dart-define=SUPABASE_URL="$SUPABASE_URL"
  --dart-define=SUPABASE_ANON_KEY="$SUPABASE_ANON_KEY"
  --dart-define=MAPTILER_KEY="${MAPTILER_KEY:-}"
  --dart-define=WEB_BASE_URL="http://$HOST:7777"
  --dart-define=DEV_USER_EMAIL=store-demo@threkir.test
  --dart-define=DEV_USER_PASSWORD=storedemo
)

# flutter drive retries a failed launch with the app already in the build
# directory, assuming it is this target. On iOS that is whatever was built
# last: in run 50125650687 the capture's build timed out on
# `xcodebuild -showBuildSettings`, the retry launched the plain lib/main.dart
# app the workflow had built earlier, and the driver waited 2 h 10 min for a
# test that was never in it. So an iOS drive takes its app from
# STORE_APP_BINARY (build-ios-apps.sh) and builds nothing; without one, the
# stale app is removed first, so a failed build fails the launch instead.
STORE_BINARY_ARGS=()
if [ -n "${STORE_APP_BINARY:-}" ]; then
  [ -d "$STORE_APP_BINARY" ] || { echo "error: STORE_APP_BINARY=$STORE_APP_BINARY is not a built app" >&2; exit 1; }
  STORE_BINARY_ARGS=(--use-application-binary "$STORE_APP_BINARY")
fi

# Run from apps/$STORE_APP, just before flutter drive.
store_clear_stale_ios_app() {
  if [ "$STORE_APP" = mobile_ios ] && [ -z "${STORE_APP_BINARY:-}" ]; then
    rm -rf build/ios/iphonesimulator/Runner.app
  fi
}

# The iOS app's Run-screen permissions, granted before the app is launched.
# `simctl privacy grant motion` terminates the app if it is running (simctl's
# help: "Some permission changes will terminate the application if running";
# location does not, motion does, checked on Xcode 27). Granted mid-run, as
# record-preview.sh did on THREKIR_PREVIEW_READY, it killed the app under the
# driver in run 50439139258 ("Service has disappeared"). With a prebuilt app,
# it is installed first so the grant has an app to land on; flutter drive's
# own install over it keeps the grants.
store_grant_ios_permissions() {
  local device="$1" bundle=com.threkir.app service
  [ "$STORE_APP" = mobile_ios ] || return 0
  if [ -n "${STORE_APP_BINARY:-}" ]; then
    xcrun simctl install "$device" "$STORE_APP_BINARY" </dev/null \
      || { echo "error: simctl could not install $STORE_APP_BINARY on $device" >&2; return 1; }
  fi
  for service in location motion; do
    xcrun simctl privacy "$device" grant "$service" "$bundle" </dev/null \
      || { echo "error: simctl could not grant $service to $bundle; the Run screen would stop on its system dialog" >&2; return 1; }
  done
}

# Wait up to [seconds] for [pid] (a recorder finishing its file after the
# signal that stops it), then kill it. Returns 1 if it had to be killed, so a
# recorder that never finalises fails the run instead of holding the step: in
# run 50439139258 the preview step printed the drive's exit marker and then
# sat 15 minutes, until its own limit.
store_wait_within() {
  local pid="$1" seconds="$2" waited=0
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$waited" -ge "$seconds" ]; then
      kill -KILL "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      return 1
    fi
    sleep 1
    waited=$((waited + 1))
  done
  wait "$pid" 2>/dev/null || true
}
