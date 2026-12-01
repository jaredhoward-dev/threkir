import { test } from 'node:test';
import assert from 'node:assert/strict';
import { boardEntriesFromRows, type GlobalSegmentBoardRow } from './board_rows.ts';

const row = (over: Partial<GlobalSegmentBoardRow>): GlobalSegmentBoardRow => ({
	effort_id: 'e1',
	user_id: 'u1',
	run_id: 'r1',
	time_seconds: 300,
	started_at: '2026-10-15T14:00:00Z',
	display_name: 'Runner',
	avatar_url: null,
	gender: null,
	age: null,
	...over,
});

test('boardEntriesFromRows: carries the server verified flag onto the entry', () => {
	const entries = boardEntriesFromRows(
		[row({ effort_id: 'a', verified: true }), row({ effort_id: 'b', user_id: 'u2', time_seconds: 310, verified: false })],
		'seg',
	);
	assert.deepEqual(
		entries.map((e) => [e.effort.id, e.verified]),
		[
			['a', true],
			['b', false],
		],
	);
});

test('boardEntriesFromRows: a null or missing flag reads as not verified', () => {
	const entries = boardEntriesFromRows(
		[row({ effort_id: 'a', verified: null }), row({ effort_id: 'b', user_id: 'u2', time_seconds: 310 })],
		'seg',
	);
	assert.deepEqual(
		entries.map((e) => e.verified),
		[false, false],
	);
});

test('boardEntriesFromRows: verified does not change the ranking', () => {
	const entries = boardEntriesFromRows(
		[
			row({ effort_id: 'fast', time_seconds: 290, verified: false }),
			row({ effort_id: 'slow', user_id: 'u2', time_seconds: 300, verified: true }),
		],
		'seg',
	);
	assert.deepEqual(
		entries.map((e) => [e.effort.id, e.rank, e.effort.global_segment_id]),
		[
			['fast', 1, 'seg'],
			['slow', 2, 'seg'],
		],
	);
});
