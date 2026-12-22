// A stub `gh` for the suites of the shells beside it, so nothing reaches GitHub.

import { spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const WAIT = fileURLToPath(new URL('./wait_for_artifact.sh', import.meta.url));

export const FORBIDDEN = 'gh: Resource not accessible by integration (HTTP 403)';

// The artifact is listed from the call number APPEARS_ON on (0 = never); the
// other job's status is JOB_STATUS; a download fails when DOWNLOAD_FAILS=1.
// The first ERROR_CALLS counted calls (all, when negative) fail with ERROR
// on stderr, and `gh api rate_limit` answers RESET.
const GH_STUB = `#!/usr/bin/env bash
printf '%s\\n' "$*" >> "$GH_LOG"
if [ "$1 $2" = 'api rate_limit' ]; then
  [ -z "$RESET" ] || echo "$RESET"
  exit 0
fi
c=$(( $(cat "$GH_STATE.calls" 2>/dev/null || echo 0) + 1 ))
echo "$c" > "$GH_STATE.calls"
if [ "$ERROR_CALLS" -lt 0 ] || [ "$c" -le "$ERROR_CALLS" ]; then
  printf '%s\\n' "\${ERROR//CALL/$c}" >&2
  exit 1
fi
if [ "$1" = api ]; then
  case "$*" in
    */artifacts\\?name=*)
      n=$(( $(cat "$GH_STATE" 2>/dev/null || echo 0) + 1 ))
      echo "$n" > "$GH_STATE"
      if [ "$APPEARS_ON" -gt 0 ] && [ "$n" -ge "$APPEARS_ON" ]; then echo 4242; fi;;
    */jobs*) echo "$JOB_STATUS";;
  esac
  exit 0
fi
if [ "$1" = run ] && [ "$2" = download ]; then
  [ "$DOWNLOAD_FAILS" = 1 ] && exit 1
  while [ $# -gt 0 ]; do
    case "$1" in --dir) dir=$2; shift 2;; *) shift;; esac
  done
  echo payload > "$dir/file.txt"
  exit 0
fi
exit 9
`;

/**
 * @typedef {{ appearsOn?: number, jobStatus?: string, downloadFails?: boolean, max?: number,
 *   error?: string, errorCalls?: number, reset?: string }} Knobs
 */

/**
 * @param {Knobs} knobs
 * @param {(dir: string) => string[]} [command] what to run, given the scratch directory
 */
export function run(
	{ appearsOn = 0, jobStatus = 'in_progress', downloadFails = false, max = 0, error = '', errorCalls = 0, reset = '' },
	command = (dir) => [WAIT, 'the-artifact', join(dir, 'dest'), String(max), 'The other job'],
) {
	const dir = mkdtempSync(join(tmpdir(), 'wait-for-artifact-'));
	const bin = join(dir, 'bin');
	spawnSync('mkdir', ['-p', bin]);
	writeFileSync(join(bin, 'gh'), GH_STUB);
	chmodSync(join(bin, 'gh'), 0o755);
	const dest = join(dir, 'dest');
	const log = join(dir, 'gh.log');
	const result = spawnSync('bash', command(dir), {
		encoding: 'utf8',
		timeout: 20_000,
		env: {
			PATH: `${bin}:${process.env.PATH}`,
			GITHUB_REPOSITORY: 'owner/repo',
			GITHUB_RUN_ID: '77',
			GITHUB_RUN_ATTEMPT: '2',
			POLL_SECONDS: '0',
			RATE_LIMIT_SECONDS: '0',
			CHECK_SECONDS: '0',
			ERROR: error,
			ERROR_CALLS: String(errorCalls),
			RESET: reset,
			GH_LOG: log,
			GH_STATE: join(dir, 'state'),
			APPEARS_ON: String(appearsOn),
			JOB_STATUS: jobStatus,
			DOWNLOAD_FAILS: downloadFails ? '1' : '0',
		},
	});
	return { ...result, dest, calls: existsSync(log) ? readFileSync(log, 'utf8') : '' };
}
