#!/usr/bin/env bash
# Wait for an artifact another job of this run attempt uploads, and download
# it (decisions § 3151). The two halves of the iOS store capture hand each
# other a file this way because neither job `needs:` the other: they run at
# the same time.
#
#   wait_for_artifact.sh <artifact-name> <dest-dir> <max-seconds> <other-job-name>
#
# Needs GH_TOKEN with actions: read. Exits 0 with the artifact in <dest-dir>,
# 3 when the other job finished without uploading it, 4 at the deadline. The
# caller prints the ::error::, since only it knows what the wait was for.
set -uo pipefail

name="$1"
dest="$2"
max="$3"
other="$4"
: "${GITHUB_REPOSITORY:?}" "${GITHUB_RUN_ID:?}" "${GITHUB_RUN_ATTEMPT:?}"
POLL_SECONDS="${POLL_SECONDS:-15}"

deadline=$((SECONDS + max))
while :; do
  id="$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/artifacts?name=$name" --jq '.artifacts[0].id // empty' 2>/dev/null || true)"
  if [ -n "$id" ]; then
    rm -rf "$dest"
    mkdir -p "$dest"
    if gh run download "$GITHUB_RUN_ID" --repo "$GITHUB_REPOSITORY" --name "$name" --dir "$dest"; then
      exit 0
    fi
    echo "artifact $name is listed but did not download; trying again"
  fi
  status="$(gh api --paginate "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/attempts/$GITHUB_RUN_ATTEMPT/jobs" \
    --jq ".jobs[] | select(.name == \"$other\") | .status" 2>/dev/null | head -1 || true)"
  if [ "$status" = completed ] && [ -z "$id" ]; then
    echo "the job \"$other\" has finished and artifact $name does not exist"
    exit 3
  fi
  if [ "$SECONDS" -ge "$deadline" ]; then
    echo "no artifact $name after ${max} s (the job \"$other\" is ${status:-not listed})"
    exit 4
  fi
  sleep "$POLL_SECONDS"
done
