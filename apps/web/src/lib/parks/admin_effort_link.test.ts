import { test } from 'node:test';
import assert from 'node:assert/strict';
import { adminCheckCache, adminEffortHref } from './admin_effort_link.ts';

test('adminEffortHref: opens the effort panel on the report queue', () => {
	assert.equal(
		adminEffortHref('0b6c2b4e-1f0a-4c56-9a51-2d7e3c9f8a10'),
		'/admin/reports?effort=0b6c2b4e-1f0a-4c56-9a51-2d7e3c9f8a10',
	);
});

test('adminCheckCache: one read per user, none without one', async () => {
	let calls = 0;
	const isAdmin = adminCheckCache(async () => {
		calls++;
		return true;
	});
	assert.equal(await isAdmin(null), false);
	assert.equal(calls, 0);
	assert.equal(await isAdmin('u1'), true);
	assert.equal(await isAdmin('u1'), true);
	assert.equal(calls, 1);
	await isAdmin('u2');
	assert.equal(calls, 2);
});

test('adminCheckCache: a failed read hides the link', async () => {
	const isAdmin = adminCheckCache(async () => {
		throw new Error('offline');
	});
	assert.equal(await isAdmin('u1'), false);
});
