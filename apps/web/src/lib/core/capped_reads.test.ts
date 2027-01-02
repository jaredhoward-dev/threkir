// The reads a total, a load or a streak is computed from, run for real against
// a PostgREST that caps every response at 1,000 rows. Invocation:
//   npx tsx --test src/lib/core/capped_reads.test.ts
//
// PostgREST cuts a response at `db.max-rows` with a 200 and no flag, so a read
// that asks once and trusts the answer computes its figures on a shorter list
// and says nothing. The functions, supabase-js and the keyset walk below are
// the shipped ones; only the HTTP boundary is a stand-in. `data.ts` imports
// the browser client, `$app` and rune stores, which node cannot load, so those
// modules are replaced as they are resolved.

import { readFileSync } from 'node:fs';
import { registerHooks } from 'node:module';
import { resolve } from 'node:path';
import { afterEach, test } from 'node:test';
import { strict as assert } from 'node:assert';
import { createClient } from '@supabase/supabase-js';

import { POSTGREST_MAX_ROWS } from './keyset_page.ts';
import { bucketWeeklyMileage } from './weekly_mileage.ts';
import { newestTrackPaths } from '../routes/run_heatmap.ts';
import { computeRunStreaks } from '../runs/streaks.ts';
import { exerciseProgress } from '../gym/exercise_history.ts';
import { workoutPrs } from '../gym/gym_prs.ts';
import { liftsFromSetHistory } from '../gym/lift_load.ts';
import { RACE_BOARD_COLS, RACE_TRAIL_COLS } from '../runs/race_leaderboard.ts';

type Row = Record<string, unknown> & { id: string };

const tables: Record<string, Row[]> = {};
let requests: URL[] = [];
/// The 0-based request to answer with a 500, or null for none.
let failAt: number | null = null;
/// The table or function whose every read is answered with a 500.
let failTable: string | null = null;
/// What `race_board_changes` answers; null for a database without it.
let boardChanges: unknown = null;
/// Runs once the 0-based request has been answered: a change between two pages.
let afterRequest: ((at: number) => void) | null = null;

afterEach(() => {
	for (const name of Object.keys(tables)) delete tables[name];
	requests = [];
	failAt = null;
	failTable = null;
	boardChanges = null;
	afterRequest = null;
});

/// `gym_workouts.started_at` reads through the embedded row, as PostgREST does.
function valueAt(row: Row, path: string): unknown {
	return path.split('.').reduce<unknown>((v, k) => (v as Record<string, unknown>)?.[k], row);
}

/// Timestamps compare as instants, everything else as text.
function compare(a: unknown, b: unknown): number {
	const [x, y] = [String(a), String(b)];
	const [dx, dy] = [Date.parse(x), Date.parse(y)];
	if (/^\d{4}-\d\d-\d\dT/.test(x) && !Number.isNaN(dx) && !Number.isNaN(dy)) return dx - dy;
	return x < y ? -1 : x > y ? 1 : 0;
}

function passes(row: Row, column: string, op: string, value: string): boolean {
	const v = valueAt(row, column);
	switch (op) {
		case 'eq':
			return String(v) === value;
		case 'gte':
			return compare(v, value) >= 0;
		case 'gt':
			return compare(v, value) > 0;
		case 'lt':
			return compare(v, value) < 0;
		case 'in':
			return value.slice(1, -1).split(',').includes(String(v));
		case 'not':
			assert.equal(value, 'is.null', `the fake does not speak not.${value}`);
			return v !== null;
		default:
			throw new Error(`the fake does not speak ${op}`);
	}
}

/// The terms of a filter tree's body, split on its top-level commas; values
/// are double-quoted, so a comma or a bracket inside one is not a delimiter.
function terms(body: string): string[] {
	const out: string[] = [];
	let [from, depth, quoted] = [0, 0, false];
	for (let i = 0; i < body.length; i++) {
		const c = body[i];
		if (c === '"') quoted = !quoted;
		else if (quoted) continue;
		else if (c === '(') depth++;
		else if (c === ')') depth--;
		else if (c === ',' && depth === 0) {
			out.push(body.slice(from, i));
			from = i + 1;
		}
	}
	return [...out, body.slice(from)];
}

/// One term of the `or=` tree `keysetAfter` writes.
function passesTerm(row: Row, term: string): boolean {
	const group = /^(and|or)\((.*)\)$/.exec(term);
	if (group) {
		const parts = terms(group[2]);
		return group[1] === 'and' ? parts.every((t) => passesTerm(row, t)) : parts.some((t) => passesTerm(row, t));
	}
	const m = /^([a-z_]+)\.(eq|gt|lt|is)\."?([^"]*)"?$/.exec(term);
	assert.ok(m, `unexpected keyset term: ${term}`);
	return m[2] === 'is' ? valueAt(row, m[1]) === null : passes(row, m[1], m[2], m[3]);
}

