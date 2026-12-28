import assert from 'node:assert/strict';
import { test } from 'node:test';

import { compareLeaderboard, compareResults, type LeaderboardSortable } from './race_leaderboard';

function sorted(rows: LeaderboardSortable[]): string[] {
	return [...rows].sort(compareLeaderboard).map((r) => r.user_id);
}

test('furthest distance ranks first', () => {
	const rows: LeaderboardSortable[] = [
		{ user_id: 'a', distance_m: 1000, elapsed_s: 300 },
		{ user_id: 'b', distance_m: 5000, elapsed_s: 300 },
		{ user_id: 'c', distance_m: 3000, elapsed_s: 300 }
	];
	assert.deepEqual(sorted(rows), ['b', 'c', 'a']);
});

test('tie on distance breaks by lower elapsed (faster runner first)', () => {
	const rows: LeaderboardSortable[] = [
		{ user_id: 'slow', distance_m: 5000, elapsed_s: 1800 },
		{ user_id: 'fast', distance_m: 5000, elapsed_s: 1200 }
	];
	assert.deepEqual(sorted(rows), ['fast', 'slow']);
});

test('tie on distance and elapsed breaks by user_id for a total, stable order', () => {
	const rows: LeaderboardSortable[] = [
		{ user_id: 'zebra', distance_m: 5000, elapsed_s: 1200 },
		{ user_id: 'alpha', distance_m: 5000, elapsed_s: 1200 }
	];
	assert.deepEqual(sorted(rows), ['alpha', 'zebra']);
	// Re-sorting the reverse input yields the identical order — no jitter.
	assert.deepEqual(sorted([...rows].reverse()), ['alpha', 'zebra']);
});

test('null distance sorts to the back (treated as 0)', () => {
	const rows: LeaderboardSortable[] = [
		{ user_id: 'nodist', distance_m: null, elapsed_s: 300 },
		{ user_id: 'has', distance_m: 100, elapsed_s: 300 }
	];
	assert.deepEqual(sorted(rows), ['has', 'nodist']);
});

test('null elapsed sorts after a present elapsed at the same distance', () => {
	const rows: LeaderboardSortable[] = [
		{ user_id: 'noelapsed', distance_m: 5000, elapsed_s: null },
		{ user_id: 'timed', distance_m: 5000, elapsed_s: 1200 }
	];
	assert.deepEqual(sorted(rows), ['timed', 'noelapsed']);
});

test('comparator is deterministic regardless of input order', () => {
	const rows: LeaderboardSortable[] = [
		{ user_id: 'a', distance_m: 3000, elapsed_s: 900 },
		{ user_id: 'b', distance_m: 3000, elapsed_s: 900 },
		{ user_id: 'c', distance_m: 4000, elapsed_s: 900 }
	];
	const first = sorted(rows);
	const second = sorted([rows[2], rows[0], rows[1]]);
	assert.deepEqual(first, second);
	assert.deepEqual(first, ['c', 'a', 'b']);
});

test('two odometer-less runners still fall back to the user_id discriminator', () => {
	// The exact shape postRacePing writes when a watch pushes raw GPS with no
	// odometer. Both elapsed times defaulted to Infinity and their difference was
	// NaN, so the board reordered these runners on every refresh.
	const rows: LeaderboardSortable[] = [
		{ user_id: 'aaa', distance_m: 5000, elapsed_s: null },
		{ user_id: 'bbb', distance_m: 5000, elapsed_s: null },
		{ user_id: 'ccc', distance_m: 5000, elapsed_s: null },
		{ user_id: 'ddd', distance_m: 5000, elapsed_s: null }
	];
	assert.equal(compareLeaderboard(rows[3], rows[0]), 1);
	assert.deepEqual(sorted(rows), ['aaa', 'bbb', 'ccc', 'ddd']);
	assert.deepEqual(sorted([...rows].reverse()), ['aaa', 'bbb', 'ccc', 'ddd']);
});

test('results sort by rank, the unranked last by filing time, and id settles a tie', () => {
	const row = (id: string, rank: number | null, created_at: string) => ({ id, rank, created_at });
	const rows = [
		row('dnf-late', null, '2026-07-04T12:00:00.123457+00:00'),
		row('third', 3, '2026-07-04T10:00:00+00:00'),
		row('dnf-early', null, '2026-07-04T12:00:00.123456+00:00'),
		row('tie-b', 1, '2026-07-04T11:00:00+00:00'),
		row('tie-a', 1, '2026-07-04T11:00:00+00:00'),
		row('tie-first-filed', 1, '2026-07-04T10:59:59+00:00')
	];
	const want = ['tie-first-filed', 'tie-a', 'tie-b', 'third', 'dnf-early', 'dnf-late'];
	assert.deepEqual([...rows].sort(compareResults).map((r) => r.id), want);
	assert.deepEqual([...rows].reverse().sort(compareResults).map((r) => r.id), want);
});
