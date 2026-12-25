"""capture.sh and record-preview.sh read flutter drive's output line by line
and run adb on marker lines from inside that loop. A command there that reads
stdin (adb shell does, unless told -n) swallows the rest of the stream,
the exit marker with it, and a passing run fails as "exited without a status"
(the Android preview job on PR #1504). These run both scripts against stub
flutter and adb whose `adb shell` drains stdin the way the real one does."""

import os
import re
import shutil
import stat
import subprocess
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))

FLUTTER = r"""#!/usr/bin/env bash
[ -n "${THREKIR_STUB_ARGS:-}" ] && printf '%s\n' "$*" >> "$THREKIR_STUB_ARGS"
if [ "$1" = build ]; then
  target=""
  while [ $# -gt 0 ]; do
    [ "$1" = --target ] && target="$2"
    shift
  done
  mkdir -p build/ios/iphonesimulator/Runner.app
  printf '%s' "$target" > build/ios/iphonesimulator/Runner.app/target
  exit "${THREKIR_STUB_BUILD_EXIT:-0}"
fi
out="${STORE_SCREENSHOTS_DIR:-$STORE_PREVIEW_DIR}"
# A build that outlasts the connect bound, as a cold Gradle build does.
if [ -n "${THREKIR_STUB_BUILD_S:-}" ]; then
  sleep "$THREKIR_STUB_BUILD_S"
  echo "✓ Built build/app/outputs/flutter-apk/app-profile.apk (92.1MB)"
fi
# An app that never connects, as in run 50509776558's capture.
[ -z "${THREKIR_STUB_NO_APP:-}" ] || sleep 60
echo "I/flutter: 00:00 +0: starting"
echo "I/flutter: $THREKIR_STUB_MARKER"
sleep 0.5
for i in $(seq 1 200); do echo "I/flutter: frame $i"; done
for f in $THREKIR_STUB_FILES; do printf x > "$out/$f"; done
printf 'All tests passed.'
# A drive that prints the suite's result and then never exits, as the iOS
# preview's did in run 50496497623.
if [ -n "${THREKIR_STUB_HANG:-}" ]; then
  echo "flutter: 04:52 +1 -1: Some tests failed."
  sleep 60
fi
# A child left behind with the drive's output still open, as a log reader
# flutter drive starts can be.
[ -n "${THREKIR_STUB_LINGER:-}" ] && sleep "$THREKIR_STUB_LINGER" &
exit "${THREKIR_STUB_EXIT:-0}"
"""

# `adb shell` reads stdin to EOF unless given -n, as the real client does; a
# backgrounded screenrecord keeps reading until the stream ends.
ADB = r"""#!/usr/bin/env bash
args=" $* "
if [[ "$args" == *" pull "* ]]; then
  printf x > "${@: -1}"
  exit 0
fi
if [[ "$args" == *" shell "* && "$args" != *" shell -n "* ]]; then
  cat > /dev/null
fi
exit 0
"""


def stub(directory, name, body):
    path = os.path.join(directory, name)
    with open(path, "w") as f:
        f.write(body)
    os.chmod(path, os.stat(path).st_mode | stat.S_IEXEC)


