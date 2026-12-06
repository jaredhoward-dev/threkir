import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, resolve } from 'node:path';
import {
	markReadOptimistic,
	markRowsRead,
	unmarkRows,
	type ReadableNotification,
} from './notification_read';

// Issue #1374 FS-14: mark-read was optimistic with no rollback, so a row (and
// the bell badge) showed read and came back unread on the next load.

const row = (id: string, read_at: string | null = null): ReadableNotification => ({
	row: { id, read_at },
});

function badge(start: number) {
	return {
		count: start,
		decrement(by = 1) {
			this.count = Math.max(0, this.count - by);
		},
		increment(by = 1) {
			this.count += by;
		},
	};
}

test('markRowsRead marks only unread rows among the ids', () => {
	const { items, marked } = markRowsRead([row('a'), row('b', 'earlier'), row('c')], ['a', 'b'], 'now');
	assert.deepEqual(marked, ['a']);
	assert.deepEqual(
		items.map((x) => x.row.read_at),
		['now', 'earlier', null],
	);
});

test('unmarkRows leaves a row a later write re-stamped', () => {
	const items = unmarkRows([row('a', 'now'), row('b', 'later')], ['a', 'b'], 'now');
	assert.deepEqual(
		items.map((x) => x.row.read_at),
		[null, 'later'],
	);
});

test('a refused write restores the row and the badge', async () => {
	let list = [row('a'), row('b')];
	const b = badge(2);
	await markReadOptimistic({
		ids: ['a'],
		get: () => list,
		set: (next) => (list = next),
		badge: b,
		write: async () => {
			throw new Error('offline');
		},
		now: 'now',
	});
	assert.equal(list[0].row.read_at, null);
	assert.equal(b.count, 2);
});

test('a landed write keeps the row read and the badge down', async () => {
	let list = [row('a'), row('b')];
	const b = badge(2);
	await markReadOptimistic({
		ids: ['a', 'b'],
		get: () => list,
		set: (next) => (list = next),
		badge: b,
		write: async (id) => {
			if (id === 'b') throw new Error('refused');
		},
		now: 'now',
	});
	assert.deepEqual(
		list.map((x) => x.row.read_at),
		['now', null],
	);
	assert.equal(b.count, 1);
});

const here = dirname(fileURLToPath(import.meta.url));
for (const name of ['NotificationBell', 'NotificationsList']) {
	const src = readFileSync(resolve(here, `../components/${name}.svelte`), 'utf8');
	test(`${name} marks read through markReadOptimistic, never a bare best-effort write`, () => {
		assert.match(src, /markReadOptimistic\(/);
		assert.doesNotMatch(src, /markNotificationRead\([^)]*\)\.catch\(/);
	});
	test(`${name} mark-all cannot fire twice while one is in flight`, () => {
		const handler = src.slice(src.indexOf('async function handleMarkAll'));
		assert.match(handler.slice(0, 200), /if \(markingAll\) return;/);
		assert.match(src, /onclick=\{handleMarkAll\}[^>]*disabled=\{markingAll\}|disabled=\{markingAll\}[^>]*onclick=\{handleMarkAll\}/s);
	});
}