function answer(url: URL): Response {
	const at = requests.push(url) - 1;
	if (at === failAt || (failTable !== null && url.pathname.endsWith(`/${failTable}`))) {
		return Response.json({ message: 'canceling statement due to statement timeout', code: '57014' }, { status: 500 });
	}
	const table = url.pathname.split('/').pop() ?? '';
	if (table === 'race_board_changes') {
		return boardChanges === null
			? Response.json({ message: 'no such function', code: 'PGRST202' }, { status: 404 })
			: Response.json(boardChanges);
	}
	let rows = [...(tables[table] ?? [])];
	if (table === 'latest_race_pings') {
		// The function's own page, by user id (20280718100000).
		const after = url.searchParams.get('p_after') ?? '';
		rows = rows
			.filter((r) => String(r.user_id) > after)
			.sort((a, b) => compare(a.user_id, b.user_id))
			.slice(0, Math.min(Number(url.searchParams.get('p_limit') ?? 1000), 1000));
	}
	const order = url.searchParams.get('order')?.split(',') ?? [];
	for (const [key, raw] of url.searchParams) {
		if (['select', 'order', 'limit'].includes(key) || key.startsWith('p_')) continue;
		if (key === 'or') {
			rows = rows.filter((r) => passesTerm(r, `or${raw}`));
			continue;
		}
		const dot = raw.indexOf('.');
		rows = rows.filter((r) => passes(r, key, raw.slice(0, dot), raw.slice(dot + 1)));
	}
	rows.sort((a, b) => {
		for (const term of order) {
			const [column, direction] = term.split('.');
			const c = compare(a[column], b[column]);
			if (c !== 0) return direction === 'desc' ? -c : c;
		}
		return 0;
	});
	const limit = Number(url.searchParams.get('limit') ?? Infinity);
	const response = Response.json(rows.slice(0, Math.min(limit, POSTGREST_MAX_ROWS)), {
		headers: { 'content-range': `*/${rows.length}` },
	});
	afterRequest?.(at);
	return response;
}

const globals = globalThis as unknown as { __cappedReads: unknown };
globals.__cappedReads = createClient('http://postgrest.test', 'anon-key', {
	auth: { persistSession: false, autoRefreshToken: false },
	global: {
		fetch: async (input) => answer(new URL(input instanceof Request ? input.url : String(input))),
	},
});

registerHooks({
	resolve(specifier, context, next) {
		const stubbed =
			specifier.startsWith('$app/') || /(^|\/)supabase(\.ts)?$/.test(specifier) || /\.svelte(\.ts)?$/.test(specifier);
		return stubbed ? { url: 'stub:capped-reads', format: 'module', shortCircuit: true } : next(specifier, context);
	},
	load(url, context, next) {
		if (url !== 'stub:capped-reads') return next(url, context);
		return {
			format: 'module',
			shortCircuit: true,
			source: `
				export const supabase = globalThis.__cappedReads;
				export const auth = { user: { id: 'user-1' } };
				export const browser = false;
				export const m = (key) => key;
			`,
		};
	},
});

const data = await import('./data.ts');

const DAY_MS = 86_400_000;
const pad = (n: number) => String(n).padStart(5, '0');

/// `count` runs of 5 km, `perDay` to a day, newest first from today, at UTC
/// noon in Postgres' own spelling. Runs of a day share one `started_at`, so
/// ties land on the page boundary.
function runs(count: number, perDay: number): Row[] {
	const noon = Math.floor(Date.now() / DAY_MS) * DAY_MS - DAY_MS / 2;
	return Array.from({ length: count }, (_, i) => ({
		id: `run-${pad(i)}`,
		user_id: 'user-1',
		started_at: new Date(noon - Math.floor(i / perDay) * DAY_MS).toISOString().replace('.000Z', '+00:00'),
		distance_m: 5000,
		duration_s: 1500,
		source: 'app',
		activity_type: 'run',
		is_dnf: false,
		elevation_gain_m: null,
		metadata: null,
		fastest_5k_s: null,
	}));
}

const unique = (rows: readonly { id: string }[]) => new Set(rows.map((r) => r.id)).size;

test('fetchRunsForDashboard: every run in the window arrives past the cap, once', async () => {
	tables.runs = runs(2100, 3);
	const { runs: read, error } = await data.fetchRunsForDashboard();
	assert.equal(error, null);
	assert.equal(read.length, 2100);
	assert.equal(unique(read), 2100);
	assert.equal(requests.length, 3);

	// What the cards make of it on the day of the newest run: 700 days in a
	// row, and every metre. The clock's own day may have no run yet, and on a
	// Monday that left the current week empty.
	const now = new Date(String(tables.runs[0].started_at));
	assert.equal(computeRunStreaks(read.map((r) => new Date(r.started_at)), now).best, 700);
	assert.equal(read.reduce((m, r) => m + r.distance_m, 0), 2100 * 5000);
	assert.ok(bucketWeeklyMileage(read, 12, 'en', 'monday', now).every((w) => w.distance_m > 0));
});