class DriveScriptTest(unittest.TestCase):
    def run_script(self, script, marker, files, exit_code=0, **extra):
        with tempfile.TemporaryDirectory() as tmp:
            bin_dir = os.path.join(tmp, "bin")
            os.mkdir(bin_dir)
            stub(bin_dir, "flutter", FLUTTER)
            stub(bin_dir, "adb", ADB)
            env = dict(os.environ,
                       PATH=bin_dir + os.pathsep + os.environ["PATH"],
                       SUPABASE_ANON_KEY="stub",
                       STORE_APP="mobile_android",
                       THREKIR_STUB_MARKER=marker,
                       THREKIR_STUB_FILES=" ".join(files),
                       THREKIR_STUB_EXIT=str(exit_code),
                       TMPDIR=tmp)
            env.update(extra)
            return subprocess.run(
                ["bash", os.path.join(HERE, script), "emulator-5554",
                 os.path.join(tmp, "out")],
                env=env, capture_output=True, text=True, timeout=60,
                stdin=subprocess.DEVNULL)

    def test_record_preview_keeps_the_exit_marker_past_the_recorder(self):
        r = self.run_script("record-preview.sh", "THREKIR_PREVIEW_READY",
                            ["marks.json"])
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("THREKIR_DRIVE_EXIT=0", r.stdout)
        self.assertIn("I/flutter: frame 200", r.stdout)

    def test_capture_keeps_the_exit_marker_past_the_grants(self):
        files = ["run-zones.png", "run-splits.png", "run-pacing.png",
                 "progress.png", "plan.png", "coach.png", "session-plan.png",
                 "gym-routine.png", "club.png", "park-course.png",
                 "live-run.png", "bounds.json", "numbers.json"]
        r = self.run_script("capture.sh", "THREKIR_GRANT_RUN_PERMISSIONS",
                            files)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("THREKIR_DRIVE_EXIT=0", r.stdout)
        self.assertIn("I/flutter: frame 200", r.stdout)

    # Both scripts run under set -e, which the drive's process substitution
    # inherits: a failing drive used to end it before the marker, so every
    # real test failure read as "exited without a status".
    def test_a_failing_drive_reports_its_own_status(self):
        for script, marker, files in (
                ("record-preview.sh", "THREKIR_PREVIEW_READY", ["marks.json"]),
                ("capture.sh", "THREKIR_GRANT_RUN_PERMISSIONS", [])):
            with self.subTest(script=script):
                r = self.run_script(script, marker, files, exit_code=1)
                self.assertNotEqual(r.returncode, 0)
                self.assertIn("THREKIR_DRIVE_EXIT=1", r.stdout)
                self.assertIn("flutter drive exited 1;", r.stderr)

    # Run 50439139258's preview step printed the exit marker and then sat 15
    # minutes, until its limit: the read loop waited for an end of stream that
    # a leftover process held off, or for a recorder that never finished.
    def test_a_process_left_holding_the_stream_does_not_hold_the_script(self):
        for script, marker, files in (
                ("record-preview.sh", "THREKIR_PREVIEW_READY", ["marks.json"]),
                ("capture.sh", "THREKIR_GRANT_RUN_PERMISSIONS", CAPTURE_FILES)):
            with self.subTest(script=script):
                started = time.monotonic()
                r = self.run_script(script, marker, files,
                                    THREKIR_STUB_LINGER="40")
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertLess(time.monotonic() - started, 20)

    def test_an_app_that_never_connects_ends_the_drive(self):
        started = time.monotonic()
        r = self.run_script("capture.sh", "THREKIR_GRANT_RUN_PERMISSIONS",
                            CAPTURE_FILES, THREKIR_STUB_NO_APP="1",
                            THREKIR_STUB_BUILD_S="0",
                            STORE_DRIVE_CONNECT_S="2")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("did not connect to flutter drive within 2 s", r.stderr)
        self.assertIn("---- the drive's processes", r.stderr)
        self.assertIn("flutter drive exited no-app", r.stderr)
        self.assertLess(time.monotonic() - started, 30)

    # The bound times the launch, not the drive's own build: run 50522649470
    # killed the Android capture mid-Gradle-build.
    def test_the_connect_bound_starts_after_the_drive_builds(self):
        r = self.run_script("capture.sh", "THREKIR_GRANT_RUN_PERMISSIONS",
                            CAPTURE_FILES, THREKIR_STUB_BUILD_S="4",
                            STORE_DRIVE_CONNECT_S="2")
        self.assertEqual(r.returncode, 0, r.stderr)
        started = time.monotonic()
        r = self.run_script("capture.sh", "THREKIR_GRANT_RUN_PERMISSIONS",
                            CAPTURE_FILES, THREKIR_STUB_BUILD_S="1",
                            THREKIR_STUB_NO_APP="1",
                            STORE_DRIVE_CONNECT_S="2")
        self.assertIn("flutter drive exited no-app", r.stderr)
        self.assertLess(time.monotonic() - started, 30)

    # A step killed at its limit orphans its drive, which can later install
    # over the next step's running app. The next run ends it first.
    def test_a_drive_left_by_an_earlier_run_is_ended_first(self):
        with tempfile.TemporaryDirectory() as tmp:
            left = subprocess.Popen(["sleep", "60"], start_new_session=True)
            try:
                with open(os.path.join(
                        tmp, "threkir-store-drive-emulator-5554.pid"), "w") as f:
                    f.write(str(left.pid))
                r = self.run_script("record-preview.sh",
                                    "THREKIR_PREVIEW_READY", ["marks.json"],
                                    TMPDIR=tmp)
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertIn("left its drive running", r.stderr)
                self.assertIsNotNone(left.wait(timeout=15))
            finally:
                if left.poll() is None:
                    left.kill()

    def test_a_drive_that_outlives_its_result_is_killed(self):
        for script, marker, files in (
                ("record-preview.sh", "THREKIR_PREVIEW_READY", ["marks.json"]),
                ("capture.sh", "THREKIR_GRANT_RUN_PERMISSIONS", CAPTURE_FILES)):
            with self.subTest(script=script):
                started = time.monotonic()
                r = self.run_script(script, marker, files,
                                    THREKIR_STUB_HANG="1",
                                    STORE_DRIVE_EXIT_S="2")
                self.assertNotEqual(r.returncode, 0)
                self.assertIn("did not exit within 2 s", r.stderr)
                self.assertIn("flutter drive exited hung", r.stderr)
                self.assertLess(time.monotonic() - started, 30)


