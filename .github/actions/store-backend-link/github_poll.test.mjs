// Run: node --test .github/actions/store-backend-link/github_poll.test.mjs
// Drives github_poll.sh through wait_for_artifact.sh, with a stub `gh` on PATH.

import assert from 'node:assert/strict';
import { test } from 'node:test';
import { FORBIDDEN, run } from './gh_stub.mjs';

// GitHub ends both kinds with an ID and a time that change on every call.
const SUPPORT = 'If you reach out to GitHub Support for help, please include the request ID CALL:AB and timestamp CALL. (HTTP 403)';

test('an error that is not a rate limit is printed once and ends the wait with exit 5', () => {
	const { status, stdout, calls } = run({ error: FORBIDDEN, errorCalls: -1, max: 600 });
	assert.equal(status, 5);
	assert.equal(stdout.match(/^GitHub did not answer: .*$/gm)?.length, 1);
	assert.match(stdout, /^GitHub did not answer: gh: Resource not accessible by integration \(HTTP 403\)$/m);
	assert.match(stdout, /gave up on artifact the-artifact: GitHub refused 5 requests in a row/);
	assert.equal(calls.match(/artifacts\?name=/g)?.length, 5);
});

test('a short outage is printed, then the recovery, and the artifact is still fetched', () => {
	const { status, stdout } = run({ error: 'gh: HTTP 502', errorCalls: 4, appearsOn: 2, max: 600 });
	assert.equal(status, 0);
	assert.deepEqual(stdout.split('\n').slice(0, 2), ['GitHub did not answer: gh: HTTP 502', 'GitHub is answering again']);
});

test('an unanswered artifact question is not read as a missing artifact', () => {
	const { status } = run({ error: 'gh: HTTP 502', errorCalls: 1, jobStatus: 'completed', appearsOn: 1, max: 600 });
	assert.equal(status, 0);
});

for (const [kind, error, reset] of [
	['hourly', `gh: API rate limit exceeded for installation ID 1. ${SUPPORT}`, '1'],
	['secondary', `gh: You have exceeded a secondary rate limit. ${SUPPORT}`, ''],
]) {
	test(`the ${kind} rate limit is waited out past the failure count, and printed once`, () => {
		const { status, stdout, calls } = run({ error, reset, errorCalls: 12, appearsOn: 1, max: 600 });
		assert.equal(status, 0);
		assert.equal(stdout.match(/GitHub did not answer/g)?.length, 1, stdout);
		assert.match(stdout, /rate limit/);
		assert.match(calls, /^api rate_limit /m);
	});
}

test('a rate limit that resets after the deadline ends at the deadline, naming it', () => {
	const reset = String(Math.floor(Date.now() / 1000) + 3600);
	const { status, stdout, calls } = run({ error: `gh: API rate limit exceeded. ${SUPPORT}`, reset, errorCalls: -1, max: 1 });
	assert.equal(status, 4);
	assert.match(stdout, /no artifact the-artifact after 1 s .*GitHub last said: gh: API rate limit exceeded/);
	// One look when the first uses up the second it has, which a loaded runner does.
	const looks = calls.match(/artifacts\?name=/g)?.length ?? 0;
	assert.ok(looks === 1 || looks === 2, `looked ${looks} times: at the start and at the deadline is the most`);
});