test('fetchRunsForDashboard: an ordinary history is still one request, windowed and narrowed', async () => {
	tables.runs = [...runs(400, 1), { ...runs(1, 1)[0], id: 'old', started_at: '2015-01-01T12:00:00+00:00' }];
	const { runs: read, error } = await data.fetchRunsForDashboard();
	assert.equal(error, null);
	assert.equal(read.length, 400);
	assert.equal(read[0].id, 'run-00000', 'newest first: the recent list and the ran-today lookup take the head');
	assert.equal(requests.length, 1);
	assert.equal(requests[0].searchParams.get('user_id'), 'eq.user-1');
	assert.equal(requests[0].searchParams.get('select'), data.DASHBOARD_RUN_COLUMNS.join(','));
});

test('fetchRunsForDashboard: a later page that fails is an error, not a shorter history', async () => {
	tables.runs = runs(2100, 3);
	failAt = 1;
	const { runs: read, error } = await data.fetchRunsForDashboard();
	assert.ok(error);
	assert.deepEqual(read, []);
});

function gymSets(count: number, perWorkout: number): Row[] {
	return Array.from({ length: count }, (_, i) => {
		const workout = Math.floor(i / perWorkout);
		return {
			// Ids in no relation to age, as uuids are.
			id: `set-${pad((i * 7919) % count)}`,
			workout_id: `w-${pad(workout)}`,
			exercise_name: 'Squat',
			reps: 5,
			weight_kg: 100,
			rpe: 8,
			duration_s: null,
			set_type: 'working',
			gym_workouts: {
				started_at: new Date(Date.now() - (workout + 1) * DAY_MS).toISOString(),
				user_id: 'user-1',
			},
		};
	});
}

test('fetchGymSetHistoryWithError: a busy half-year of sets reaches the load curve whole', async () => {
	tables.gym_sets = gymSets(2520, 21);
	const { sets, error } = await data.fetchGymSetHistoryWithError({ sinceDays: 180 });
	assert.equal(error, null);
	assert.equal(sets.length, 2520);
	const lifts = liftsFromSetHistory(sets);
	assert.equal(lifts.length, 120);
	assert.ok(lifts.every((l) => l.sets.length === 21), 'a cut read leaves sessions part-counted');
	assert.equal(requests.length, 3);
});

test('fetchGymSetHistoryWithError: one request when it fits, and a failed page is an error', async () => {
	tables.gym_sets = gymSets(300, 20);
	assert.equal((await data.fetchGymSetHistoryWithError({ sinceDays: 180 })).sets.length, 300);
	assert.equal(requests.length, 1);

	tables.gym_sets = gymSets(2520, 21);
	requests = [];
	failAt = 2;
	const cut = await data.fetchGymSetHistoryWithError({ sinceDays: 180 });
	assert.ok(cut.error);
	assert.deepEqual(cut.sets, []);
});

/// What `gym_exercise_sets` returns for one lift: `count` sets of 60 kg, with
/// ids in no relation to age, as uuids are.
function exerciseSets(count: number): Row[] {
	return Array.from({ length: count }, (_, i) => ({
		id: `row-${pad(i)}`,
		set_id: `set-${pad(i)}`,
		normalised_name: 'squat',
		workout_id: `w-${pad(i % 125)}`,
		started_at: new Date(Date.UTC(2020, 0, 1) + (i % 125) * 7 * DAY_MS).toISOString(),
		exercise_name: 'Squat',
		reps: 5,
		weight_kg: 60,
		rpe: null,
		duration_s: null,
		set_type: 'working',
	}));
}

test('fetchExerciseSetHistoryBatch: a record past the first thousand sets is read, and judged against', async () => {
	tables.gym_exercise_sets = exerciseSets(2500);
	tables.gym_exercise_sets[2400].weight_kg = 140;
	const { sets, error } = await data.fetchExerciseSetHistoryBatch(['Squat']);
	assert.equal(error, null);
	assert.equal(sets.length, 2500);
	assert.equal(requests.length, 3);
	assert.ok(requests.every((u) => u.searchParams.get('order')?.startsWith('set_id.asc')));

	// The chip on a new session: 100 kg is not the heaviest once the 140 is in hand.
	const today = [{ exercise_name: 'Squat', reps: 5, weight_kg: 100 }];
	assert.deepEqual(workoutPrs(sets, today), []);
	assert.notDeepEqual(workoutPrs(sets.slice(0, 1000), today), [], 'the cut read crowned it');
	const best = exerciseProgress(sets, 'Squat');
	assert.equal(best?.sessions.length, 125);
	assert.ok(best?.sessions.some((s) => s.topWeightKg === 140));
});

test('fetchExerciseSetHistoryBatch: one request when it fits, none for no name, and a failed page is an error', async () => {
	tables.gym_exercise_sets = exerciseSets(300);
	assert.equal((await data.fetchExerciseSetHistoryBatch(['Squat'])).sets.length, 300);
	assert.equal(requests.length, 1);
	requests = [];
	assert.deepEqual(await data.fetchExerciseSetHistoryBatch([' ']), { sets: [], error: null });
	assert.equal(requests.length, 0);

	tables.gym_exercise_sets = exerciseSets(2500);
	failAt = 1;
	const cut = await data.fetchExerciseSetHistoryBatch(['Squat']);
	assert.ok(cut.error);
	assert.deepEqual(cut.sets, []);
});

