#!/usr/bin/env bash
#
# The compose job's last step when the App Store set was not rendered: says
# which capture is missing and what to do, then fails the job.
#
#   IOS_RESULT=success WATCHOS_RESULT=cancelled bash appstore_set_missing.sh
#
# A watch job that never ran is not a failed capture. GitHub drops a queued
# macOS job it finds no runner for after about a quarter of an hour (the
# job's annotation reads "The job was not acquired by Runner of type hosted")
# and reports it as cancelled, or as abandoned in `needs.<job>.result` (run
# 51521610472, and twice on run 50995904909). The iPhone captures took over
# an hour and are already uploaded, so that case names the re-run that keeps
# them.
#
set -euo pipefail

IOS_RESULT="${IOS_RESULT:?}"
WATCHOS_RESULT="${WATCHOS_RESULT:?}"

if [ "$IOS_RESULT" = success ] && [ "$WATCHOS_RESULT" != success ] && [ "$WATCHOS_RESULT" != failure ]; then
  echo "::error::The watchOS capture did not run ($WATCHOS_RESULT): GitHub gave its job no Mac, or the job was cancelled or timed out; 'Capture on the watchOS simulator' says which. No capture failed. store-screenshots-panels holds the Play set only. The iPhone captures are uploaded and kept, so choose 'Re-run failed jobs': only the watch capture and this job run again."
else
  echo "::error::The iOS capture ($IOS_RESULT) or the watchOS capture ($WATCHOS_RESULT) did not succeed, so store-screenshots-panels holds the Play set only. The App Store set comes from the iOS simulator and nowhere else (guideline 2.3.10); see the 'Capture on the iOS simulator' and 'Capture on the watchOS simulator' jobs."
fi
exit 1
