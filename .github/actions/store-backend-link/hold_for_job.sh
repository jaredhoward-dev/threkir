#!/usr/bin/env bash
# Hold this job, and the processes it published the backend with, until
# another job of this run attempt has finished (decisions § 3151).
#
#   hold_for_job.sh <other-job-name> <until-epoch-seconds> <work-dir> <part>...
#
# Each part is a process with <work-dir>/<part>.pid and <work-dir>/<part>.log.
# Needs GH_TOKEN with actions: read. Exits 0 when the other job has finished,
# 3 when a part died (its log is printed), 4 at the time given. GitHub not
# answering is printed and never ends the hold: the other job may be in the
# middle of a capture that this would take the stack from.
set -uo pipefail

other="$1"
hold_until="$2"
work="$3"
shift 3
CHECK_SECONDS="${CHECK_SECONDS:-15}"
# shellcheck source=.github/actions/store-backend-link/github_poll.sh
. "$(dirname "${BASH_SOURCE[0]}")/github_poll.sh"

next_poll=0
while :; do
  for part in "$@"; do
    if ! kill -0 "$(cat "$work/$part.pid")" 2>/dev/null; then
      tail -80 "$work/$part.log"
      echo "the $part process has died"
      exit 3
    fi
  done
  now="$(date +%s)"
  if [ "$now" -ge "$next_poll" ] || [ "$now" -ge "$hold_until" ]; then
    if read_job_status "$other"; then
      github_answered
      if [ "$job_status" = completed ]; then
        echo "the job \"$other\" has finished"
        exit 0
      fi
    fi
    next_poll=$((now + api_wait))
  fi
  if [ "$now" -ge "$hold_until" ]; then
    echo "the job \"$other\" had not finished by the time given (it is ${job_status:-not listed}${api_problem:+; GitHub last said: $api_problem})"
    exit 4
  fi
  sleep "$CHECK_SECONDS"
done