CAPTURE_FILES = ["run-zones.png", "run-splits.png", "run-pacing.png",
                 "progress.png", "plan.png", "coach.png", "session-plan.png",
                 "gym-routine.png", "club.png", "park-course.png",
                 "live-run.png", "bounds.json", "numbers.json"]


# Logs each call beside flutter's, so a test can read their order. A privacy
# grant fails when THREKIR_STUB_PRIVACY_EXIT says so; recordVideo writes its
# file on SIGINT, or ignores it under THREKIR_STUB_RECORDER_STUCK.
XCRUN = r"""#!/usr/bin/env bash
[ -n "${THREKIR_STUB_ARGS:-}" ] && printf 'xcrun %s\n' "$*" >> "$THREKIR_STUB_ARGS"
if [ "$2" = privacy ]; then exit "${THREKIR_STUB_PRIVACY_EXIT:-0}"; fi
if [ "$2" = io ]; then
  # Not a bash trap: bash runs a backgrounded command with SIGINT ignored,
  # and a shell cannot trap a signal ignored on entry. The real simctl takes
  # it regardless, as Python's handler does.
  exec python3 -c "$RECORDER" "${@: -1}"
fi
exit 0
"""

RECORDER = r"""
import os, signal, sys, time
def finish(*_):
    open(sys.argv[1], "w").write("x")
    sys.exit(0)
stuck = os.environ.get("THREKIR_STUB_RECORDER_STUCK")
signal.signal(signal.SIGINT, signal.SIG_IGN if stuck else finish)
while True:
    time.sleep(0.2)
"""


# Four CPUs; each vm.loadavg read takes the next one-minute load from
# THREKIR_STUB_LOADS (the last one repeats), or 0.5 without the file.
SYSCTL = r"""#!/usr/bin/env bash
if [ "$2" = hw.ncpu ]; then echo 4; exit 0; fi
f="${THREKIR_STUB_LOADS:-}"
if [ -n "$f" ] && [ -s "$f" ]; then
  load="$(head -1 "$f")"
  [ "$(wc -l < "$f")" -le 1 ] || { tail -n +2 "$f" > "$f.next"; mv "$f.next" "$f"; }
else
  load=0.50
fi
echo "{ $load 0.40 0.30 }"
"""


