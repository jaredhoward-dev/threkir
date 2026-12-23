// Run: node --test .github/actions/store-backend-link/hold_for_job.test.mjs
// Drives hold_for_job.sh with a stub `gh` on PATH, and checks the time limits the
// workflow gives the two jobs.

import assert from 'node:assert/strict';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { FORBIDDEN, run } from './gh_stub.mjs';

const HOLD = fileURLToPath(new URL('./hold_for_job.sh', import.meta.url));
const WORKFLOW = fileURLToPath(new URL('../../workflows/store-screenshots.yml', import.meta.url));

/**
 * @param {import('./gh_stub.mjs').Knobs} knobs
 * @param {{ seconds: number, alive: boolean }} hold
 */
function hold(knobs, { seconds, alive }) {
	return run(knobs, (dir) => {
		// This test process stands in for a live part; no process has the other id.
		writeFileSync(join(dir, 'gate.pid'), String(alive ? process.pid : 2 ** 30));
		writeFileSync(join(dir, 'gate.log'), 'the gate said this\n');
		return [HOLD, 'The other job', String(Math.floor(Date.now() / 1000) + seconds), dir, 'gate'];
	});
}

test('the hold ends when the other job has finished', () => {
	const { status, stdout } = hold({ jobStatus: 'completed' }, { seconds: 600, alive: true });
	assert.equal(status, 0);
	assert.match(stdout, /the job "The other job" has finished/);
});

test('the hold ends with the log of a part that died', () => {
	const { status, stdout } = hold({}, { seconds: 600, alive: false });
	assert.equal(status, 3);
	assert.match(stdout, /the gate said this\nthe gate process has died/);
});

test('the hold ends at the time given, saying what the other job was doing', () => {
	const { status, stdout } = hold({}, { seconds: 0, alive: true });
	assert.equal(status, 4);
	assert.match(stdout, /had not finished by the time given \(it is in_progress\)/);
});

test('GitHub refusing the hold does not take the stack from a running capture', () => {
	const { status, stdout } = hold({ error: FORBIDDEN, errorCalls: 12, jobStatus: 'completed' }, { seconds: 600, alive: true });
	assert.equal(status, 0);
	assert.equal(stdout.match(/GitHub did not answer/g)?.length, 1);
});

test("the backend job's limits fit together, and outlast the iOS job", () => {
	const workflow = readFileSync(WORKFLOW, 'utf8');
	/** @param {string} name */
	const job = (name) => {
		const text = workflow.split(/^(?=  [a-z-]+:$)/m).find((part) => part.startsWith(`  ${name}:\n`));
		assert.ok(text, `no job ${name}`);
		return text;
	};
	/** @param {string} text @param {RegExp} pattern */
	const number = (text, pattern) => {
		const found = text.match(pattern);
		assert.ok(found, `nothing matches ${pattern}`);
		return Number(found[1]);
	};
	const backend = job('capture-ios-backend');
	const limit = number(backend, /^    timeout-minutes: (\d+)$/m);
	const wait = number(backend, /KEY_WAIT_SECONDS: "(\d+)"/) / 60;
	const holding = number(backend, /HOLD_SECONDS: "(\d+)"/) / 60;
	const ios = number(job('capture-ios'), /^    timeout-minutes: (\d+)$/m);
	assert.ok(limit <= 360, 'GitHub stops a hosted job at 360 minutes');
	assert.ok(holding >= ios, `the hold (${holding} min) covers the iOS job's limit (${ios} min)`);
	assert.ok(wait + holding + 10 <= limit, `${wait} + ${holding} + 10 minutes fit in ${limit}`);
});

// Cloudflare publishes a new quick tunnel's DNS record minutes after the
// tunnel registers, which the wait for the iOS job's first build absorbs.
test('the tunnel opens before the backend waits to be asked for', () => {
	const backend = readFileSync(WORKFLOW, 'utf8').split('\n  capture-ios-backend:\n')[1].split('\n  capture-ios:\n')[0];
	const at = (/** @type {string} */ name) => {
		const index = backend.indexOf(`- name: ${name}\n`);
		assert.notEqual(index, -1, name);
		return index;
	};
	assert.ok(at('Open a quick tunnel') < at('Wait for the iOS job to ask for the backend'));
	assert.ok(at('Start local Supabase stack') < at('Check the stack through the tunnel'));
	assert.ok(at('Check the stack through the tunnel') < at('Hand the endpoint to the iOS job'));
});
