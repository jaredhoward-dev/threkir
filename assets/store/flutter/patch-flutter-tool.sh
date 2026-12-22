#!/usr/bin/env bash
#
# Backport flutter/flutter#193142 into the Flutter SDK that drives the iOS
# store capture. Called by .github/workflows/store-screenshots.yml:
#
#   bash assets/store/flutter/patch-flutter-tool.sh [flutter root]
#
# (default: $FLUTTER_ROOT, which flutter-action sets). It edits that SDK, so by
# hand point it at a copy. It starts from the SDK's own committed file each
# time, because the runner's SDK cache can hold one that is already patched.
#
# flutter drive learns the app's Dart VM service URL from one line the app logs
# as it starts, read through `simctl spawn <udid> log stream`. The tool started
# that stream and launched the app without waiting for it, and the stream drops
# whatever was logged before it attached. When the app won, the tool waited for
# that line for ever with the app running normally (flutter/flutter#181771;
# runs 50550502355 and 50812833371, decisions § 3154). The patch is the
# upstream fix, merged 2026-10-15 and in no stable release up to 3.50.4,
# re-based onto the pinned version.
#
set -euo pipefail

ROOT="${1:-${FLUTTER_ROOT:?pass the Flutter SDK root, or set FLUTTER_ROOT}}"
PATCH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/await-simulator-log-stream.patch"
SOURCE=packages/flutter_tools/lib/src/ios/simulators.dart
SNAPSHOT="$ROOT/bin/cache/flutter_tools.snapshot"
# A string only the patched tool carries.
MARK="The iOS simulator log stream did not start"

if git -C "$ROOT" grep -q "$MARK" HEAD -- "$SOURCE"; then
  echo "::warning::Flutter at $ROOT ships the fix for flutter/flutter#181771 itself; delete assets/store/flutter/ and the workflow step that calls it."
  exit 0
fi
git -C "$ROOT" checkout --quiet HEAD -- "$SOURCE"
if ! git -C "$ROOT" apply "$PATCH"; then
  echo "error: $PATCH does not apply to the Flutter SDK at $ROOT. The Flutter pin has moved to a version without the fix: re-base the patch from https://github.com/flutter/flutter/pull/193142 onto it." >&2
  exit 1
fi

# The tool runs from a snapshot, rebuilt only when its stamp is missing or
# names another revision.
rm -f "$ROOT/bin/cache/flutter_tools.stamp"
"$ROOT/bin/flutter" --version
grep -q "$MARK" "$SNAPSHOT" \
  || { echo "error: $SNAPSHOT was not rebuilt from the patched source, so flutter drive can still miss its app" >&2; exit 1; }
echo "flutter drive now waits for the simulator's log stream before it launches the app"
