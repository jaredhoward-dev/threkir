"""capture.sh and record-preview.sh read flutter drive's output line by line
and run adb on marker lines from inside that loop. A command there that reads
stdin (adb shell does, unless told -n) swallows the rest of the stream,
the exit marker with it, and a passing run fails as "exited without a status"
(the Android preview job on PR #1504). These run both scripts against stub
flutter and adb whose `adb shell` drains stdin the way the real one does."""

import os
import shutil
import stat
import subprocess
import tempfile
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
echo "I/flutter: 00:00 +0: starting"
echo "I/flutter: $THREKIR_STUB_MARKER"
sleep 0.5
for i in $(seq 1 200); do echo "I/flutter: frame $i"; done
for f in $THREKIR_STUB_FILES; do printf x > "$out/$f"; done
printf 'All tests passed.'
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
    def run_script(self, script, marker, files, exit_code=0):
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
                       THREKIR_STUB_EXIT=str(exit_code))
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


CAPTURE_FILES = ["run-zones.png", "run-splits.png", "run-pacing.png",
                 "progress.png", "plan.png", "coach.png", "session-plan.png",
                 "gym-routine.png", "club.png", "park-course.png",
                 "live-run.png", "bounds.json", "numbers.json"]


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
        stub(bin_dir, "xcrun", "#!/usr/bin/env bash\nexit 0\n")
        self.args = os.path.join(self.root, "flutter-args.txt")
        self.env = dict(os.environ,
                        PATH=bin_dir + os.pathsep + os.environ["PATH"],
                        SUPABASE_ANON_KEY="stub-anon",
                        MAPTILER_KEY="stub-tiles",
                        STORE_APP="mobile_ios",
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


if __name__ == "__main__":
    unittest.main()
