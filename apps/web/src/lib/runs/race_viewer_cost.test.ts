import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { gzipSync } from 'node:zlib';

import {
	LIVE_BOARD_POLL_MS,
	LIVE_BOARD_QUIET_POLL_MS,
	LIVE_BOARD_RUN_POLL_MS,
	RACE_RESULTS_POLL_MS,
	racePollDelay
} from './race_poll';
import { RACE_BOARD_COLS, RACE_TRAIL_COLS } from './race_leaderboard';

// What one answer weighs, so docs/features/clubs.md states measured sizes.
// The rows carry the digits real ones do: a repeated value would gzip away.
let seed = 7;
const rand = () => (seed = (seed * 48271) % 2147483647) / 2147483647;
const uuid = () =>
	'xxxxxxxx-xxxx-4xxx-8xxx-xxxxxxxxxxxx'.replace(/x/g, () => Math.floor(rand() * 16).toString(16));
const EVENT = uuid();
const START = '2026-12-27T14:00:00+00:00';
const at = () => new Date(1798380000000 + rand() * 1e7).toISOString().replace('Z', '482+00:00');

function ping(i: number): Record<string, unknown> {
	return {
		id: 48_210_000 + i,
		event_id: EVENT,
		instance_start: START,
		user_id: uuid(),
		at: at(),
		lat: 37 + rand(),
		lng: -77 - rand(),
		distance_m: rand() * 42_195,
		elapsed_s: Math.floor(rand() * 14_000),
		bpm: 120 + Math.floor(rand() * 60),
		coarse: false,
		since_start_line_s: Math.floor(rand() * 14_000)
	};
}

function result(i: number): Record<string, unknown> {
	const s = 9_000 + i;
	return {
		id: uuid(),
		user_id: uuid(),
		bib: String(i),
		finisher_name: null,
		run_id: null,
		duration_s: s,
		distance_m: 42_195 + rand(),
		rank: i,
		finisher_status: 'finished',
		age_grade_pct: null,
		note: null,
		created_at: at(),
		organiser_approved: true,
		course_id: null,
		gun_time_s: s,
		chip_time_s: s - 4,
		finish_method: 'start_line'
	};
}

const pick = (row: Record<string, unknown>, cols: string) =>
	Object.fromEntries(cols.split(', ').map((c) => [c, row[c]]));
// PostgREST's `db.max_rows`: a longer answer is cut there.
const MAX_ROWS = 1000;
const rows = (n: number, make: (i: number) => Record<string, unknown>) =>
	Array.from({ length: Math.min(n, MAX_ROWS) }, (_, i) => make(i));
const kb = (v: unknown) => {
	const json = JSON.stringify(v);
	const f = (n: number) => (n / 1000).toFixed(n < 10_000 ? 1 : 0);
	return `${f(json.length)} (${f(gzipSync(json).length)})`;
};

const ANSWERS: [string, (n: number) => unknown][] = [
	['Board, every column (before)', (n) => rows(n, ping)],
	['Board', (n) => rows(n, (i) => pick(ping(i), RACE_BOARD_COLS))],
	['Trails, every column (before)', (n) => rows(n * 400, ping)],
	['Trails', (n) => rows(n * 400, (i) => pick(ping(i), RACE_TRAIL_COLS))],
	['Course split', (n) => rows(n, () => ({ user_id: uuid(), course_id: EVENT }))],
	['Results', (n) => rows(n, result)]
];

test('clubs.md states what one answer weighs', () => {
	const doc = readFileSync(resolve('../../docs/features/clubs.md'), 'utf-8');
	const missing = ANSWERS.map(([name, make]) => {
		seed = 7;
		return `| ${name} | ${[20, 200, 2000].map((n) => kb(make(n))).join(' | ')} |`;
	}).filter((line) => !doc.includes(line));
	assert.deepEqual(missing, [], 'put these rows in § What a race viewer costs');
});

// How often the live page asks, from the constants: mean jitter, no failures,
// answers that take no time.
test('clubs.md states how often a live viewer asks', () => {
	const doc = readFileSync(resolve('../../docs/features/clubs.md'), 'utf-8');
	const fields = [20, 200, 2000];
	// A full page is followed by one more ask.
	const pages = (n: number) => Math.floor(n / MAX_ROWS) + 1;
	const wait = (baseMs: number) => racePollDelay(baseMs, LIVE_BOARD_POLL_MS, 0, 0.5);
	const board = (baseMs: number, digits: number) =>
		fields.map((n) => ((60_000 / wait(baseMs)) * pages(n)).toFixed(digits)).join(' / ');
	// Results are asked for on the race poll's beat, once they are old enough.
	const beat = wait(LIVE_BOARD_POLL_MS);
	const resultsMs = Math.ceil(RACE_RESULTS_POLL_MS / beat) * beat;
	const asks = (everyMs: number) =>
		fields.map((n) => ((60_000 / everyMs) * (pages(n) + Math.ceil(n / 100))).toFixed(1)).join(' / ');
	const missing = [
		`| Live page: board (\`latest_race_pings\`) | ${board(LIVE_BOARD_RUN_POLL_MS, 0)} |`,
		`| Live page: the same board with no ping for 90 s | ${board(LIVE_BOARD_QUIET_POLL_MS, 1)} |`,
		`| Live page: results behind realtime | ${asks(resultsMs)} |`,
		`| Live page: results while the channel is down | ${asks(beat)} |`
	].filter((line) => !doc.includes(line));
	assert.deepEqual(missing, [], 'put these rows in § What a race viewer costs');
});

test('the columns the board does not draw are not sent', () => {
	for (const col of ['bpm', 'event_id', 'instance_start']) {
		assert.ok(!RACE_BOARD_COLS.split(', ').includes(col), col);
		assert.ok(!RACE_TRAIL_COLS.split(', ').includes(col), col);
	}
});
