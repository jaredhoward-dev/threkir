# shellcheck shell=bash
# How the two halves of the iOS store capture ask GitHub about each other
# (decisions § 3151). Sourced by wait_for_artifact.sh and hold_for_job.sh;
# written for the macOS runner's bash 3.2 as well as Linux's.
#
# GITHUB_TOKEN gets 1,000 REST requests an hour for the whole repository, so
# every workflow running at the time shares them
# (https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api,
# read 2026-12-22). At one poll a minute a waiting job makes two requests a
# minute, 120 an hour, and the holding job one, 60 an hour. The two jobs never
# wait on each other at once, so a capture run spends at most 120 an hour.
: "${GITHUB_REPOSITORY:?}" "${GITHUB_RUN_ID:?}" "${GITHUB_RUN_ATTEMPT:?}"
POLL_SECONDS="${POLL_SECONDS:-60}"
# GitHub asks for at least a minute after a secondary limit, then longer.
RATE_LIMIT_SECONDS="${RATE_LIMIT_SECONDS:-60}"
RATE_LIMIT_MAX_SECONDS=900

api_out=""
api_problem=""      # the error last printed; empty while GitHub answers
api_failures=0      # failures in a row that were not a rate limit
api_wait="$POLL_SECONDS"
rate_limit_wait="$RATE_LIMIT_SECONDS"
api_errors="$(mktemp)"
trap 'rm -f "$api_errors"' EXIT

# Runs a gh command, leaving its output in api_out. On failure it prints the
# error if it is not the one last printed, and sets api_wait to how long to
# leave GitHub alone.
github() {
  local problem reset
  if api_out="$(gh "$@" 2>"$api_errors")"; then
    return 0
  fi
  # A rate-limit message ends in a request ID and a time, new on every call.
  problem="$(tr '\n' ' ' < "$api_errors" | sed -e 's/ *If you reach out to GitHub Support.*(HTTP/ (HTTP/' -e 's/ *$//' | cut -c1-400)"
  problem="${problem:-gh $1 failed and said nothing}"
  if [ "$problem" != "$api_problem" ]; then
    echo "GitHub did not answer: $problem"
    api_problem="$problem"
  fi
  case "$problem" in
    *"rate limit"* | *"HTTP 429"*)
      # The hourly limit says when it resets, and reading that is not counted. A
      # secondary limit does not, so the wait doubles.
      reset="$(gh api rate_limit --jq '.resources.core | select(.remaining == 0) | .reset' 2>/dev/null || true)"
      case "$reset" in
        "" | *[!0-9]*)
          api_wait="$rate_limit_wait"
          rate_limit_wait=$((rate_limit_wait * 2))
          [ "$rate_limit_wait" -le "$RATE_LIMIT_MAX_SECONDS" ] || rate_limit_wait="$RATE_LIMIT_MAX_SECONDS"
          ;;
        *)
          api_wait=$((reset - $(date +%s) + 1))
          [ "$api_wait" -ge "$POLL_SECONDS" ] || api_wait="$POLL_SECONDS"
          ;;
      esac
      api_failures=0
      ;;
    *)
      api_failures=$((api_failures + 1))
      api_wait="$POLL_SECONDS"
      ;;
  esac
  return 1
}

# Called when every request of one poll was answered.
github_answered() {
  [ -z "$api_problem" ] || echo "GitHub is answering again"
  api_problem=""
  api_failures=0
  api_wait="$POLL_SECONDS"
  rate_limit_wait="$RATE_LIMIT_SECONDS"
}

# Leaves the status of a job of this run attempt in job_status, empty when it
# is not listed.
job_status=""
read_job_status() {
  github api --paginate "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/attempts/$GITHUB_RUN_ATTEMPT/jobs?per_page=100" \
    --jq ".jobs[] | select(.name == \"$1\") | .status" || return 1
  # shellcheck disable=SC2034 # read by the scripts that source this
  job_status="${api_out%%$'\n'*}"
}
