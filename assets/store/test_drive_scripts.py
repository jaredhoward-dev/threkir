"""capture.sh and record-preview.sh read flutter drive's output line by line
and run adb on marker lines from inside that loop. A command there that reads
stdin (adb shell does, unless told -n) swallows the rest of the stream,
the exit marker with it, and a passing run fails as "exited without a status"
(the Android preview job on PR #1504). These run both scripts against stub
flutter and adb whose `adb shell` drains stdin the way the real one does."""

import os
import stat
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))

FLUTTER = r"""#!/usr/bin/env bash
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


if __name__ == "__main__":
    unittest.main()
