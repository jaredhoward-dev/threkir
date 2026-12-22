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

# Where a drive records its process group, per device, so the next store run
# on that device can find a drive an earlier one left behind.
store_drive_pidfile() {
  echo "${TMPDIR:-/tmp}/threkir-store-drive-${DEVICE:-none}.pid"
}

# The processes in group [pgid] (ps's own -g means a session on Linux).
store_list_group() {
  ps -axo pgid=,pid=,etime=,stat=,command= | awk -v g="$1" '$1 == g'
}

# Stop a drive's whole process group: flutter drive and the xcrun / adb
# children it is waiting on. TERM, then KILL after 10 s.
store_kill_drive_group() {
  local pgid="$1" waited=0
  [ -n "$pgid" ] || return 0
  kill -TERM -- "-$pgid" 2>/dev/null || return 0
  while kill -0 -- "-$pgid" 2>/dev/null && [ "$waited" -lt 10 ]; do
    sleep 1
    waited=$((waited + 1))
  done
  kill -KILL -- "-$pgid" 2>/dev/null || true
}

# A step killed at its time limit does not take its drive with it: the runner
# signals the step's shell, the script is orphaned, and the drive in it keeps
# running (reproduced locally: INT then TERM to capture.sh left flutter drive
# alive under launchd). Run 50509776558's capture hung before the app
# connected and was killed at 40 minutes; in the next step the preview's app
# died just after its driver connected, with no crash report. A pending
# `simctl install` of the same bundle does exactly that: installing over a
# running app terminates it (checked on Xcode 27). So each run first ends any
# drive an earlier run left on this device, and the app it may have started.
store_reap_previous_drive() {
  local file pgid
  file="$(store_drive_pidfile)"
  if [ -s "$file" ]; then
    pgid="$(cat "$file")"
    if kill -0 -- "-$pgid" 2>/dev/null; then
      echo "warning: an earlier store run left its drive running on $DEVICE (process group $pgid); ending it:" >&2
      store_list_group "$pgid" >&2
      store_kill_drive_group "$pgid"
    fi
    rm -f "$file"
  fi
  if [ "$STORE_APP" = mobile_ios ]; then
    xcrun simctl terminate "$DEVICE" com.threkir.app </dev/null >/dev/null 2>&1 || true
  fi
}

# Wait until the host has settled before an iOS drive. A freshly booted
# simulator, and a new app install, set its App Intents indexing off
# (BackgroundShortcutRunner): in run 50509776558 the runner's load average
# was 506 to 788 for the first four minutes of the capture step and took
# about 15 to fall below 30, and the drive never connected; it stayed above
# 16 (four per CPU there) for about 18. Done when the one-minute load stays
# under STORE_QUIET_LOAD (four per CPU) for three samples in a row; after
# STORE_QUIET_MAX_S (1200) it goes on with a warning, since a drive under
# load can still pass (run 50496497623's connected).
store_wait_for_quiet_host() {
  local cpus limit max poll waited=0 quiet=0 load
  [ "$STORE_APP" = mobile_ios ] || return 0
  cpus="$(sysctl -n hw.ncpu)"
  limit="${STORE_QUIET_LOAD:-$((cpus * 4))}"
  max="${STORE_QUIET_MAX_S:-1200}"
  poll="${STORE_QUIET_POLL_S:-10}"
  while true; do
    load="$(sysctl -n vm.loadavg | awk '{print $2}')"
    if awk -v l="$load" -v m="$limit" 'BEGIN { exit !(l < m) }'; then
      quiet=$((quiet + 1))
    else
      quiet=0
    fi
    echo "host load $load (settled below $limit: $quiet of 3)"
    [ "$quiet" -lt 3 ] || return 0
    if [ "$waited" -ge "$max" ]; then
      echo "warning: the host load was still $load after $max s; driving anyway" >&2
      return 0
    fi
    sleep "$poll"
    waited=$((waited + poll))
  done
}

# What the simulator and the drive were doing when the drive never reached
# the app: the drive's processes, whether the app is running, and the
# simulator's log lines about it. What the app's own Flutter engine logged
# comes first and alone: "The Dart VM service is listening on ..." there means
# the app was up and the drive missed the line it finds the app by (decisions
# § 3154); no such line means the engine never started. In run 50550502355
# that answer was cut off by background-task lines, now left out.
store_dump_launch_state() {
  local pgid="$1"
  echo "---- the drive's processes"
  [ -z "$pgid" ] || store_list_group "$pgid"
  case "$STORE_APP" in
    mobile_ios)
      echo "---- com.threkir.app on $DEVICE"
      xcrun simctl spawn "$DEVICE" launchctl list </dev/null | grep -i threkir || echo "not running"
      echo "---- what its Flutter engine logged, last 20 minutes (first 40 lines)"
      xcrun simctl spawn "$DEVICE" log show --last 20m --style compact \
        --predicate 'process == "Runner" AND senderImagePath ENDSWITH "/Flutter"' </dev/null | head -n 40 || true
      echo "---- the simulator's log about it, last 20 minutes (last 150 lines)"
      xcrun simctl spawn "$DEVICE" log show --last 20m --style compact \
        --predicate '(eventMessage CONTAINS[c] "com.threkir.app" OR process == "Runner") AND subsystem != "com.apple.runningboard" AND NOT (subsystem == "com.apple.UIKit" AND category == "BackgroundTask")' </dev/null | tail -n 150 || true
      ;;
    mobile_android)
      echo "---- com.threkir.app on $DEVICE"
      adb -s "$DEVICE" shell -n pidof com.threkir.app </dev/null || echo "not running"
      ;;
  esac
}