test('fetchRecapExtras: a count that could not be read is null, and the other one stands', async () => {
	failAt = 0;
	const extras = await data.fetchRecapExtras(2026);
	assert.deepEqual(extras, { photoCount: null, personalRecordCount: 0 });
});

test("fetchMonthRecapExtras: the month's own photos and records, on either side of local midnight", async () => {
	const at = (...d: [number, number, number, number]) => new Date(...d).toISOString();
	const photo = (id: string, started_at: string) => ({ id, owner_id: 'user-1', runs: { started_at } });
	const record = (id: string, best_time_s: number, achieved_at: string) => ({
		id, user_id: 'user-1', distance: '5k', best_time_s, achieved_at,
	});
	tables.run_photos = [
		photo('feb', at(2026, 1, 28, 23)),
		photo('first', at(2026, 2, 1, 0)),
		photo('last', at(2026, 2, 31, 23)),
		photo('apr', at(2026, 3, 1, 0)),
	];
	tables.personal_records = [record('standing', 1300, at(2026, 5, 6, 8))];
	tables.personal_record_improvements = [record('beaten', 1400, at(2026, 2, 7, 8)), record('standing', 1300, at(2026, 5, 6, 8))];
	assert.deepEqual(await data.fetchMonthRecapExtras(2026, 3), { photoCount: 2, personalRecordCount: 1 });
	assert.deepEqual(await data.fetchMonthRecapExtras(2026, 5), { photoCount: 0, personalRecordCount: 0 });

	for (const table of ['personal_records', 'personal_record_improvements']) {
		requests = [];
		failAt = null;
		await data.fetchMonthRecapExtras(2026, 3);
		failAt = requests.findIndex((u) => u.pathname.endsWith(`/${table}`));
		requests = [];
		assert.deepEqual(await data.fetchMonthRecapExtras(2026, 3), { photoCount: 2, personalRecordCount: null }, table);
	}
});

test('fetchPersonalRecords: each record says what its run was, and null when that run is gone', async () => {
	const record = (id: string, distance: string, runs: { activity_type: string } | null) => ({
		id, user_id: 'user-1', distance, best_time_s: 1500, achieved_at: '2026-06-06T08:00:00Z', runs,
	});
	tables.personal_records = [
		record('gone', 'marathon', null),
		record('walked', '10k', { activity_type: 'walk' }),
		record('ran', '5k', { activity_type: 'run' }),
	];
	const records = await data.fetchPersonalRecords();
	assert.deepEqual(records.map((r) => [r.key, r.activityType]), [['5k', 'run'], ['10k', 'walk'], ['marathon', null]]);
	assert.match(requests[0].searchParams.get('select') ?? '', /\bruns\(activity_type\)/);
});

test('fetchFoodLogWithError: a window past the cap is read whole, oldest first', async () => {
	const start = Date.UTC(2026, 5, 1);
	tables.food_log = Array.from({ length: 1400 }, (_, i) => ({
		id: `food-${pad(i)}`,
		user_id: 'user-1',
		started_at: new Date(start + Math.floor(i / 4) * 1_200_000).toISOString(),
		calories: 100,
	}));
	const from = new Date(start).toISOString();
	const to = new Date(start + 7 * DAY_MS).toISOString();
	const { entries, error } = await data.fetchFoodLogWithError(from, to);
	assert.equal(error, null);
	assert.equal(entries.length, 1400);
	assert.equal(unique(entries), 1400);
	assert.equal(entries[0].id, 'food-00000');

	requests = [];
	failAt = 1;
	const cut = await data.fetchFoodLogWithError(from, to);
	assert.ok(cut.error);
	assert.deepEqual(cut.entries, []);
});

test('fetchRunsForRecap: a history that ends short fails the recap, not its totals', async () => {
	tables.runs = runs(2100, 3);
	const year = new Date().getUTCFullYear();
	assert.equal((await data.fetchRunsForRecap(year)).length, 2100);
	requests = [];
	failAt = 3;
	await assert.rejects(data.fetchRunsForRecap(year));
});

/// A long mixed history, newest first, days sharing a start. In turn: a
/// recorded run, a Strava sync (every other one throttled out of its stream),
/// a Garmin sync, a watch run, a Health import and a parkrun result without
/// GPS, and a CSV import, which is stored as `app` and carries no track.
function mixedHistory(count: number): Row[] {
	const kinds = [
		{ source: 'app', tracked: () => true },
		{ source: 'strava', tracked: (i: number) => i % 2 === 0 },
		{ source: 'garmin', tracked: () => true },
		{ source: 'watch', tracked: () => true },
		{ source: 'healthkit', tracked: () => false },
		{ source: 'parkrun', tracked: () => false },
		{ source: 'app', tracked: () => false },
	];
	return runs(count, 3).map((r, i) => {
		const kind = kinds[i % kinds.length];
		return { ...r, source: kind.source, track_url: kind.tracked(i) ? `user-1/${r.id}.json.gz` : null };
	});
}