class IosPrebuiltAppTest(unittest.TestCase):
    """flutter drive retries a failed launch with whatever app is in the build
    directory. On iOS that was the plain app an earlier step built, which has
    no driver extension, so run 50125650687 waited 2 h 10 min for a test that
    never started. These run the scripts in a copy of the repo layout, so the
    app directories they build and remove are the copy's."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.root = self._tmp.name
        store = os.path.join(self.root, "assets", "store")
        os.makedirs(store)
        for name in ("capture.sh", "record-preview.sh", "build-ios-apps.sh",
                     "drive_env.sh"):
            shutil.copy(os.path.join(HERE, name), store)
        self.app = os.path.join(self.root, "apps", "mobile_ios")
        os.makedirs(self.app)
        bin_dir = os.path.join(self.root, "bin")
        os.mkdir(bin_dir)
        stub(bin_dir, "flutter", FLUTTER)
        stub(bin_dir, "xcrun", XCRUN)
        stub(bin_dir, "sysctl", SYSCTL)
        self.loads = os.path.join(self.root, "loads.txt")
        self.args = os.path.join(self.root, "flutter-args.txt")
        self.env = dict(os.environ,
                        PATH=bin_dir + os.pathsep + os.environ["PATH"],
                        SUPABASE_ANON_KEY="stub-anon",
                        MAPTILER_KEY="stub-tiles",
                        STORE_APP="mobile_ios",
                        RECORDER=RECORDER,
                        TMPDIR=self.root,
                        THREKIR_STUB_LOADS=os.path.join(self.root, "loads.txt"),
                        STORE_QUIET_POLL_S="0",
                        THREKIR_STUB_ARGS=self.args,
                        THREKIR_STUB_MARKER="THREKIR_GRANT_RUN_PERMISSIONS",
                        THREKIR_STUB_FILES=" ".join(CAPTURE_FILES))

    def tearDown(self):
        self._tmp.cleanup()

    def run_store(self, script, *args, **env):
        return subprocess.run(
            ["bash", os.path.join(self.root, "assets", "store", script),
             *args],
            env=dict(self.env, **env), capture_output=True, text=True,
            timeout=60, stdin=subprocess.DEVNULL, cwd=self.root)

    def calls(self):
        with open(self.args) as f:
            return [line.split() for line in f.read().splitlines()]

    def test_builds_each_target_into_its_own_app(self):
        out = os.path.join(self.root, "apps-out")
        r = self.run_store("build-ios-apps.sh", out)
        self.assertEqual(r.returncode, 0, r.stderr)
        for name, target in (
                ("capture", "store_screenshots_capture.dart"),
                ("preview", "app_preview_capture.dart")):
            with open(os.path.join(out, name, "Runner.app", "target")) as f:
                self.assertEqual(f.read(),
                                 "integration_test/store/" + target)

    def test_a_failed_build_fails_the_script(self):
        r = self.run_store("build-ios-apps.sh",
                           os.path.join(self.root, "apps-out"),
                           THREKIR_STUB_BUILD_EXIT="1")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("did not build for the simulator", r.stderr)

    def test_the_drive_runs_the_prebuilt_app_with_the_defines_it_was_built_with(self):
        out = os.path.join(self.root, "apps-out")
        self.assertEqual(self.run_store("build-ios-apps.sh", out).returncode, 0)
        binary = os.path.join(out, "capture", "Runner.app")
        r = self.run_store("capture.sh", "SIM-UDID",
                           os.path.join(self.root, "shots"),
                           STORE_APP_BINARY=binary)
        self.assertEqual(r.returncode, 0, r.stderr)
        build, drive = self.calls()[0], self.calls()[-1]
        self.assertEqual(drive[0], "drive")
        i = drive.index("--use-application-binary")
        self.assertEqual(drive[i + 1], binary)
        defines = [a for a in drive if a.startswith("--dart-define=")]
        self.assertIn("--dart-define=SUPABASE_ANON_KEY=stub-anon", defines)
        self.assertEqual(
            defines, [a for a in build if a.startswith("--dart-define=")])

    def test_without_a_prebuilt_app_the_stale_one_is_removed_first(self):
        stale = os.path.join(self.app, "build", "ios", "iphonesimulator",
                             "Runner.app")
        os.makedirs(stale)
        r = self.run_store("capture.sh", "SIM-UDID",
                           os.path.join(self.root, "shots"))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(os.path.exists(stale))
        self.assertNotIn("--use-application-binary", self.calls()[-1])

    def test_a_missing_prebuilt_app_fails_before_the_drive(self):
        r = self.run_store("record-preview.sh", "SIM-UDID",
                           os.path.join(self.root, "footage"),
                           STORE_APP_BINARY=os.path.join(self.root, "nope.app"))
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("is not a built app", r.stderr)
        self.assertFalse(os.path.exists(self.args))

    # `simctl privacy grant motion` terminates a running app, which is how the
    # preview lost its app under the driver in run 50439139258. Both scripts
    # install the prebuilt app and grant before flutter drive starts it, and
    # grant nothing once it runs.
    def test_permissions_are_granted_before_the_app_launches(self):
        out = os.path.join(self.root, "apps-out")
        self.assertEqual(self.run_store("build-ios-apps.sh", out).returncode, 0)
        for script, name, marker, files in (
                ("capture.sh", "capture", "THREKIR_GRANT_RUN_PERMISSIONS",
                 CAPTURE_FILES),
                ("record-preview.sh", "preview", "THREKIR_PREVIEW_READY",
                 ["marks.json"])):
            with self.subTest(script=script):
                os.remove(self.args)
                binary = os.path.join(out, name, "Runner.app")
                r = self.run_store(script, "SIM-UDID",
                                   os.path.join(self.root, name),
                                   STORE_APP_BINARY=binary,
                                   THREKIR_STUB_MARKER=marker,
                                   THREKIR_STUB_FILES=" ".join(files))
                self.assertEqual(r.returncode, 0, r.stderr)
                calls = self.calls()
                drive = [c[0] for c in calls].index("drive")
                before = [c[1:] for c in calls[:drive] if c[0] == "xcrun"]
                self.assertEqual(before, [
                    ["simctl", "terminate", "SIM-UDID", "com.threkir.app"],
                    ["simctl", "install", "SIM-UDID", binary],
                    ["simctl", "privacy", "SIM-UDID", "grant", "location",
                     "com.threkir.app"],
                    ["simctl", "privacy", "SIM-UDID", "grant", "motion",
                     "com.threkir.app"]])
                self.assertFalse([c for c in calls[drive:]
                                  if c[:3] == ["xcrun", "simctl", "privacy"]])

    # The dump is what tells a drive that missed its app's one log line
    # (decisions § 3154) from an app whose engine never started, so the
    # engine's own lines come first, where the tail cannot cut them off.
    def test_an_ios_app_that_never_connects_dumps_its_engine_log_first(self):
        r = self.run_store("capture.sh", "SIM-UDID",
                           os.path.join(self.root, "shots"),
                           THREKIR_STUB_NO_APP="1", THREKIR_STUB_BUILD_S="0",
                           STORE_DRIVE_CONNECT_S="2")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("flutter drive exited no-app", r.stderr)
        engine = r.stderr.index("---- what its Flutter engine logged")
        self.assertLess(engine, r.stderr.index("---- the simulator's log"))
        shows = [" ".join(c) for c in self.calls() if c[4:6] == ["log", "show"]]
        self.assertEqual(len(shows), 2)
        self.assertIn('senderImagePath ENDSWITH "/Flutter"', shows[0])

    def test_the_drive_waits_for_the_host_to_settle(self):
        with open(self.loads, "w") as f:
            f.write("50\n50\n3\n50\n3\n3\n3\n")
        r = self.run_store("capture.sh", "SIM-UDID",
                           os.path.join(self.root, "shots"))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.count("host load "), 7)
        self.assertIn("host load 3 (settled below 16: 3 of 3)", r.stdout)

    def test_a_host_that_never_settles_is_driven_anyway(self):
        with open(self.loads, "w") as f:
            f.write("50\n")
        r = self.run_store("capture.sh", "SIM-UDID",
                           os.path.join(self.root, "shots"),
                           STORE_QUIET_MAX_S="0")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("still 50 after 0 s; driving anyway", r.stderr)
        self.assertIn("drive", [c[0] for c in self.calls()])

    def test_a_failed_grant_fails_before_the_drive(self):
        r = self.run_store("capture.sh", "SIM-UDID",
                           os.path.join(self.root, "shots"),
                           THREKIR_STUB_PRIVACY_EXIT="1")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("could not grant location", r.stderr)
        self.assertNotIn("drive", [c[0] for c in self.calls()])

    def test_a_recorder_that_never_finishes_fails_the_preview(self):
        started = time.monotonic()
        r = self.run_store("record-preview.sh", "SIM-UDID",
                           os.path.join(self.root, "footage"),
                           THREKIR_STUB_MARKER="THREKIR_PREVIEW_READY",
                           THREKIR_STUB_FILES="marks.json",
                           THREKIR_STUB_RECORDER_STUCK="1",
                           STORE_RECORDER_STOP_S="2")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("did not finish its file within 2 s", r.stderr)
        self.assertLess(time.monotonic() - started, 20)

    def test_the_ios_recording_is_written_and_kept(self):
        out = os.path.join(self.root, "footage")
        r = self.run_store("record-preview.sh", "SIM-UDID", out,
                           THREKIR_STUB_MARKER="THREKIR_PREVIEW_READY",
                           THREKIR_STUB_FILES="marks.json")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(os.path.getsize(os.path.join(out, "recording.mp4")))


# Just enough SDK for patch-flutter-tool.sh: a git repository holding the
# source file, and a flutter that rebuilds the tool's snapshot from it only
# when the stamp is gone, as the real one does.
SDK_FLUTTER = r"""#!/usr/bin/env bash
cd "$(dirname "$0")/.." || exit 1
if [ ! -f bin/cache/flutter_tools.stamp ]; then
  cp packages/flutter_tools/lib/src/ios/simulators.dart bin/cache/flutter_tools.snapshot
  touch bin/cache/flutter_tools.stamp
