// Run: node --test .github/actions/store-backend-link/wait_for_artifact.test.mjs
// Drives wait_for_artifact.sh with a stub `gh` on PATH; nothing reaches GitHub.

import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const SCRIPT = fileURLToPath(new URL('./wait_for_artifact.sh', import.meta.url));

// The artifact is listed from the call number APPEARS_ON on (0 = never); the
// other job's status is JOB_STATUS; a download fails when DOWNLOAD_FAILS=1.
const GH_STUB = `#!/usr/bin/env bash
printf '%s\\n' "$*" >> "$GH_LOG"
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

/** @param {{ appearsOn?: number, jobStatus?: string, downloadFails?: boolean, max?: number }} knobs */
function run({ appearsOn = 0, jobStatus = 'in_progress', downloadFails = false, max = 0 }) {
	const dir = mkdtempSync(join(tmpdir(), 'wait-for-artifact-'));
	const bin = join(dir, 'bin');
	spawnSync('mkdir', ['-p', bin]);
	writeFileSync(join(bin, 'gh'), GH_STUB);
	chmodSync(join(bin, 'gh'), 0o755);
	const dest = join(dir, 'dest');
	const log = join(dir, 'gh.log');
	const result = spawnSync('bash', [SCRIPT, 'the-artifact', dest, String(max), 'The other job'], {
		encoding: 'utf8',
		timeout: 20_000,
		env: {
			PATH: `${bin}:${process.env.PATH}`,
			GITHUB_REPOSITORY: 'owner/repo',
			GITHUB_RUN_ID: '77',
			GITHUB_RUN_ATTEMPT: '2',
			POLL_SECONDS: '0',
			GH_LOG: log,
			GH_STATE: join(dir, 'state'),
			APPEARS_ON: String(appearsOn),
			JOB_STATUS: jobStatus,
			DOWNLOAD_FAILS: downloadFails ? '1' : '0',
		},
	});
	return { ...result, dest, calls: existsSync(log) ? readFileSync(log, 'utf8') : '' };
}

test('an artifact that is already there is downloaded, from this run and this attempt', () => {
	const { status, dest, calls } = run({ appearsOn: 1 });
	assert.equal(status, 0);
	assert.equal(readFileSync(join(dest, 'file.txt'), 'utf8'), 'payload\n');
	assert.match(calls, /repos\/owner\/repo\/actions\/runs\/77\/artifacts\?name=the-artifact/);
	assert.match(calls, /run download 77 --repo owner\/repo --name the-artifact --dir /);
});

test('it keeps asking until the artifact appears', () => {
	const { status, calls } = run({ appearsOn: 3, max: 15 });
	assert.equal(status, 0);
	assert.equal(calls.match(/artifacts\?name=/g)?.length, 3);
	assert.match(calls, /actions\/runs\/77\/attempts\/2\/jobs/);
});

test('the other job finishing without the artifact is exit 3, not a wait to the deadline', () => {
	const { status, stdout } = run({ jobStatus: 'completed', max: 600 });
	assert.equal(status, 3);
	assert.match(stdout, /"The other job" has finished and artifact the-artifact does not exist/);
});

test('the deadline is exit 4 and says what the other job was doing', () => {
	const { status, stdout } = run({ max: 0 });
	assert.equal(status, 4);
	assert.match(stdout, /no artifact the-artifact after 0 s \(the job "The other job" is in_progress\)/);
});

test('an artifact that is listed but will not download is not reported as fetched', () => {
	const { status, stdout, dest } = run({ appearsOn: 1, downloadFails: true, jobStatus: 'completed', max: 0 });
	assert.equal(status, 4);
	assert.match(stdout, /listed but did not download/);
	assert.equal(existsSync(join(dest, 'file.txt')), false);
});
