// Run: node --test .github/actions/store-backend-link/wait_for_artifact.test.mjs
// Drives wait_for_artifact.sh with a stub `gh` on PATH; nothing reaches GitHub.

import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { run } from './gh_stub.mjs';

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
