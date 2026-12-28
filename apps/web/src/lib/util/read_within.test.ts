import { test } from 'node:test';
import assert from 'node:assert/strict';

import { readWithin } from './read_within';

test('an answer in time is returned, and a failure is passed on', async () => {
	assert.equal(await readWithin(Promise.resolve(7), 1000), 7);
	await assert.rejects(readWithin(Promise.reject(new Error('boom')), 1000), /boom/);
});

test('a read that never answers is rejected, so what waits for it can go on', async () => {
	await assert.rejects(readWithin(new Promise(() => {}), 5), /no answer within 5 ms/);
});

test('a read that fails after it was given up on is not an unhandled rejection', async () => {
	const unhandled: unknown[] = [];
	const note = (e: unknown) => unhandled.push(e);
	process.on('unhandledRejection', note);
	const late = new Promise<never>((_, reject) => setTimeout(() => reject(new Error('late')), 20));
	await assert.rejects(readWithin(late, 5), /no answer/);
	await new Promise((done) => setTimeout(done, 40));
	process.off('unhandledRejection', note);
	assert.deepEqual(unhandled, []);
});