test('fetchRunsWithTrack: one request for the track path alone, filtered and cut by the server', async () => {
	tables.runs = mixedHistory(2600);
	const read = await data.fetchRunsWithTrack(250);
	assert.equal(read.length, 250);
	assert.equal(requests.length, 1);
	const asked = requests[0].searchParams;
	assert.equal(asked.get('select'), 'track_url', 'a wider list ships every column of every run again');
	assert.equal(asked.get('user_id'), 'eq.user-1');
	assert.equal(asked.get('track_url'), 'not.is.null');
	assert.equal(asked.get('order'), 'started_at.desc.nullsfirst,id.desc.nullsfirst');
	assert.equal(asked.get('limit'), '250');
});

test('fetchRunsWithTrack: the same tracks, in the same order, as choosing from the whole history', async () => {
	tables.runs = [
		...mixedHistory(2600),
		{ ...runs(1, 1)[0], id: 'someone-else', user_id: 'user-2', track_url: 'user-2/someone-else.json.gz' },
	];
	const whole = await data.fetchRuns({ throwOnError: true });
	assert.equal(whole.length, 2600);
	const before = newestTrackPaths(whole, 250);
	requests = [];

	const after = newestTrackPaths(await data.fetchRunsWithTrack(250), 250);
	assert.equal(after.length, 250);
	assert.deepEqual(after, before);
	assert.equal(requests.length, 1);

	const sourceOf = new Map(tables.runs.map((r) => [r.track_url, r.source]));
	assert.deepEqual(
		[...new Set(after.map((p) => sourceOf.get(p)))].sort(),
		['app', 'garmin', 'strava', 'watch'],
		'an import with a track is drawn like a recorded run',
	);

	// Fewer tracks than the limit: all of them, and no run without one.
	tables.runs = mixedHistory(70);
	const few = await data.fetchRunsWithTrack(250);
	assert.deepEqual(newestTrackPaths(few, 250), newestTrackPaths(await data.fetchRuns({ throwOnError: true }), 250));
	assert.ok(few.length > 0 && few.length < 70);
});

test('fetchRunsWithTrack: a failed read throws, and a limit past one response is refused', async () => {
	tables.runs = mixedHistory(40);
	failAt = 0;
	await assert.rejects(data.fetchRunsWithTrack(250));
	requests = [];
	await assert.rejects(data.fetchRunsWithTrack(POSTGREST_MAX_ROWS + 1), RangeError);
	assert.equal(requests.length, 0);
});

