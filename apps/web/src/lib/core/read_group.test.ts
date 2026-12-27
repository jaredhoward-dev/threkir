// npx tsx --test src/lib/core/read_group.test.ts
import { test } from 'node:test';
import { strict as assert } from 'node:assert';

import { readGroup } from './read_group.ts';

test('an answer of null is an answer, and a failed read is not', async () => {
	const group = readGroup();
	assert.deepEqual(await group.read(Promise.resolve(null)), { value: null });
	assert.equal(group.failure, null);
	assert.equal(await group.read(Promise.reject(new Error('down'))), null);
	assert.equal((group.failure as unknown as Error).message, 'down');
});

test('one failed read leaves the others their answers', async () => {
	const group = readGroup();
	const [price, summary] = await Promise.all([
		group.read(Promise.resolve({ price_cents: 1200 })),
		group.read(Promise.reject(new Error('summary')))
	]);
	assert.deepEqual(price, { value: { price_cents: 1200 } });
	assert.equal(summary, null);
});

test('the first failure is the one told', async () => {
	const group = readGroup();
	await group.read(Promise.reject(new Error('first')));
	await group.read(Promise.reject(new Error('second')));
	assert.equal((group.failure as unknown as Error).message, 'first');
});

test('a rejection with no reason still counts as a failure', async () => {
	const group = readGroup();
	await group.read(Promise.reject(undefined));
	assert.notEqual(group.failure, null);
});
