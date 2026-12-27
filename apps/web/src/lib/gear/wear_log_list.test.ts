import { test } from 'node:test';
import assert from 'node:assert/strict';

import { withSavedWearLogs } from './wear_log_list';

const row = (id: string, gear_id: string, day: string, time = '10:00:00') => ({
	id,
	gear_id,
	logged_on: day,
	created_at: `${day}T${time}+00:00`,
});
const ids = (rows: { id: string }[]) => rows.map((r) => r.id);

test('a row saved while the read was out is put back into its own pair', () => {
	const read = [row('old', 'a', '2026-12-01')];
	const saved = [row('new', 'a', '2026-12-27')];
	assert.deepEqual(ids(withSavedWearLogs('a', read, saved)), ['new', 'old']);
});

test("another pair's saved row is never let in", () => {
	const read = [row('b1', 'b', '2026-12-01')];
	const saved = [row('a1', 'a', '2026-12-27')];
	assert.deepEqual(ids(withSavedWearLogs('b', read, saved)), ['b1']);
	assert.deepEqual(ids(withSavedWearLogs('b', [], saved)), []);
});

test('a row the read already holds is not doubled', () => {
	const both = row('new', 'a', '2026-12-27');
	assert.deepEqual(ids(withSavedWearLogs('a', [both], [both])), ['new']);
});

test('rows are newest first whatever order the saves landed in', () => {
	const saved = [row('second', 'a', '2026-12-27', '10:00:02'), row('first', 'a', '2026-12-27', '10:00:01')];
	const read = [row('future', 'a', '2026-12-28'), row('old', 'a', '2026-12-01')];
	assert.deepEqual(ids(withSavedWearLogs('a', read, saved.toReversed())), ['future', 'second', 'first', 'old']);
});