test('the personal heat chooses its tracks through the narrow read', () => {
	const loader = readFileSync(resolve(import.meta.dirname, '..', 'explore', 'personal_heat.ts'), 'utf-8');
	assert.match(loader, /newestTrackPaths\(await fetchRunsWithTrack\(MAX_TRACKS\), MAX_TRACKS\)/);
	assert.doesNotMatch(loader, /\bfetchRuns\(/, 'the whole-history read ships every column of every run');
});

test('a page that totals, ranks or counts a run history is told when the read fails', () => {
	const src = resolve(import.meta.dirname, '..', '..');
	const readers = {
		'routes/runs/[id]/+page.svelte': 1,
		'routes/races/[id]/+page.svelte': 1,
		'routes/settings/gear/+page.svelte': 1,
		'lib/components/PlanEditor.svelte': 2,
	};
	for (const [file, reads] of Object.entries(readers)) {
		const calls = [...readFileSync(resolve(src, file), 'utf-8').matchAll(/fetchRuns\(\{([\s\S]*?)\n\t*\}\)/g)];
		assert.equal(calls.length, reads, `${file}: re-anchor this test`);
		for (const [, args] of calls) assert.match(args!, /throwOnError:\s*true/, file);
	}
});

test('fetchOccurrenceRefunds: a refund owed past the cap is still shown, and a failed page is an error', async () => {
	const at = '2027-03-01T10:00:00+00:00';
	const order = (i: number, status: string): Row => ({
		id: `order-${pad(i)}`,
		event_id: 'event-1',
		instance_start: at,
		status,
		refund_owed_at: status === 'paid' ? at : null,
		refund_initiated_at: null,
	});
	tables.event_orders = [...Array.from({ length: 1500 }, (_, i) => order(i, 'refunded')), order(1500, 'paid')];
	const [shown] = await data.fetchOccurrenceRefunds('event-1', [at]);
	assert.deepEqual([shown.state.done, shown.state.owed], [1500, 1]);
	assert.equal(requests.length, 3);
	tables.event_refund_marks = [{ id: 'm', instance_start: at, settled_order_ids: [`order-${pad(1500)}`], erased_dropped: 0, erased_owed: 0, second_owed: 0, other_returned: 0 }];
	const [settled] = await data.fetchOccurrenceRefunds('event-1', [at]);
	assert.deepEqual([settled.state.settled, settled.state.owed], [1, 0]);
	// The second page of orders, then what was settled by hand.
	for (const page of [1, 2]) {
		failAt = requests.length + page;
		await assert.rejects(data.fetchOccurrenceRefunds('event-1', [at]));
	}
});

test('a saved meal, recipe, workout or segment throws when any of its reads fails, and is null when it is not there (§ 3451)', async () => {
	const id = 'c1111111-0000-0000-0000-000000000009';
	const cases = [
		[data.fetchMealTemplateDetail, 'meal_templates', 2],
		[data.fetchRecipeDetail, 'recipes', 2],
		[data.fetchGymWorkoutWithSets, 'gym_workouts', 2],
		[data.fetchGlobalSegment, 'global_segments', 1],
	] as const;
	for (const [read, table, reads] of cases) {
		assert.equal(await read(id), null, table);
		tables[table] = [{ id, is_active: true }];
		for (failAt = 0; failAt < reads; failAt++) {
			requests = [];
			await assert.rejects(read(id), Error, `${table}, request ${failAt}`);
		}
		failAt = null;
		assert.ok(await read(id), table);
	}
});

const RACE = { event_id: 'race-1', instance_start: '2026-07-04T10:00:00+00:00' };
/// Ids in no relation to `i`, as uuids are. 7919 is prime.
const shuffled = (i: number, count: number) => pad((i * 7919) % count);

function racePings(count: number): Row[] {
	return Array.from({ length: count }, (_, i) => ({
		id: `ping-${pad(i)}`,
		user_id: `runner-${shuffled(i, count)}`,
		at: '2026-07-04T12:00:00+00:00',
		lat: 51.5,
		lng: -0.1,
		// The leader first, so the runners with the lowest ids are not the leaders.
		distance_m: 42_000 - i,
		elapsed_s: 7200,
		coarse: false,
		since_start_line_s: null,
	}));
}

test('fetchLatestRacePings: a field past the cap is on the board whole, the leader first', async () => {
	tables.latest_race_pings = racePings(2500);
	const board = await data.fetchLatestRacePings(RACE.event_id, RACE.instance_start);
	assert.equal(board.length, 2500);
	assert.equal(new Set(board.map((p) => p.user_id)).size, 2500);
	assert.equal(board[0].distance_m, 42_000);
	assert.equal(board.at(-1)?.distance_m, 42_000 - 2499);
	assert.deepEqual(
		requests.map((u) => u.searchParams.get('p_after')),
		[null, 'runner-00999', 'runner-01999'],
		'each page starts inside the function, after the last runner received',
	);
});

test('fetchLatestRacePings: an ordinary field is one request, and a failed page is not a shorter field', async () => {
	tables.latest_race_pings = racePings(200);
	assert.equal((await data.fetchLatestRacePings(RACE.event_id, RACE.instance_start)).length, 200);
	assert.equal(requests.length, 1);

	tables.latest_race_pings = racePings(2500);
	requests = [];
	failAt = 1;
	await assert.rejects(data.fetchLatestRacePings(RACE.event_id, RACE.instance_start));
});

test('fetchRaceBoardChanges: an older database, a failure and an answer are three things', async () => {
	const ask = (since: string | null) => data.fetchRaceBoardChanges(RACE.event_id, RACE.instance_start, since);
	assert.equal(await ask(null), undefined);
	assert.equal(requests[0].searchParams.has('p_since'), false);

	boardChanges = { as_of: '2026-07-04T12:00:07+00:00', pings: racePings(1500) };
	const got = await ask('2026-07-04T12:00:00.000Z');
	assert.equal(got?.pings?.length, 1500, 'one object, which the row cap does not cut');
	assert.equal(requests[1].searchParams.get('p_since'), '2026-07-04T12:00:00.000Z');

	failAt = 2;
	await assert.rejects(ask(null));
});

test('the live board and its trails ask for what they draw, and never a heart rate', async () => {
	tables.latest_race_pings = racePings(2500);
	await data.fetchLatestRacePings(RACE.event_id, RACE.instance_start);
	const board = requests.map((u) => u.searchParams.get('select'));
	requests = [];
	await data.fetchRecentRacePings(RACE.event_id, RACE.instance_start);
	const trails = requests.map((u) => u.searchParams.get('select'));
	// supabase-js takes the spaces out of a select list.
	assert.deepEqual(board, Array(3).fill(RACE_BOARD_COLS.replaceAll(' ', '')));
	assert.deepEqual(trails, [RACE_TRAIL_COLS.replaceAll(' ', '')]);
	for (const select of [...board, ...trails]) assert.doesNotMatch(select ?? '*', /\*|bpm/);
});

test('canReadEvent: no row is "gone" only for a viewer whose sign-in could be read', async () => {
	const { auth } = globals.__cappedReads as { auth: { getSession: () => Promise<unknown> } };
	const real = auth.getSession;
	try {
		auth.getSession = async () => ({ data: { session: null }, error: null });
		assert.equal(await data.canReadEvent('event-1'), false);
		auth.getSession = async () => ({ data: { session: null }, error: new Error('no refresh') });
		await assert.rejects(data.canReadEvent('event-1'));
		tables.events = [{ id: 'event-1' }];
		assert.equal(await data.canReadEvent('event-1'), true, 'a row that was read needs no sign-in');
	} finally {
		auth.getSession = real;
	}
});

test('fetchRouteById: an unread sign-in opens a public route and never hands a runner their own line clipped', async () => {
	const { auth } = globals.__cappedReads as { auth: { getSession: () => Promise<unknown> } };
	const real = auth.getSession;
	try {
		auth.getSession = async () => ({ data: { session: null }, error: new Error('no refresh') });
		await assert.rejects(data.fetchRouteById('route-1'), 'no row, and nobody to say whose');
		tables.public_routes = [{ id: 'route-1', user_id: 'user-1' }];
		assert.equal((await data.fetchRouteById('route-1'))?.id, 'route-1');
		// Another tab renewed the sign-in between the two asks.
		tables.routes = [{ id: 'route-1', user_id: 'user-1' }];
		await assert.rejects(data.fetchRouteById('route-1'));
	} finally {
		auth.getSession = real;
	}
});

function raceResults(count: number, unranked: number): Row[] {
	return Array.from({ length: count }, (_, i) => ({
		...RACE,
		id: `result-${shuffled(i, count)}`,
		user_id: null,
		bib: String(i + 1),
		finisher_name: `Runner ${i + 1}`,
		rank: i < count - unranked ? i + 1 : null,
		finisher_status: i < count - unranked ? 'finished' : 'dnf',
		created_at: new Date(Date.UTC(2026, 6, 4, 12) + i * 1000).toISOString().replace('.000Z', '+00:00'),
	}));
}

test('fetchEventResults: every finisher past the cap arrives once, in rank order, the unranked last', async () => {
	tables.event_results_redacted = [
		...raceResults(2100, 50),
		{ ...raceResults(1, 0)[0], id: 'other-date', instance_start: '2026-07-11T10:00:00+00:00' },
	];
	const rows = await data.fetchEventResults(RACE.event_id, RACE.instance_start);
	assert.deepEqual(
		rows.map((r) => r.bib),
		Array.from({ length: 2100 }, (_, i) => String(i + 1)),
	);
	assert.equal(requests.length, 3);

	failAt = 4;
	await assert.rejects(data.fetchEventResults(RACE.event_id, RACE.instance_start));
});

test('fetchAttendeeCourses: a runner past the cap keeps their course', async () => {
	tables.event_attendees = Array.from({ length: 2100 }, (_, i) => ({
		...RACE,
		id: `rsvp-${pad(i)}`,
		user_id: `runner-${shuffled(i, 2100)}`,
		course_id: i % 100 === 0 ? null : `course-${i % 2}`,
	}));
	const split = await data.fetchAttendeeCourses(RACE.event_id, RACE.instance_start);
	assert.equal(split.size, 2079);

	requests = [];
	failAt = 1;
	await assert.rejects(data.fetchAttendeeCourses(RACE.event_id, RACE.instance_start));
});

test('the checkpoint readers: every stamp and every marked DNF past the cap', async () => {
	const stamps = Array.from({ length: 2100 }, (_, i) => ({
		...RACE,
		id: `stamp-${shuffled(i, 2100)}`,
		checkpoint_id: `cp-${i % 3}`,
	}));
	tables.checkpoint_crossings = stamps;
	tables.fetch_checkpoint_crossings_for_organiser = stamps;
	tables.event_results_redacted = raceResults(1500, 1500);
	const { event_id, instance_start } = RACE;
	assert.equal(unique(await data.fetchPublicCrossings(event_id, instance_start)), 2100);
	assert.equal(unique(await data.fetchOrganiserCrossings(event_id, instance_start)), 2100);
	assert.equal((await data.fetchMarkedDnfs(event_id, instance_start)).size, 1500);

	for (const read of [data.fetchPublicCrossings, data.fetchOrganiserCrossings, data.fetchMarkedDnfs]) {
		requests = [];
		failAt = 1;
		await assert.rejects(read(event_id, instance_start));
	}
});

// Second reads whose failure used to pass for an answer (decisions § 3534).

test('fetchSessionPlans: clubs that could not be read are not a runner without club plans', async () => {
	tables.club_members = [{ id: 'm1', user_id: 'user-1', club_id: 'club-1' }];
	tables.session_plans = [];
	failTable = 'club_members';
	await assert.rejects(data.fetchSessionPlans());
});

test('fetchEffortsForRunWithError: segments that could not be read are not "no segments"', async () => {
	tables.segment_efforts = [{ id: 'effort-1', run_id: 'run-1', segment_id: 'segment-1' }];
	failTable = 'segments';
	const read = await data.fetchEffortsForRunWithError('run-1');
	assert.ok(read.error);
	assert.deepEqual(read.efforts, []);
});

test('fetchEventResults: names that could not be read are not a board of nameless runners', async () => {
	tables.event_results_redacted = [{ ...raceResults(1, 0)[0], user_id: 'runner-1', finisher_name: null }];
	tables.user_profiles = [{ id: 'runner-1', display_name: 'Ada', avatar_url: null }];
	assert.equal((await data.fetchEventResults(RACE.event_id, RACE.instance_start))[0].display_name, 'Ada');
	failTable = 'user_profiles';
	await assert.rejects(data.fetchEventResults(RACE.event_id, RACE.instance_start));
});

test('fetchPastEvents: a count that could not be read is null, not 0', async () => {
	tables.events = [
		{ id: 'event-1', club_id: 'club-1', title: 'Long run', starts_at: new Date(Date.now() - DAY_MS).toISOString() },
	];
	assert.equal((await data.fetchPastEvents('club-1'))[0].attendee_count, 0);
	failTable = 'event_next_instance_going_counts';
	const [event] = await data.fetchPastEvents('club-1');
	assert.equal(event.attendee_count, null);
	assert.equal(event.viewer_rsvp_known, true);
	failTable = 'event_attendees';
	assert.equal((await data.fetchPastEvents('club-1'))[0].viewer_rsvp_known, false);
});

// A runner's and a club's lists: newest first, and every one of them (decisions § 3683).

const WHOLE_LISTS = [
	['gym_routines', 'author_id', 'user-1', async () => {
		const { routines, error } = await data.fetchGymRoutinesWithError();
		return { rows: routines, error };
	}],
	['meal_templates', 'user_id', 'user-1', async () => {
		const { templates, error } = await data.fetchMealTemplatesWithError();
		return { rows: templates, error };
	}],
	['recipes', 'user_id', 'user-1', async () => {
		const { recipes, error } = await data.fetchRecipesWithError();
		return { rows: recipes, error };
	}],
	['nutrition_plans', 'author_id', 'user-1', async () => {
		const { plans, error } = await data.fetchNutritionPlansWithError();
		return { rows: plans, error };
	}],
	['gym_routines', 'club_id', 'club-1', async () => {
		const { routines, error } = await data.fetchClubGymRoutineTemplatesWithError('club-1');
		return { rows: routines, error };
	}],
] as const;

/// `count` rows a microsecond apart, as Postgres spells them: trailing zeros of
/// the fraction are left off. Ids in no relation to age, as uuids are.
function listOf(owner: string, ownerId: string, count: number): Row[] {
	return Array.from({ length: count }, (_, i) => {
		const fraction = `.${String(i).padStart(6, '0')}`.replace(/\.?0+$/, '');
		return {
			id: `row-${shuffled(i, count)}`,
			[owner]: ownerId,
			nth: i,
			last_modified_at: `2026-07-04T12:00:00${fraction}+00:00`,
		};
	});
}

const nths = (rows: readonly object[]) => rows.map((r) => (r as { nth: number }).nth);
const newestFirst = (count: number) => Array.from({ length: count }, (_, i) => count - 1 - i);

for (const [table, owner, ownerId, read] of WHOLE_LISTS) {
	test(`${table} by ${owner}: every row of its owner's, newest-modified first, past a hundred and past the cap`, async () => {
		for (const [count, pages] of [[0, 1], [101, 1], [2100, 3]] as const) {
			requests = [];
			tables[table] = [...listOf(owner, ownerId, count), { ...listOf(owner, ownerId, 1)[0], id: 'not-mine', [owner]: 'someone-else' }];
			const { rows, error } = await read();
			assert.equal(error, null);
			assert.deepEqual(nths(rows), newestFirst(count));
			assert.equal(requests.length, pages, `${count} rows`);
		}
	});

	test(`${table} by ${owner}: an exact multiple of the page size ends on an empty page`, async () => {
		tables[table] = listOf(owner, ownerId, 2 * POSTGREST_MAX_ROWS);
		const { rows, error } = await read();
		assert.equal(error, null);
		assert.deepEqual(nths(rows), newestFirst(2 * POSTGREST_MAX_ROWS));
		assert.equal(requests.length, 3);
	});

	test(`${table} by ${owner}: a second page that fails is an error and no rows, not a shorter list`, async () => {
		tables[table] = listOf(owner, ownerId, 2100);
		failAt = 1;
		const { rows, error } = await read();
		assert.ok(error);
		assert.deepEqual(rows, []);
	});

	test(`${table} by ${owner}: a row changed between two pages is read once, not missed or repeated`, async () => {
		tables[table] = listOf(owner, ownerId, 2100);
		const byId = [...tables[table]].sort((a, b) => (a.id < b.id ? -1 : 1));
		const [readAlready, notYetRead] = [byId[0], byId[2099]];
		afterRequest = (at) => {
			if (at !== 0) return;
			readAlready.last_modified_at = '2026-07-05T12:00:00+00:00';
			notYetRead.last_modified_at = '2026-07-05T12:00:01+00:00';
		};
		const { rows, error } = await read();
		assert.equal(error, null);
		assert.equal(rows.length, 2100);
		assert.equal(unique(rows), 2100);
		assert.equal(rows[0].id, notYetRead.id, 'it is placed by the stamp it was read with');
	});
}
