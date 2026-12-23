#!/usr/bin/env bash
# Wait for an artifact another job of this run attempt uploads, and download
# it (decisions § 3151). The two halves of the iOS store capture hand each
# other a file this way because neither job `needs:` the other: they run at
# the same time.
#
#   wait_for_artifact.sh <artifact-name> <dest-dir> <max-seconds> <other-job-name>
#
# Needs GH_TOKEN with actions: read. Exits 0 with the artifact in <dest-dir>,
# 3 when the other job finished without uploading it, 4 at the deadline, 5
# when GitHub refused MAX_FAILURES polls in a row for a reason other than a
# rate limit, which is waited out. The caller prints the ::error::, since only
# it knows what the wait was for.
set -uo pipefail

name="$1"
dest="$2"
max="$3"
other="$4"
MAX_FAILURES=5
# shellcheck source=.github/actions/store-backend-link/github_poll.sh
. "$(dirname "${BASH_SOURCE[0]}")/github_poll.sh"

# One poll: 0 fetched, 1 not there yet, 2 GitHub did not answer.
poll() {
  local id
  github api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/artifacts?name=$name" --jq '.artifacts[0].id // empty' || return 2
  id="$api_out"
  if [ -n "$id" ]; then
    rm -rf "$dest"
    mkdir -p "$dest"
    if github run download "$GITHUB_RUN_ID" --repo "$GITHUB_REPOSITORY" --name "$name" --dir "$dest"; then
      return 0
    fi
    echo "artifact $name is listed but did not download; trying again"
    return 2
  fi
  read_job_status "$other" || return 2
  github_answered
  if [ "$job_status" = completed ]; then
    echo "the job \"$other\" has finished and artifact $name does not exist"
    exit 3
  fi
  return 1
}

deadline=$((SECONDS + max))
while :; do
  poll && exit 0
  if [ "$api_failures" -ge "$MAX_FAILURES" ]; then
    echo "gave up on artifact $name: GitHub refused $api_failures requests in a row, last with: $api_problem"
    exit 5
  fi
  left=$((deadline - SECONDS))
  if [ "$left" -le 0 ]; then
    echo "no artifact $name after ${max} s (the job \"$other\" is ${job_status:-not listed}${api_problem:+; GitHub last said: $api_problem})"
    exit 4
  fi
  # Never sleeps past the deadline, so the last look is at the deadline.
  sleep "$((api_wait < left ? api_wait : left))"
done
