#!/usr/bin/env bash
#
# Capture the App Store watch panel's watch screen on a watchOS simulator
# (render_panels.py, panel kind "watch"). Builds apps/watch_ios for the
# simulator in Debug, launches it with -store-demo-running (StoreDemo in
# WorkoutManager.swift: the running screen on fixed demo values, nothing
# recorded or synced, no HealthKit prompt), screenshots it with simctl, and
# writes OUT_DIR/watch-running.png plus OUT_DIR/watch.json, the index the
# renderer merges with the phone suite's bounds.json.
#
#   bash assets/store/watch/capture-watchos.sh OUT_DIR [UDID]
#
# Without a UDID it creates and boots the newest 46 mm Apple Watch the
# image offers (the frame's screen is that size's 416:496; another size is
# scaled to cover it). macOS only: needs Xcode, xcrun simctl and jq. Runs in
# the store-screenshots workflow's capture-watchos job.
#
set -euo pipefail

OUT="${1:?usage: capture-watchos.sh OUT_DIR [UDID]}"
UDID="${2:-}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
PROJECT="$REPO_ROOT/apps/watch_ios/WatchApp.xcodeproj"
BUNDLE_ID="com.threkir.app.watchapp"
DERIVED="${TMPDIR:-/tmp}/store-watchos-derived"

for tool in xcrun xcodebuild jq; do
  command -v "$tool" >/dev/null 2>&1 || { echo "error: '$tool' not on PATH (macOS with Xcode only)" >&2; exit 1; }
done

if [[ -z "$UDID" ]]; then
  devtype="$(xcrun simctl list devicetypes --json \
    | jq -r '[.devicetypes[] | select(.name | test("^Apple Watch Series [0-9]+ \\(46mm\\)$"))]
             | sort_by(.name | capture("Series (?<n>[0-9]+)").n | tonumber) | last | .identifier // empty')"
  runtime="$(xcrun simctl list runtimes --json \
    | jq -r '[.runtimes[] | select(.isAvailable and .platform == "watchOS")] | last | .identifier // empty')"
  if [[ -z "$devtype" || -z "$runtime" ]]; then
    echo "error: this image offers no 46 mm Apple Watch simulator or no watchOS runtime" >&2
    xcrun simctl list devicetypes | grep -i watch >&2 || true
    xcrun simctl list runtimes >&2 || true
    exit 1
  fi
  UDID="$(xcrun simctl create store-watch-46 "$devtype" "$runtime")"
  echo "created $devtype on $runtime as $UDID"
fi
xcrun simctl bootstatus "$UDID" -b

# Ad-hoc signed for the simulator, as test-watch-ios (ci.yml) builds it.
xcodebuild build \
  -project "$PROJECT" \
  -scheme WatchApp \
  -configuration Debug \
  -destination "platform=watchOS Simulator,id=$UDID" \
  -derivedDataPath "$DERIVED" \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO \
  -quiet
app="$(find "$DERIVED/Build/Products/Debug-watchsimulator" -maxdepth 1 -name '*.app' -print -quit)"
[[ -n "$app" ]] || { echo "error: no .app under $DERIVED/Build/Products/Debug-watchsimulator" >&2; exit 1; }

xcrun simctl install "$UDID" "$app"
# The time in the status bar is the one thing on screen that is not demo
# data. Best effort: not every simctl can override a watch's status bar.
xcrun simctl status_bar "$UDID" override --time "9:41" 2>/dev/null \
  || echo "note: simctl cannot override this watch's status bar; the clock shows the runner's time"
xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true
xcrun simctl launch "$UDID" "$BUNDLE_ID" -store-demo-running
# The running screen is static once drawn; give the first frame time to land.
sleep 8

mkdir -p "$OUT"
png="$OUT/watch-running.png"
xcrun simctl io "$UDID" screenshot --type=png "$png"
xcrun simctl terminate "$UDID" "$BUNDLE_ID" 2>/dev/null || true

read -r w h < <(sips -g pixelWidth -g pixelHeight "$png" | awk '/pixelWidth/ {w=$2} /pixelHeight/ {h=$2} END {print w, h}')
if [[ -z "$w" || -z "$h" ]] || (( w < 300 || h <= w )); then
  echo "error: $png is ${w}x${h}; expected a portrait watch screen" >&2
  exit 1
fi
cat > "$OUT/watch.json" <<JSON
{
 "schema": 1,
 "captures": {
  "watch-running": { "file": "watch-running.png", "theme": "dark", "dpr": 2.0, "size": [$w, $h], "sections": {} }
 }
}
JSON
echo "wrote $png (${w}x${h}) and $OUT/watch.json"