# Run `flutter drive` with the arguments given, in a process group of its
# own recorded in store_drive_pidfile, and frame its output for
# store_read_drive: its group first, its exit status last. Run inside the
# process substitution store_read_drive reads.
store_run_drive() {
  local pid rc=0
  set -m
  "$@" 2>&1 &
  pid=$!
  set +m
  echo "$pid" > "$(store_drive_pidfile)"
  echo "THREKIR_DRIVE_PID=$pid"
  wait "$pid" || rc=$?
  printf '\nTHREKIR_DRIVE_EXIT=%s\n' "$rc"
}

# The drive this script started, for its own signal trap.
store_current_drive=""

# Read store_run_drive's output from stdin, echo each line for the job log,
# and pass it to [on_line]. Sets drive_exit from the exit marker and stops
# there, not at the end of the stream, which a process the drive leaves
# behind can hold open. Two bounds keep a stuck drive from holding the step
# to its time limit, where the runner would orphan it (see
# store_reap_previous_drive):
#  - the app must connect within STORE_DRIVE_CONNECT_S (600) of its launch
#    starting; run 50509776558's capture printed nothing for 40 minutes.
#    On a miss the launch state is printed and drive_exit reads "no-app".
#    The launch starts with the drive for a prebuilt app (STORE_APP_BINARY),
#    and otherwise when the drive's own build is done ("✓ Built ..."): a cold
#    Gradle build alone took 581 s on the Android job, and run 50522649470's
#    bound, timed from the drive's start, killed it mid-build.
#  - once the suite has printed its result, the drive gets STORE_DRIVE_EXIT_S
#    (120) to exit; run 50496497623's preview printed "Some tests failed." and
#    its drive never exited. On a miss drive_exit reads "hung".
store_read_drive() {
  local on_line="$1" line pid="" result_at="" gone=0 connected="" started=""
  [ -z "${STORE_APP_BINARY:-}" ] || started=$SECONDS
  local limit="${STORE_DRIVE_EXIT_S:-120}" connect_limit="${STORE_DRIVE_CONNECT_S:-600}"
  drive_exit=""
  while true; do
    if IFS= read -r -t 5 line; then
      case "$line" in
        THREKIR_DRIVE_PID=*) pid="${line#*=}"; store_current_drive="$pid"; continue ;;
        THREKIR_DRIVE_EXIT=*)
          printf '%s\n' "$line"
          drive_exit="${line#*=}"
          store_current_drive=""
          rm -f "$(store_drive_pidfile)"
          return 0 ;;
        *"Some tests failed."*|*"All tests passed!"*) [ -n "$result_at" ] || result_at=$SECONDS ;;
        *"VMServiceFlutterDriver: Connected"*|*"flutter: 00:00 +0:"*) connected=1 ;;
        *"✓ Built "*) [ -n "$started" ] || started=$SECONDS ;;
      esac
      printf '%s\n' "$line"
      "$on_line" "$line"
    else
      # macOS's bash 3.2 returns 1 on a read timeout as well as at the end of
      # the stream, so the end is read from the drive instead: gone, and no
      # marker after three more tries.
      sleep 0.2
      if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
        gone=$((gone + 1))
        [ "$gone" -lt 3 ] || return 0
      fi
    fi
    if [ -z "$connected" ] && [ -n "$started" ] && [ $((SECONDS - started)) -ge "$connect_limit" ]; then
      echo "error: the app did not connect to flutter drive within $connect_limit s; its launch state:" >&2
      store_dump_launch_state "$pid" >&2
      store_kill_drive_group "$pid"
      store_current_drive=""
      drive_exit=no-app
      return 0
    fi
    if [ -n "$result_at" ] && [ $((SECONDS - result_at)) -ge "$limit" ]; then
      echo "error: flutter drive did not exit within $limit s of the suite's result; killing it" >&2
      store_kill_drive_group "$pid"
      store_current_drive=""
      drive_exit=hung
      return 0
    fi
  done
}

# Signal trap for the drive scripts: end this run's drive with the script.
store_stop_drive_on_signal() {
  store_kill_drive_group "$store_current_drive"
  exit 1
}