fi
"""


class PatchFlutterToolTest(unittest.TestCase):
    SOURCE = "packages/flutter_tools/lib/src/ios/simulators.dart"
    MARK = "The iOS simulator log stream did not start"

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.root = self._tmp.name
        # The patch's own "before" side, at the lines it names: the source it
        # was made against, as far as git apply can tell.
        lines = {}
        with open(os.path.join(HERE, "flutter",
                               "await-simulator-log-stream.patch")) as f:
            at = 0
            for line in f:
                if line.startswith("@@"):
                    at = int(line.split()[1].split(",")[0][1:])
                elif at and line[0] in " -":
                    lines[at] = line[1:]
                    at += 1
        self.write(self.SOURCE, "".join(
            lines.get(n, "\n") for n in range(1, max(lines) + 1)))
        self.write("bin/cache/flutter_tools.snapshot", "old")
        self.write("bin/cache/flutter_tools.stamp", "")
        stub(os.path.join(self.root, "bin"), "flutter", SDK_FLUTTER)
        self.git("init", "-q")
        self.commit()

    def tearDown(self):
        self._tmp.cleanup()

    def write(self, name, text):
        path = os.path.join(self.root, name)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(text)

    def read(self, name):
        with open(os.path.join(self.root, name)) as f:
            return f.read()

    def git(self, *args):
        subprocess.run(["git", "-C", self.root, "-c", "user.name=t",
                        "-c", "user.email=t@example.com", *args], check=True)

    def commit(self):
        self.git("add", self.SOURCE)
        self.git("commit", "-qm", "sdk")

    def patch(self):
        return subprocess.run(
            ["bash", os.path.join(HERE, "flutter", "patch-flutter-tool.sh"),
             self.root], capture_output=True, text=True, timeout=60)

    def test_the_tool_is_rebuilt_from_the_patched_source(self):
        for attempt in ("clean SDK", "SDK cached with the patch in it"):
            with self.subTest(attempt):
                r = self.patch()
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertIn(self.MARK,
                              self.read("bin/cache/flutter_tools.snapshot"))
                self.assertEqual(self.read(self.SOURCE).count(self.MARK), 1)

    def test_a_flutter_the_patch_does_not_fit_fails(self):
        self.write(self.SOURCE, "// another version\n")
        self.commit()
        r = self.patch()
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("does not apply to the Flutter SDK", r.stderr)

    def test_a_flutter_with_the_fix_says_to_delete_the_patch(self):
        self.write(self.SOURCE, "// " + self.MARK + "\n")
        self.commit()
        r = self.patch()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("delete assets/store/flutter/", r.stdout)
        self.assertEqual(self.read("bin/cache/flutter_tools.snapshot"), "old")

    # An iOS drive on an unpatched tool hangs only some of the time, so a
    # dropped step would not show on the change that dropped it.
    def test_the_ios_capture_patches_flutter_before_it_uses_it(self):
        with open(WORKFLOW) as f:
            job = f.read().split("\n  capture-ios:\n")[1]
        job = job.split("\n  capture-watchos:\n")[0]
        self.assertLess(job.index("flutter/patch-flutter-tool.sh"),
                        job.index("melos bootstrap"))


class IosStepLimitsTest(unittest.TestCase):
    """The preview's step limit was the settling wait's own maximum, so on a
    host that stayed busy the runner killed the step before the wait gave up
    and the drive was never started (runs 50742851052 and 50995904909)."""

    # Seconds of suite: the longest passing run of each so far, rounded up.
    SUITE = {"Capture the store screens": 660, "Record the preview footage": 420}

    def test_each_step_outlasts_the_bounds_inside_it(self):
        with open(WORKFLOW) as f:
            job = f.read().split("\n  capture-ios:\n")[1]
        with open(os.path.join(HERE, "drive_env.sh")) as f:
            env = f.read()
        with open(os.path.join(HERE, "record-preview.sh")) as f:
            env += f.read()

        def default(name):
            return int(re.search(r"\$\{%s:-(\d+)\}" % name, env).group(1))

        for name, suite in self.SUITE.items():
            with self.subTest(name):
                step = job.split("      - name: %s\n" % name)[1]
                step = step.split("\n      - name: ")[0]
                limit = int(re.search(r"timeout-minutes: (\d+)", step).group(1))
                quiet = re.search(r'STORE_QUIET_MAX_S: "(\d+)"', step)
                quiet = int(quiet.group(1)) if quiet else default("STORE_QUIET_MAX_S")
                bounds = (quiet + default("STORE_DRIVE_CONNECT_S") + suite
                          + default("STORE_DRIVE_EXIT_S")
                          + default("STORE_RECORDER_STOP_S"))
                self.assertGreater(limit * 60, bounds)


class AppStoreSetMissingTest(unittest.TestCase):
    """Run 51521610472 captured every iPhone screen, GitHub then found no Mac
    for the four-minute watch job, and the compose job's message sent the
    reader to two capture jobs of which neither had failed."""

    def verdict(self, ios, watchos):
        return subprocess.run(
            ["bash", os.path.join(HERE, "appstore_set_missing.sh")],
            env={**os.environ, "IOS_RESULT": ios, "WATCHOS_RESULT": watchos},
            capture_output=True, text=True, timeout=30)

    def test_a_watch_job_that_never_ran_names_the_rerun_that_keeps_the_phone_set(self):
        for result in ("abandoned", "cancelled", "skipped"):
            with self.subTest(result):
                r = self.verdict("success", result)
                self.assertEqual(r.returncode, 1)
                self.assertEqual(r.stdout.count("::error::"), 1, r.stdout)
                self.assertIn("did not run (%s)" % result, r.stdout)
                self.assertIn("Re-run failed jobs", r.stdout)
                self.assertNotIn("did not succeed", r.stdout)

    def test_a_failed_capture_is_still_called_a_failed_capture(self):
        for ios, watchos in (("success", "failure"), ("failure", "success"),
                             ("failure", "cancelled"), ("skipped", "abandoned")):
            with self.subTest(ios=ios, watchos=watchos):
                r = self.verdict(ios, watchos)
                self.assertEqual(r.returncode, 1)
                self.assertEqual(r.stdout.count("::error::"), 1, r.stdout)
                self.assertIn("The iOS capture (%s) or the watchOS capture (%s)"
                              % (ios, watchos), r.stdout)
                self.assertNotIn("Re-run failed jobs", r.stdout)

    def test_a_missing_result_fails_without_a_verdict(self):
        env = {k: v for k, v in os.environ.items()
               if k not in ("IOS_RESULT", "WATCHOS_RESULT")}
        r = subprocess.run(
            ["bash", os.path.join(HERE, "appstore_set_missing.sh")],
            env=env, capture_output=True, text=True, timeout=30)
        self.assertNotEqual(r.returncode, 0)
        self.assertNotIn("::error::", r.stdout)

    def test_the_compose_job_ends_on_it_with_both_results(self):
        with open(WORKFLOW) as f:
            job = f.read().split("\n  compose:\n")[1].split("\n  preview:\n")[0]
        step = job.split("      - name: ")[-1]
        self.assertIn("run: bash assets/store/appstore_set_missing.sh", step)
        self.assertIn("IOS_RESULT: ${{ needs.capture-ios.outputs.screens"
                      " || needs.capture-ios.result }}", step)
        self.assertIn("WATCHOS_RESULT: ${{ needs.capture-watchos.result }}", step)
        self.assertIn("needs.capture-watchos.result != 'success'", step)


WORKFLOW = os.path.join(HERE, "..", "..", ".github", "workflows",
                        "store-screenshots.yml")


if __name__ == "__main__":
    unittest.main()
