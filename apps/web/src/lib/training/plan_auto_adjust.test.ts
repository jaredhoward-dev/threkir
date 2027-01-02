import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	autoAdjustChangesJson,
	autoAdjustKey,
	autoAdjustPlan,
	type AutoAdjustInput,
	type AutoAdjustResult,
	type AutoAdjustTrigger,
} from './plan_auto_adjust';
import { shiftIsoDate } from './plan_bulk_ops';
import { replanRemaining, type ReplanWeek, type ReplanWorkout } from './plan_replan';
import { shorterSession } from './workout_structure';

const RESULT: AutoAdjustResult = {
	trigger: 'missed_session',
	weekIndex: 3,
	occurrenceKey: 'missed_session:w-tempo:2031-03-04',
	changes: [
		{
			workoutId: 'w-tempo',
			reason: 'move_key_session',
			before: { scheduledDate: '2031-03-04', kind: 'tempo', targetDistanceM: 8000 },
			after: { scheduledDate: '2031-03-06', kind: 'tempo', targetDistanceM: 8000 },
		},
		{
			workoutId: 'w-rest',
			reason: 'move_key_session',
			before: { scheduledDate: '2031-03-06', kind: 'rest', targetDistanceM: null },
			after: { scheduledDate: '2031-03-04', kind: 'rest', targetDistanceM: null },
		},
	],
};

test('autoAdjustChangesJson: writes the keys apply_plan_adjustment reads', () => {
	assert.deepEqual(autoAdjustChangesJson(RESULT), [
		{
			workout_id: 'w-tempo',
			reason: 'move_key_session',
			before: { scheduled_date: '2031-03-04', kind: 'tempo', target_distance_m: 8000 },
			after: { scheduled_date: '2031-03-06', kind: 'tempo', target_distance_m: 8000 },
		},
		{
			workout_id: 'w-rest',
			reason: 'move_key_session',
			before: { scheduled_date: '2031-03-06', kind: 'rest', target_distance_m: null },
			after: { scheduled_date: '2031-03-04', kind: 'rest', target_distance_m: null },
		},
	]);
});

test('autoAdjustChangesJson: a rest day keeps target_distance_m as an explicit null', () => {
	const [, rest] = autoAdjustChangesJson(RESULT);
	assert.ok('target_distance_m' in rest.before);
	assert.equal(JSON.stringify(rest.after), '{"scheduled_date":"2031-03-04","kind":"rest","target_distance_m":null}');
});

test('autoAdjustChangesJson: no changes is an empty list', () => {
	assert.deepEqual(autoAdjustChangesJson({ ...RESULT, changes: [] }), []);
});

test('autoAdjustPlan: proposes nothing for a plan with no weeks', () => {
	assert.equal(autoAdjustPlan({ planId: 'p', weeks: [], todayIso: '2031-03-05' }), null);
});

const START = '2031-03-03';
const DAY_KINDS = ['easy', 'tempo', 'easy', 'easy', 'rest', 'easy', 'long'];
const DAY_METRES = [6000, 8000, 6000, 7000, null, 5000, null];

/// Four build weeks, a taper week and a race week from 2031-03-03; workout
/// ids are `w<week>d<day>`. Every past session is done unless `missed`.
function plan(opts: {
	today: string;
	missed?: string[];
	skipped?: string[];
	longs?: number[];
	easyMetres?: number;
	/// Six build weeks that end on a long run instead of a race.
	noRace?: boolean;
	pause?: AutoAdjustInput['pause'];
	/// Results already applied, as `apply_plan_adjustment` writes them.
	applied?: AutoAdjustResult[];
	/// False leaves the applied results' keys out of `handledKeys`.
	handled?: boolean;
	answered?: string[];
	/// Sessions dated today that are already run.
	doneToday?: string[];
	/// Sessions with no distance (timed ones).
	untimed?: string[];
	/// Rows the week does not have.
	removed?: string[];
	/// Keys of rows whose changes were all put back.
	revertedKeys?: string[];
	/// Stored steps by workout id.
	structures?: AutoAdjustInput['structures'];
	/// Days of the plan that hold a second long run of this many metres.
	secondLongs?: Record<string, number>;
	/// The dates the runner moved workouts to, after the applied results.
	moved?: Record<string, string>;
}): AutoAdjustInput {
	const longs = opts.longs ?? [16000, 18000, 20000, 22000, 12000];
	const weeks: ReplanWeek[] = [];
	for (let i = 0; i < 6; i++) {
		const workouts = DAY_KINDS.flatMap((dayKind, d) => {
			const id = `w${i}d${d}`;
			if ((opts.removed ?? []).includes(id)) return [];
			const scheduledDate = shiftIsoDate(START, i * 7 + d);
			const second = opts.secondLongs?.[id];
			const kind = i === 5 && d === 6 && !opts.noRace ? 'race' : second ? 'long' : dayKind;
			const easy = opts.easyMetres != null && kind === 'easy' ? opts.easyMetres : DAY_METRES[d];
			const distance = kind === 'race' ? 21097 : kind === 'long' ? second ?? longs[i] ?? 10000 : easy;
			const targetDistanceM = (opts.untimed ?? []).includes(id) ? null : distance;
			const now = { scheduledDate, kind, targetDistanceM };
			let lengthened = false;
			for (const c of (opts.applied ?? []).flatMap((r) => r.changes)) {
				if (c.workoutId !== id) continue;
				assert.deepEqual(c.before, now);
				Object.assign(now, c.after);
				lengthened ||= raisesLong(c);
			}
			now.scheduledDate = opts.moved?.[id] ?? now.scheduledDate;
			const isPast = now.scheduledDate < opts.today;
			const skipped = (opts.skipped ?? []).includes(id);
			const completed =
				(isPast && now.kind !== 'rest' && !skipped && !(opts.missed ?? []).includes(id)) ||
				(opts.doneToday ?? []).includes(id);
			return [{ id, ...now, completed, skipped, isPast, lengthened }];
		});
		weeks.push({
			weekIndex: i,
			phase: opts.noRace ? 'build' : i === 4 ? 'taper' : i === 5 ? 'race' : 'build',
			plannedMetres: workouts.reduce((sum, wo) => sum + (wo.targetDistanceM ?? 0), 0),
			actualMetres: 0,
			isComplete: workouts.every((wo) => wo.isPast),
			workouts,
		});
	}
	return {
		planId: 'plan-1',
		weeks,
		todayIso: opts.today,
		pause: opts.pause ?? null,
		handledKeys: [
			...(opts.handled === false ? [] : (opts.applied ?? []).map((r) => r.occurrenceKey)),
			...(opts.revertedKeys ?? []),
		],
		answeredIds: opts.answered ?? [],
		structures: opts.structures,
	};
}

function raisesLong(c: AutoAdjustResult['changes'][number]): boolean {
	return c.after.kind === 'long' && (c.after.targetDistanceM ?? 0) > (c.before.targetDistanceM ?? 0);
}

/// The rules `apply_plan_adjustment` refuses a result on.
function assertServerRules(input: AutoAdjustInput, result: AutoAdjustResult): void {
	const lastDay = input.weeks.flatMap((w) => w.workouts.map((wo) => wo.scheduledDate)).sort().at(-1);
	assert.ok(result.changes.length >= 1 && result.changes.length <= 20);
	assert.equal(new Set(result.changes.map((c) => c.workoutId)).size, result.changes.length);
	let before = 0;
	let after = 0;
	for (const c of result.changes) {
		const week = input.weeks.find((w) => w.workouts.some((wo) => wo.id === c.workoutId));
		assert.ok(week);
		const wo = week.workouts.find((x) => x.id === c.workoutId);
		assert.ok(wo);
		assert.deepEqual(c.before, {
			scheduledDate: wo.scheduledDate,
			kind: wo.kind,
			targetDistanceM: wo.targetDistanceM,
		});
		assert.ok(!wo.isPast && !wo.completed && !wo.skipped);
		assert.ok(c.before.scheduledDate >= input.todayIso && c.after.scheduledDate >= input.todayIso);
		assert.ok(week.phase !== 'taper' && week.phase !== 'race');
		assert.ok(c.before.kind !== 'race' && c.after.kind !== 'race');
		assert.ok(c.before.scheduledDate !== lastDay && c.after.scheduledDate !== lastDay);
		assert.ok(week.workouts.some((x) => x.scheduledDate === c.after.scheduledDate));
		if (raisesLong(c)) {
			assert.ok(!wo.lengthened);
			assert.ok((c.after.targetDistanceM ?? 0) <= Math.round((c.before.targetDistanceM ?? 0) * 1.15));
		}
		before += c.before.targetDistanceM ?? 0;
		after += c.after.targetDistanceM ?? 0;
	}
	assert.ok(Math.round(after * 100) <= Math.round(before * 100));
	const taken = result.changes.flatMap((c) => (c.structureFrom != null ? [c.structureFrom] : []));
	assert.equal(new Set(taken).size, taken.length);
	for (const c of result.changes) {
		if (c.structureFrom == null) continue;
		const week = input.weeks.find((w) => w.workouts.some((wo) => wo.id === c.workoutId));
		const source = week?.workouts.find((wo) => wo.id === c.structureFrom);
		assert.ok(source);
		assert.notEqual(source.id, c.workoutId);
		assert.ok(source.scheduledDate < input.todayIso && !source.completed && !source.skipped);
		assert.equal(source.kind, c.after.kind);
		assert.notEqual(c.after.kind, c.before.kind);
		assert.ok(['tempo', 'interval', 'marathon_pace'].includes(c.after.kind));
	}
	for (const c of result.changes) {
		const nothingToGive = c.before.kind === 'rest' || (c.before.targetDistanceM ?? 0) === 0;
		if (nothingToGive && c.after.kind !== c.before.kind) assert.ok(['rest', 'easy'].includes(c.after.kind));
		assert.match(String(c.after.targetDistanceM), /^(null|\d+(\.\d{1,2})?)$/);
	}
	const weekOf = (id: string) => input.weeks.find((w) => w.workouts.some((wo) => wo.id === id))?.weekIndex;
	const moved = result.changes.filter((c) => c.after.scheduledDate !== c.before.scheduledDate);
	const freed = new Set(moved.map((c) => `${weekOf(c.workoutId)} ${c.before.scheduledDate}`));
	for (const c of moved) assert.ok(freed.has(`${weekOf(c.workoutId)} ${c.after.scheduledDate}`));
	assert.deepEqual(moved.map((c) => c.after.scheduledDate).sort(), moved.map((c) => c.before.scheduledDate).sort());
}

function summary(result: AutoAdjustResult | null): string[] {
	return (result?.changes ?? []).map(
		(c) =>
			`${c.workoutId} ${c.reason} ${c.before.scheduledDate} ${c.before.kind} ${c.before.targetDistanceM}` +
			` -> ${c.after.scheduledDate} ${c.after.kind} ${c.after.targetDistanceM}`,
	);
}

test('autoAdjustKey: the trigger, the plan and the week', () => {
	const triggers: AutoAdjustTrigger[] = ['missed_session', 'missed_long_run', 'missed_days', 'pause_return'];
	assert.deepEqual(
		triggers.map((t) => autoAdjustKey('plan-1', t, 2)),
		['missed_session:plan-1:w2', 'missed_long_run:plan-1:w2', 'missed_days:plan-1:w2', 'pause_return:plan-1:w2'],
	);
});

test('wire values are the snake_case the server stores', () => {
	const longs = [16000, 18000, 15000, 22000, 12000];
	const results = [
		autoAdjustPlan(plan({ today: '2031-03-12', missed: ['w1d1'] })),
		autoAdjustPlan(plan({ today: '2031-03-17', missed: ['w1d6'], longs })),
		autoAdjustPlan(plan({ today: '2031-03-18', missed: ['w1d5', 'w1d6', 'w2d0'] })),
		autoAdjustPlan(plan({ today: '2031-03-17', pause: { fromIso: '2031-03-07', untilIso: '2031-03-17' } })),
		autoAdjustPlan(plan({ today: '2031-03-11', missed: ['w0d5', 'w0d6', 'w1d0'], skipped: ['w1d2', 'w1d3', 'w1d5'] })),
	];
	assert.deepEqual(
		results.slice(0, 4).map((r) => r?.trigger),
		['missed_session', 'missed_long_run', 'missed_days', 'pause_return'],
	);
	assert.deepEqual(
		[...new Set(results.flatMap((r) => (r ? autoAdjustChangesJson(r) : [])).map((c) => c.reason))].sort(),
		['drop_key_session', 'make_up_long', 'move_key_session', 'ramp_after_pause', 'reduce_after_gap'],
	);
});

test('autoAdjustPlan: a plan run as written is left alone', () => {
	assert.equal(autoAdjustPlan(plan({ today: '2031-03-12' })), null);
});

test('autoAdjustPlan: a missed tempo takes a later easy day, at no more than that day held', () => {
	const input = plan({ today: '2031-03-12', missed: ['w1d1'] });
	const result = autoAdjustPlan(input);
	assert.ok(result);
	assertServerRules(input, result);
	assert.equal(result.trigger, 'missed_session');
	assert.equal(result.weekIndex, 1);
	assert.deepEqual(summary(result), ['w1d2 move_key_session 2031-03-12 easy 6000 -> 2031-03-12 tempo 6000']);
});

test('autoAdjustPlan: a missed session never lands on a skipped day', () => {
	const input = plan({ today: '2031-03-12', missed: ['w1d1'], skipped: ['w1d2'] });
	const result = autoAdjustPlan(input);
	assert.ok(result);
	assertServerRules(input, result);
	assert.deepEqual(summary(result), ['w1d3 move_key_session 2031-03-13 easy 7000 -> 2031-03-13 tempo 7000']);
});

test('autoAdjustPlan: a missed session is let go when the only easy day left is beside the long run', () => {
	assert.equal(autoAdjustPlan(plan({ today: '2031-03-12', missed: ['w1d1'], skipped: ['w1d2', 'w1d3'] })), null);
});

test('autoAdjustPlan: the day that takes a missed session names it, so the server copies its paces', () => {
	const result = autoAdjustPlan(plan({ today: '2031-03-12', missed: ['w1d1'] }));
	assert.ok(result);
	assert.deepEqual(
		result.changes.map((c) => [c.workoutId, c.structureFrom]),
		[['w1d2', 'w1d1']],
	);
	assert.deepEqual(autoAdjustChangesJson(result), [
		{
			workout_id: 'w1d2',
			reason: 'move_key_session',
			before: { scheduled_date: '2031-03-12', kind: 'easy', target_distance_m: 6000 },
			after: { scheduled_date: '2031-03-12', kind: 'tempo', target_distance_m: 6000 },
			structure_from: 'w1d1',
		},
	]);
	const shortDay = autoAdjustPlan(plan({ today: '2031-03-12', missed: ['w1d1'], easyMetres: 9000 }));
	assert.deepEqual(
		shortDay?.changes.map((c) => [c.workoutId, c.after.targetDistanceM, c.structureFrom]),
		[['w1d2', 8000, 'w1d1']],
	);
});

test('autoAdjustPlan: a session with steps takes the first day enough of it fits on', () => {
	const intervals = {
		warmup: { distance_m: 1500, pace: 'easy' },
		repeats: { count: 5, distance_m: 700, pace_sec_per_km: 240, recovery_distance_m: 300, recovery_pace: 'jog' },
		cooldown: { distance_m: 1500, pace: 'easy' },
	};
	const input = plan({ today: '2031-03-12', missed: ['w1d1'], structures: { w1d1: intervals } });
	const result = autoAdjustPlan(input);
	assert.ok(result);
	assertServerRules(input, result);
	assert.deepEqual(summary(result), ['w1d2 move_key_session 2031-03-12 easy 6000 -> 2031-03-12 tempo 6000']);

	const long = { ...intervals, repeats: { ...intervals.repeats, distance_m: 900 } };
	const later = plan({ today: '2031-03-12', missed: ['w1d1'], structures: { w1d1: long } });
	const moved = autoAdjustPlan(later);
	assert.ok(moved);
	assertServerRules(later, moved);
	assert.deepEqual(summary(moved), ['w1d3 move_key_session 2031-03-13 easy 7000 -> 2031-03-13 tempo 6600']);

	const none = { ...long, warmup: { distance_m: 2500, pace: 'easy' } };
	assert.equal(autoAdjustPlan(plan({ today: '2031-03-12', missed: ['w1d1'], structures: { w1d1: none } })), null);
	assert.equal(autoAdjustPlan(plan({ today: '2031-03-12', missed: ['w1d1'], untimed: ['w1d1'] })), null);
});

test('autoAdjustPlan: a swap, an easy run, a make-up and an eased week name no session', () => {
	const results = [
		autoAdjustPlan(plan({ today: '2031-03-18', missed: ['w1d5', 'w1d6', 'w2d0'] })),
		autoAdjustPlan(plan({ today: '2031-03-11', missed: ['w0d5', 'w0d6', 'w1d0'], skipped: ['w1d2', 'w1d3', 'w1d5'] })),
		autoAdjustPlan(plan({ today: '2031-03-17', missed: ['w1d6'], longs: [16000, 18000, 15000, 22000, 12000] })),
		autoAdjustPlan(plan({ today: '2031-03-17', pause: { fromIso: '2031-03-07', untilIso: '2031-03-17' } })),
	];
	assert.deepEqual(
		results.map((r) => r?.changes[0]?.reason),
		['move_key_session', 'drop_key_session', 'make_up_long', 'ramp_after_pause'],
	);
	for (const r of results) {
		assert.ok(r);
		assert.ok(r.changes.every((c) => c.structureFrom == null));
		assert.ok(autoAdjustChangesJson(r).every((c) => !('structure_from' in c)));
	}
});

test('autoAdjustPlan: a missed long run is made up from the easy running of the same week', () => {
	const input = plan({ today: '2031-03-17', missed: ['w1d6'], longs: [16000, 18000, 15000, 22000, 12000] });
	const result = autoAdjustPlan(input);
	assert.ok(result);
	assertServerRules(input, result);
	assert.equal(result.trigger, 'missed_long_run');
	assert.equal(result.weekIndex, 2);
	assert.deepEqual(summary(result), [
		'w2d6 make_up_long 2031-03-23 long 15000 -> 2031-03-23 long 17250',
		'w2d0 make_up_long 2031-03-17 easy 6000 -> 2031-03-17 easy 3750',
	]);
});

test('autoAdjustPlan: a long run make-up that would add distance is not offered', () => {
	const input = plan({
		today: '2031-03-17',
		missed: ['w1d6'],
		longs: [16000, 18000, 15000, 22000, 12000],
		easyMetres: 3000,
	});
	assert.equal(autoAdjustPlan(input), null);
});

test('autoAdjustPlan: after missed days the first session back swaps with an easy day', () => {
	const input = plan({ today: '2031-03-11', missed: ['w0d5', 'w0d6', 'w1d0'] });
	const result = autoAdjustPlan(input);
	assert.ok(result);
	assertServerRules(input, result);
	assert.equal(result.trigger, 'missed_days');
	assert.equal(result.weekIndex, 1);
	assert.deepEqual(summary(result), [
		'w1d1 move_key_session 2031-03-11 tempo 8000 -> 2031-03-12 tempo 8000',
		'w1d2 move_key_session 2031-03-12 easy 6000 -> 2031-03-11 easy 6000',
	]);
});

test('autoAdjustPlan: after missed days the long run goes no further than the last one done', () => {
	const input = plan({ today: '2031-03-18', missed: ['w1d5', 'w1d6', 'w2d0'] });
	const result = autoAdjustPlan(input);
	assert.ok(result);
	assertServerRules(input, result);
	assert.equal(result.trigger, 'missed_days');
	assert.deepEqual(summary(result), [
		'w2d1 move_key_session 2031-03-18 tempo 8000 -> 2031-03-19 tempo 8000',
		'w2d2 move_key_session 2031-03-19 easy 6000 -> 2031-03-18 easy 6000',
		'w2d6 reduce_after_gap 2031-03-23 long 20000 -> 2031-03-23 long 16000',
	]);
});

test('autoAdjustPlan: after missed days a key session with no easy day to swap with is run easy', () => {
	const input = plan({
		today: '2031-03-11',
		missed: ['w0d5', 'w0d6', 'w1d0'],
		skipped: ['w1d2', 'w1d3', 'w1d5'],
	});
	const result = autoAdjustPlan(input);
	assert.ok(result);
	assertServerRules(input, result);
	assert.deepEqual(summary(result), ['w1d1 drop_key_session 2031-03-11 tempo 8000 -> 2031-03-11 easy 8000']);
});

test('autoAdjustPlan: a week or more without a session is left to the break offer', () => {
	const missed = ['w1d0', 'w1d1', 'w1d2', 'w1d3', 'w1d5', 'w1d6', 'w2d0'];
	assert.equal(autoAdjustPlan(plan({ today: '2031-03-18', missed })), null);
});

test('autoAdjustPlan: back from a pause of a week or more, the week back is eased', () => {
	const input = plan({
		today: '2031-03-17',
		missed: ['w0d5', 'w0d6', 'w1d0', 'w1d1', 'w1d2', 'w1d3', 'w1d5', 'w1d6'],
		pause: { fromIso: '2031-03-07', untilIso: '2031-03-17' },
	});
	const result = autoAdjustPlan(input);
	assert.ok(result);
	assertServerRules(input, result);
	assert.equal(result.trigger, 'pause_return');
	assert.equal(result.weekIndex, 2);
	assert.deepEqual(summary(result), [
		'w2d0 ramp_after_pause 2031-03-17 easy 6000 -> 2031-03-17 easy 5100',
		'w2d1 ramp_after_pause 2031-03-18 tempo 8000 -> 2031-03-18 tempo 6800',
		'w2d2 ramp_after_pause 2031-03-19 easy 6000 -> 2031-03-19 easy 5100',
		'w2d3 ramp_after_pause 2031-03-20 easy 7000 -> 2031-03-20 easy 5900',
		'w2d5 ramp_after_pause 2031-03-22 easy 5000 -> 2031-03-22 easy 4200',
		'w2d6 ramp_after_pause 2031-03-23 long 20000 -> 2031-03-23 long 17000',
	]);
});

const KEY_STEPS = {
	warmup: { distance_m: 1500, pace: 'easy' },
	repeats: { count: 5, distance_m: 700, pace_sec_per_km: 240, recovery_distance_m: 300, recovery_pace: 'jog' },
	cooldown: { distance_m: 1500, pace: 'easy' },
};
const SHORT_PAUSE = { fromIso: '2031-03-07', untilIso: '2031-03-17' };
const LAYOFF = { fromIso: '2031-02-10', untilIso: '2031-03-17' };

function easedTempo(pause: AutoAdjustInput['pause'], steps: unknown, metres = 8000) {
	const input = plan({ today: '2031-03-17', pause, structures: { w2d1: steps } });
	for (const wo of input.weeks.flatMap((w) => w.workouts)) if (wo.id === 'w2d1') wo.targetDistanceM = metres;
	const result = autoAdjustPlan(input);
	assert.ok(result);
	assertServerRules(input, result);
	const i = result.changes.findIndex((c) => c.workoutId === 'w2d1');
	const { kind, targetDistanceM } = result.changes[i].after;
	return [kind, targetDistanceM, autoAdjustChangesJson(result)[i].after.target_distance_m];
}

test('autoAdjustPlan: an eased key session loses repeats or steady distance, never below half of them', () => {
	assert.deepEqual(easedTempo(SHORT_PAUSE, KEY_STEPS), ['tempo', 6000, 6800]);
	assert.deepEqual(easedTempo(LAYOFF, KEY_STEPS), ['easy', 4000, 4000]);
	const steady = {
		warmup: { distance_m: 1000, pace: 'easy' },
		steady: { distance_m: 6000, pace_sec_per_km: 290 },
		cooldown: { distance_m: 1000, pace: 'easy' },
	};
	assert.deepEqual(easedTempo(SHORT_PAUSE, steady), ['tempo', 6800, 6800]);
	assert.deepEqual(easedTempo(LAYOFF, steady), ['easy', 4000, 4000]);
	assert.deepEqual(easedTempo(LAYOFF, { steady: { distance_m: 8000, pace_sec_per_km: 290 } }), ['tempo', 4000, 4000]);
});

test('autoAdjustPlan: an eased key session that cannot be measured by distance is run easy', () => {
	const timed = { ...KEY_STEPS, warmup: { duration_s: 600, pace: 'easy' } };
	assert.deepEqual(easedTempo(SHORT_PAUSE, timed), ['easy', 6800, 6800]);
	assert.deepEqual(easedTempo(SHORT_PAUSE, { reps: 5 }), ['easy', 6800, 6800]);
});

test('autoAdjustPlan: the server is sent the eased distance, which the session is cut to once', () => {
	const mile = { distance_m: 1609.34, pace: 'easy' };
	const steps = { warmup: mile, repeats: { count: 3, distance_m: 1609.34, pace_sec_per_km: 240 }, cooldown: mile };
	assert.deepEqual(easedTempo(SHORT_PAUSE, steps, 8046.72), ['tempo', 6437.37, 6800]);
	assert.equal(shorterSession(steps, 8046.72, 6437.37), null);
});

test('autoAdjustPlan: an eased easy or long run with steps of its own keeps its kind', () => {
	const strides = { repeats: { count: 6, distance_m: 100 } };
	const input = plan({ today: '2031-03-17', pause: LAYOFF, structures: { w2d0: strides, w2d6: strides } });
	const after = new Map(autoAdjustPlan(input)?.changes.map((c) => [c.workoutId, c.after]));
	assert.deepEqual([after.get('w2d0')?.kind, after.get('w2d0')?.targetDistanceM], ['easy', 3000]);
	assert.deepEqual([after.get('w2d6')?.kind, after.get('w2d6')?.targetDistanceM], ['long', 10000]);
});

test('autoAdjustPlan: a layoff halves the week back, and a pause under a week is not a pause', () => {
	const missed = ['w0d0', 'w0d1', 'w0d2', 'w0d3', 'w0d5', 'w0d6', 'w1d0', 'w1d1', 'w1d2', 'w1d3', 'w1d5', 'w1d6'];
	const layoff = plan({ today: '2031-03-17', missed, pause: { fromIso: '2031-02-10', untilIso: '2031-03-17' } });
	const result = autoAdjustPlan(layoff);
	assert.ok(result);
	assertServerRules(layoff, result);
	assert.deepEqual(summary(result), [
		'w2d0 ramp_after_pause 2031-03-17 easy 6000 -> 2031-03-17 easy 3000',
		'w2d1 ramp_after_pause 2031-03-18 tempo 8000 -> 2031-03-18 tempo 4000',
		'w2d2 ramp_after_pause 2031-03-19 easy 6000 -> 2031-03-19 easy 3000',
		'w2d3 ramp_after_pause 2031-03-20 easy 7000 -> 2031-03-20 easy 3500',
		'w2d5 ramp_after_pause 2031-03-22 easy 5000 -> 2031-03-22 easy 3000',
		'w2d6 ramp_after_pause 2031-03-23 long 20000 -> 2031-03-23 long 10000',
	]);
	const short = plan({ today: '2031-03-12', pause: { fromIso: '2031-03-08', untilIso: '2031-03-12' } });
	assert.equal(autoAdjustPlan(short), null);
});

function withRace(input: AutoAdjustInput, id: string): AutoAdjustInput {
	for (const wo of input.weeks.flatMap((w) => w.workouts)) if (wo.id === id) wo.kind = 'race';
	return input;
}

test('autoAdjustPlan: a race put in a training week is not eased, moved onto or run hard beside', () => {
	const back = withRace(plan({ today: '2031-03-17', pause: LAYOFF }), 'w2d3');
	const result = autoAdjustPlan(back);
	assert.ok(result);
	assertServerRules(back, result);
	assert.deepEqual(result.changes.map((c) => c.workoutId), ['w2d0', 'w2d1', 'w2d2', 'w2d5', 'w2d6']);

	const missed = { today: '2031-03-12', missed: ['w1d1'] };
	assert.equal(autoAdjustPlan(plan(missed))?.trigger, 'missed_session');
	assert.equal(autoAdjustPlan(withRace(plan(missed), 'w1d3')), null);
});

test('autoAdjustPlan: a taper week is never changed', () => {
	assert.equal(autoAdjustPlan(plan({ today: '2031-04-02', missed: ['w4d1'] })), null);
	assert.equal(autoAdjustPlan(plan({ today: '2031-04-03', missed: ['w4d0', 'w4d1', 'w4d2'] })), null);
	const back = plan({
		today: '2031-04-01',
		missed: ['w3d0', 'w3d1', 'w3d2', 'w3d3', 'w3d5', 'w3d6', 'w4d0'],
		pause: { fromIso: '2031-03-24', untilIso: '2031-04-01' },
	});
	assert.equal(autoAdjustPlan(back), null);
});

test('autoAdjustPlan: the workout on the last day of the plan is never changed', () => {
	const input = plan({
		today: '2031-04-07',
		noRace: true,
		missed: ['w3d5', 'w3d6', 'w4d0', 'w4d1', 'w4d2', 'w4d3', 'w4d5', 'w4d6'],
		pause: { fromIso: '2031-03-28', untilIso: '2031-04-07' },
	});
	const result = autoAdjustPlan(input);
	assert.ok(result);
	assertServerRules(input, result);
	assert.equal(result.weekIndex, 5);
	assert.deepEqual(summary(result), [
		'w5d0 ramp_after_pause 2031-04-07 easy 6000 -> 2031-04-07 easy 5100',
		'w5d1 ramp_after_pause 2031-04-08 tempo 8000 -> 2031-04-08 tempo 6800',
		'w5d2 ramp_after_pause 2031-04-09 easy 6000 -> 2031-04-09 easy 5100',
		'w5d3 ramp_after_pause 2031-04-10 easy 7000 -> 2031-04-10 easy 5900',
		'w5d5 ramp_after_pause 2031-04-12 easy 5000 -> 2031-04-12 easy 4200',
	]);
});

test('autoAdjustPlan: the same miss gives the same key on a second open and on a later day', () => {
	const first = autoAdjustPlan(plan({ today: '2031-03-12', missed: ['w1d1'] }));
	const again = autoAdjustPlan(plan({ today: '2031-03-12', missed: ['w1d1'] }));
	const nextDay = autoAdjustPlan(plan({ today: '2031-03-13', missed: ['w1d1'] }));
	assert.ok(first && again && nextDay);
	assert.deepEqual(again, first);
	assert.equal(first.occurrenceKey, 'missed_session:plan-1:w1');
	assert.equal(nextDay.occurrenceKey, first.occurrenceKey);
	assert.deepEqual(summary(nextDay), ['w1d3 move_key_session 2031-03-13 easy 7000 -> 2031-03-13 tempo 7000']);
});

function weekCents(input: AutoAdjustInput, weekIndex: number): number {
	const week = input.weeks.find((w) => w.weekIndex === weekIndex);
	assert.ok(week);
	return week.workouts.reduce((sum, wo) => sum + Math.round((wo.targetDistanceM ?? 0) * 100), 0);
}

function miles(mi: number): number {
	return Math.round(mi * 1609.344 * 100) / 100;
}

test('autoAdjustPlan: a make-up over mile distances keeps two decimals and the same total', () => {
	const input = plan({
		today: '2031-03-17',
		missed: ['w1d6'],
		longs: [16000, 19312.13, 14484.1, 22000, 12000],
		easyMetres: 4988.97,
	});
	const result = autoAdjustPlan(input);
	assert.ok(result);
	assertServerRules(input, result);
	assert.deepEqual(summary(result), [
		'w2d6 make_up_long 2031-03-23 long 14484.1 -> 2031-03-23 long 16657',
		'w2d0 make_up_long 2031-03-17 easy 4988.97 -> 2031-03-17 easy 3000',
		'w2d2 make_up_long 2031-03-19 easy 4988.97 -> 2031-03-19 easy 4805.04',
	]);
});

test('autoAdjustPlan: no mile distance makes a result that adds a hundredth of a metre', () => {
	let made = 0;
	for (let long = 6; long <= 18; long += 0.5) {
		for (let easy = 2; easy <= 8; easy += 0.25) {
			const input = plan({
				today: '2031-03-17',
				missed: ['w1d6'],
				longs: [16000, miles(long + 3), miles(long), 22000, 12000],
				easyMetres: miles(easy),
			});
			const result = autoAdjustPlan(input);
			if (!result) continue;
			made++;
			assertServerRules(input, result);
			const applied = plan({
				today: '2031-03-17',
				missed: ['w1d6'],
				longs: [16000, miles(long + 3), miles(long), 22000, 12000],
				easyMetres: miles(easy),
				applied: [result],
			});
			assert.equal(weekCents(applied, 2), weekCents(input, 2));
		}
	}
	assert.equal(made, 625);
});

test('autoAdjustPlan: missed days own the week, on a second open and after the runner is back', () => {
	const missed = ['w1d0', 'w1d1', 'w1d2'];
	const input = plan({ today: '2031-03-13', missed });
	const first = autoAdjustPlan(input);
	assert.ok(first);
	assertServerRules(input, first);
	assert.equal(first.occurrenceKey, 'missed_days:plan-1:w1');
	assert.deepEqual(summary(first), ['w1d6 reduce_after_gap 2031-03-16 long 18000 -> 2031-03-16 long 16000']);

	assert.equal(autoAdjustPlan(plan({ today: '2031-03-13', missed, applied: [first] })), null);
	assert.equal(autoAdjustPlan(plan({ today: '2031-03-13', missed, applied: [first], handled: false })), null);
	const back = plan({ today: '2031-03-14', missed, applied: [first] });
	assert.equal(autoAdjustPlan(back), null);
	assert.ok(weekCents(back, 1) <= weekCents(input, 1));

	const nothingToEase = plan({ today: '2031-03-13', missed, longs: [18000, 18000, 20000, 22000, 12000] });
	assert.equal(autoAdjustPlan(nothingToEase), null);
});

test('autoAdjustPlan: a long run missed inside missed days is never made up afterwards', () => {
	const missed = ['w1d5', 'w1d6', 'w2d0'];
	const longs = [16000, 18000, 15000, 22000, 12000];
	const input = plan({ today: '2031-03-18', missed, longs });
	const first = autoAdjustPlan(input);
	assert.ok(first);
	assertServerRules(input, first);
	assert.deepEqual(summary(first), [
		'w2d1 move_key_session 2031-03-18 tempo 8000 -> 2031-03-19 tempo 8000',
		'w2d2 move_key_session 2031-03-19 easy 6000 -> 2031-03-18 easy 6000',
	]);
	assert.equal(autoAdjustPlan(plan({ today: '2031-03-18', missed, longs, applied: [first] })), null);
	for (const today of ['2031-03-19', '2031-03-20', '2031-03-23']) {
		const later = plan({ today, missed, longs, applied: [first] });
		assert.equal(autoAdjustPlan(later), null);
		assert.equal(weekCents(later, 2), weekCents(input, 2));
	}
});

test('autoAdjustPlan: a missed long run is made up once, keyed on the week it was missed in', () => {
	const missed = ['w1d6'];
	const longs = [16000, 18000, 15000, 15000, 12000];
	const input = plan({ today: '2031-03-17', missed, longs });
	const first = autoAdjustPlan(input);
	assert.ok(first);
	assert.equal(first.occurrenceKey, 'missed_long_run:plan-1:w1');
	assert.equal(first.weekIndex, 2);

	assert.equal(autoAdjustPlan(plan({ today: '2031-03-23', missed, longs, applied: [first] })), null);
	const unkeyed = autoAdjustPlan(plan({ today: '2031-03-23', missed, longs, applied: [first], handled: false }));
	assert.equal(unkeyed?.occurrenceKey ?? first.occurrenceKey, first.occurrenceKey);
	for (const today of ['2031-03-24', '2031-03-30', '2031-03-31']) {
		const later = plan({ today, missed, longs, applied: [first], handled: false });
		assert.equal(autoAdjustPlan(later), null);
		assert.equal(weekCents(later, 3), weekCents(input, 3));
	}
});

test('autoAdjustPlan: a handled key lets the next rule through', () => {
	const longs = [16000, 18000, 15000, 22000, 12000];
	const start = plan({ today: '2031-03-17', missed: ['w1d6'], longs });
	const madeUp = autoAdjustPlan(start);
	assert.ok(madeUp);
	const input = plan({ today: '2031-03-19', missed: ['w1d6', 'w2d1'], longs, applied: [madeUp] });
	const second = autoAdjustPlan(input);
	assert.ok(second);
	assertServerRules(input, second);
	assert.equal(second.occurrenceKey, 'missed_session:plan-1:w2');
	assert.deepEqual(summary(second), ['w2d2 move_key_session 2031-03-19 easy 6000 -> 2031-03-19 tempo 6000']);
	const both = plan({ today: '2031-03-19', missed: ['w1d6', 'w2d1'], longs, applied: [madeUp, second] });
	assert.equal(autoAdjustPlan(both), null);
	assert.equal(weekCents(both, 2), weekCents(start, 2));

	const pause = { fromIso: '2031-03-07', untilIso: '2031-03-17' };
	const eased = autoAdjustPlan(plan({ today: '2031-03-17', pause }));
	assert.ok(eased);
	assert.equal(autoAdjustPlan(plan({ today: '2031-03-17', pause, applied: [eased] })), null);
	const afterPause = plan({ today: '2031-03-19', pause, missed: ['w2d1'], applied: [eased] });
	assert.deepEqual(summary(autoAdjustPlan(afterPause)), [
		'w2d2 move_key_session 2031-03-19 easy 5100 -> 2031-03-19 tempo 5100',
	]);
});

test('autoAdjustPlan: a miss the runner already answered starts nothing', () => {
	assert.equal(autoAdjustPlan(plan({ today: '2031-03-12', missed: ['w1d1'], answered: ['w1d1'] })), null);
	const longs = [16000, 18000, 15000, 22000, 12000];
	assert.ok(autoAdjustPlan(plan({ today: '2031-03-17', missed: ['w1d6'], longs })));
	assert.equal(autoAdjustPlan(plan({ today: '2031-03-17', missed: ['w1d6'], longs, answered: ['w1d6'] })), null);
	const days = ['w0d5', 'w0d6', 'w1d0'];
	assert.equal(autoAdjustPlan(plan({ today: '2031-03-11', missed: days, answered: days })), null);
});

test('autoAdjustPlan: back from a pause on the last day of a week, the seven days back are eased', () => {
	const input = plan({ today: '2031-03-16', pause: { fromIso: '2031-03-06', untilIso: '2031-03-16' } });
	const result = autoAdjustPlan(input);
	assert.ok(result);
	assertServerRules(input, result);
	assert.equal(result.occurrenceKey, 'pause_return:plan-1:w1');
	assert.deepEqual(summary(result), [
		'w1d6 ramp_after_pause 2031-03-16 long 18000 -> 2031-03-16 long 15300',
		'w2d0 ramp_after_pause 2031-03-17 easy 6000 -> 2031-03-17 easy 5100',
		'w2d1 ramp_after_pause 2031-03-18 tempo 8000 -> 2031-03-18 tempo 6800',
		'w2d2 ramp_after_pause 2031-03-19 easy 6000 -> 2031-03-19 easy 5100',
		'w2d3 ramp_after_pause 2031-03-20 easy 7000 -> 2031-03-20 easy 5900',
		'w2d5 ramp_after_pause 2031-03-22 easy 5000 -> 2031-03-22 easy 4200',
	]);
});

test('autoAdjustPlan: a day with no distance never takes a missed session', () => {
	const input = plan({ today: '2031-03-12', missed: ['w1d1'], untimed: ['w1d2'] });
	const result = autoAdjustPlan(input);
	assert.ok(result);
	assertServerRules(input, result);
	assert.deepEqual(summary(result), ['w1d3 move_key_session 2031-03-13 easy 7000 -> 2031-03-13 tempo 7000']);
	assert.equal(
		autoAdjustPlan(plan({ today: '2031-03-12', missed: ['w1d1'], untimed: ['w1d2', 'w1d3', 'w1d5'] })),
		null,
	);
	assert.equal(autoAdjustPlan(plan({ today: '2031-03-12', missed: ['w1d1'], easyMetres: 0 })), null);

	const timedTempo = plan({
		today: '2031-03-11',
		missed: ['w0d5', 'w0d6', 'w1d0'],
		skipped: ['w1d2', 'w1d3', 'w1d5'],
		untimed: ['w1d1'],
	});
	const eased = autoAdjustPlan(timedTempo);
	assert.ok(eased);
	assertServerRules(timedTempo, eased);
	assert.deepEqual(summary(eased), ['w1d1 drop_key_session 2031-03-11 tempo null -> 2031-03-11 easy null']);
});

test('autoAdjustPlan: in a week with empty days a session only moves onto a day its partner leaves', () => {
	const input = plan({ today: '2031-03-11', missed: ['w0d5', 'w0d6', 'w1d0'], removed: ['w1d2', 'w1d4'] });
	const result = autoAdjustPlan(input);
	assert.ok(result);
	assertServerRules(input, result);
	assert.deepEqual(summary(result), [
		'w1d1 move_key_session 2031-03-11 tempo 8000 -> 2031-03-13 tempo 8000',
		'w1d3 move_key_session 2031-03-13 easy 7000 -> 2031-03-11 easy 7000',
	]);
	const alone = plan({
		today: '2031-03-11',
		missed: ['w0d5', 'w0d6', 'w1d0'],
		removed: ['w1d2', 'w1d3', 'w1d4', 'w1d5'],
	});
	assert.deepEqual(summary(autoAdjustPlan(alone)), [
		'w1d1 drop_key_session 2031-03-11 tempo 8000 -> 2031-03-11 easy 8000',
	]);
});

test('autoAdjustPlan: a week put back, in part or whole, is not adjusted again and is not a new miss', () => {
	const missed = ['w1d6'];
	const longs = [16000, 18000, 15000, 22000, 12000];
	const start = plan({ today: '2031-03-17', missed, longs });
	const madeUp = autoAdjustPlan(start);
	assert.ok(madeUp);
	const stillApplied = { ...madeUp, changes: madeUp.changes.filter((c) => c.workoutId === 'w2d0') };
	assert.equal(stillApplied.changes.length, 1);
	for (const today of ['2031-03-18', '2031-03-19', '2031-03-24']) {
		const later = plan({ today, missed, longs, applied: [stillApplied] });
		assert.equal(autoAdjustPlan(later), null);
		assert.ok(weekCents(later, 2) <= weekCents(start, 2));
	}

	const days = ['w1d5', 'w1d6', 'w2d0'];
	const swapped = autoAdjustPlan(plan({ today: '2031-03-18', missed: days }));
	assert.ok(swapped);
	const putBack = plan({ today: '2031-03-18', missed: days, revertedKeys: [swapped.occurrenceKey] });
	assert.equal(autoAdjustPlan(putBack), null);
	assert.equal(autoAdjustPlan(plan({ today: '2031-03-19', missed: days, revertedKeys: [swapped.occurrenceKey] })), null);
});

test('autoAdjustPlan: a plan started over after a layoff has its first week halved once', () => {
	const pause = { fromIso: '2031-01-20', untilIso: '2031-03-03' };
	const input = plan({ today: '2031-03-03', pause });
	const result = autoAdjustPlan(input);
	assert.ok(result);
	assertServerRules(input, result);
	assert.equal(result.weekIndex, 0);
	assert.equal(result.occurrenceKey, 'pause_return:plan-1:w0');
	assert.deepEqual(summary(result), [
		'w0d0 ramp_after_pause 2031-03-03 easy 6000 -> 2031-03-03 easy 3000',
		'w0d1 ramp_after_pause 2031-03-04 tempo 8000 -> 2031-03-04 tempo 4000',
		'w0d2 ramp_after_pause 2031-03-05 easy 6000 -> 2031-03-05 easy 3000',
		'w0d3 ramp_after_pause 2031-03-06 easy 7000 -> 2031-03-06 easy 3500',
		'w0d5 ramp_after_pause 2031-03-08 easy 5000 -> 2031-03-08 easy 3000',
		'w0d6 ramp_after_pause 2031-03-09 long 16000 -> 2031-03-09 long 8000',
	]);
	assert.equal(autoAdjustPlan(plan({ today: '2031-03-04', pause, applied: [result] })), null);
	assert.equal(autoAdjustPlan(plan({ today: '2031-03-04', pause, revertedKeys: [result.occurrenceKey] })), null);
});

test('autoAdjustPlan: a workout already eased for the pause is not eased again', () => {
	const pause = { fromIso: '2031-01-20', untilIso: '2031-03-03' };
	const input = { ...plan({ today: '2031-03-03', pause }), easedIds: ['w0d1', 'w0d6'] };
	const result = autoAdjustPlan(input);
	assert.ok(result);
	assert.deepEqual(result.changes.map((c) => c.workoutId), ['w0d0', 'w0d2', 'w0d3', 'w0d5']);
	const all = ['w0d0', 'w0d1', 'w0d2', 'w0d3', 'w0d5', 'w0d6'];
	assert.equal(autoAdjustPlan({ ...input, easedIds: all }), null);
});

test('autoAdjustPlan: a return that must not be eased leaves the other rules their turn', () => {
	const pause = { fromIso: '2031-01-20', untilIso: '2031-03-03' };
	const input = plan({ today: '2031-03-03', pause });
	assert.equal(autoAdjustPlan(input)?.trigger, 'pause_return');
	const key = autoAdjustKey(input.planId, 'pause_return', autoAdjustPlan(input)!.weekIndex);
	assert.deepEqual(
		autoAdjustPlan({ ...input, easeReturn: false }),
		autoAdjustPlan({ ...input, handledKeys: [key] }),
	);
});

const MAKE_UP_LONGS = [16000, 20000, 15000, 17000, 12000];

test('autoAdjustPlan: a missed long run is dropped the day a later one is run', () => {
	const sunday = { today: '2031-03-23', missed: ['w1d6'], longs: MAKE_UP_LONGS };
	assert.equal(autoAdjustPlan(plan({ ...sunday, doneToday: ['w2d6'] })), null);
	assert.equal(autoAdjustPlan(plan({ ...sunday, skipped: ['w2d6'] }))?.trigger, 'missed_long_run');
});

test('autoAdjustPlan: a long run missed before missed days or a pause is not made up after them', () => {
	const sunday = { today: '2031-03-23', skipped: ['w2d6'], longs: MAKE_UP_LONGS };
	assert.equal(autoAdjustPlan(plan({ ...sunday, missed: ['w1d6'] }))?.trigger, 'missed_long_run');
	assert.equal(autoAdjustPlan(plan({ ...sunday, missed: ['w1d6', 'w2d1', 'w2d2', 'w2d3'] })), null);

	const saturday = { today: '2031-03-22', missed: ['w1d6'], longs: MAKE_UP_LONGS };
	assert.equal(autoAdjustPlan(plan(saturday))?.trigger, 'missed_long_run');
	assert.equal(
		autoAdjustPlan(plan({ ...saturday, pause: { fromIso: '2031-03-19', untilIso: '2031-03-21' } }))?.trigger,
		'missed_long_run',
	);
	for (const fromIso of ['2031-03-18', '2031-03-14']) {
		const back = plan({ ...saturday, pause: { fromIso, untilIso: '2031-03-21' } });
		assert.equal(autoAdjustPlan({ ...back, easeReturn: false }), null);
	}
});

test('autoAdjustPlan: a key session is not moved once today was the first session back', () => {
	const back = { today: '2031-03-17', missed: ['w1d3', 'w1d5', 'w1d6'] };
	const held = ['w2d6 reduce_after_gap 2031-03-23 long 20000 -> 2031-03-23 long 16000'];
	assert.deepEqual(summary(autoAdjustPlan(plan(back))), held);
	assert.deepEqual(summary(autoAdjustPlan(plan({ ...back, doneToday: ['w2d0'] }))), held);
});

test('autoAdjustPlan: no mix of missed days in a fortnight breaks a rule', () => {
	const sessions = ['w1d1', 'w1d2', 'w1d3', 'w1d5', 'w1d6', 'w2d0', 'w2d1', 'w2d2', 'w2d3'];
	const dayOf = (id: string) => shiftIsoDate(START, Number(id[1]) * 7 + Number(id[3]));
	const counts: Record<string, number> = {};
	for (let n = 9; n <= 19; n++) {
		const today = shiftIsoDate(START, n);
		const past = sessions.filter((id) => dayOf(id) < today);
		for (let mask = 0; mask < 1 << past.length; mask++) {
			const missed = past.filter((_, i) => mask & (1 << i));
			const opts = { today, missed, longs: MAKE_UP_LONGS };
			const input = plan(opts);
			const result = autoAdjustPlan(input);
			const name = result?.trigger ?? 'none';
			counts[name] = (counts[name] ?? 0) + 1;
			if (!result) continue;
			assertServerRules(input, result);
			const after = plan({ ...opts, applied: [result] });
			const hard = after.weeks
				.flatMap((w) => w.workouts)
				.filter((wo) => !['easy', 'rest'].includes(wo.kind) && (wo.completed || !wo.isPast))
				.map((wo) => wo.scheduledDate);
			for (const d of hard) assert.ok(!hard.includes(shiftIsoDate(d, 1)), `${today} ${missed}: ${d}`);
			const second = autoAdjustPlan(after);
			assert.notEqual(second?.occurrenceKey, result.occurrenceKey);
			if (result.trigger === 'missed_days') assert.equal(second, null);
		}
	}
	assert.deepEqual(counts, { none: 1165, missed_session: 107, missed_days: 14, missed_long_run: 256 });
});

const MOVED = { w1d6: '2031-03-12', w1d2: '2031-03-16' };

test('autoAdjustPlan: a long run already made longer for one miss is not made longer for another', () => {
	const opts = { longs: [20000, 18000, 16000, 16000, 12000], secondLongs: { w1d5: 15000, w2d5: 12000 }, missed: ['w0d6', 'w1d6'] };
	const first = autoAdjustPlan(plan({ ...opts, today: '2031-03-10' }));
	assert.ok(first);
	assert.equal(summary(first)[0], 'w1d5 make_up_long 2031-03-15 long 15000 -> 2031-03-15 long 17250');
	const later = { ...opts, today: '2031-03-13', applied: [first], moved: MOVED };
	assert.equal(autoAdjustPlan(plan(later)), null);
	assert.equal(autoAdjustPlan(plan({ ...later, handled: false })), null);
});

test('autoAdjustPlan: two missed long runs make the next one longer once, for the longer of them', () => {
	const input = plan({
		today: '2031-03-13',
		missed: ['w0d6', 'w1d6'],
		longs: [17000, 16000, 16000, 16000, 12000],
		secondLongs: { w1d5: 15000, w2d5: 12000 },
		moved: MOVED,
	});
	const result = autoAdjustPlan(input);
	assert.ok(result);
	assertServerRules(input, result);
	assert.equal(result.occurrenceKey, 'missed_long_run:plan-1:w0');
	assert.deepEqual(summary(result), [
		'w1d5 make_up_long 2031-03-15 long 15000 -> 2031-03-15 long 17000',
		'w1d2 make_up_long 2031-03-16 easy 6000 -> 2031-03-16 easy 4000',
	]);
});

test('autoAdjustPlan: no mix of moved and missed long runs stretches one twice', () => {
	const counts: Record<string, number> = {};
	const longIds = ['w0d6', 'w1d5', 'w1d6', 'w2d5'];
	for (let moves = 0; moves < 98; moves++) {
		const [a, b] = [moves % 7, Math.floor(moves / 7) % 7];
		const freeFirst = moves >= 49;
		for (let mask = 1; mask < 16; mask++) {
			const missed = longIds.filter((_, i) => mask & (1 << i));
			const input = plan({
				today: START,
				longs: [20000, 18000, 16000, 16000, 12000],
				secondLongs: { w1d5: 15000, w2d5: 14000 },
			});
			const all = input.weeks.flatMap((w) => w.workouts);
			const original = new Map(all.map((wo) => [wo.id, wo.targetDistanceM ?? 0]));
			const handledKeys: string[] = [];
			const answered = new Set<string>();
			const assertOnce = (wo: ReplanWorkout, todayIso: string) => {
				const most = Math.round((original.get(wo.id) ?? 0) * 1.15);
				assert.ok((wo.targetDistanceM ?? 0) <= most, `${freeFirst} ${a} ${b} ${missed} ${todayIso} ${wo.id}`);
			};
			for (let n = 7; n <= 21; n++) {
				const todayIso = shiftIsoDate(START, n);
				const moveTo = (id: string, day: number) => {
					const wo = all.find((x) => x.id === id);
					const date = shiftIsoDate(START, Number(id[1]) * 7 + day);
					const there = all.find((x) => x.scheduledDate === date);
					if (!wo || !there || date < todayIso || wo.scheduledDate < todayIso) return;
					[wo.scheduledDate, there.scheduledDate] = [there.scheduledDate, wo.scheduledDate];
				};
				if (n === 8 || n === 15) moveTo(`w${Math.floor(n / 7)}d6`, a);
				if (n === 9 || n === 16) moveTo(`w${Math.floor(n / 7)}d5`, b);
				for (const wo of all) {
					wo.isPast = wo.scheduledDate < todayIso;
					wo.completed = wo.isPast && wo.kind !== 'rest' && !missed.includes(wo.id);
				}
				const free = freeFirst
					? replanRemaining({ weeks: input.weeks, today: todayIso }).changes.find((c) => c.reason === 'make_up_long')
					: undefined;
				const wo = all.find((x) => x.id === free?.workoutId);
				assert.ok(!wo?.lengthened);
				if (free && wo && answered.size === 0) {
					wo.targetDistanceM = free.toMetres;
					wo.lengthened = true;
					assertOnce(wo, todayIso);
					counts.free = (counts.free ?? 0) + 1;
					for (const id of free.makesUp ?? []) {
						answered.add(id);
						for (const x of all) if (x.id === id) x.skipped = true;
					}
				}
				const now = { ...input, todayIso, handledKeys, answeredIds: [...answered] };
				const result = autoAdjustPlan(now);
				if (!result) continue;
				assertServerRules(now, result);
				counts[result.trigger] = (counts[result.trigger] ?? 0) + 1;
				for (const c of result.changes) {
					const wo = all.find((x) => x.id === c.workoutId);
					assert.ok(wo);
					Object.assign(wo, c.after);
					wo.lengthened ||= raisesLong(c);
					if (wo.kind === 'long') assertOnce(wo, todayIso);
				}
				handledKeys.push(result.occurrenceKey);
			}
		}
	}
	assert.deepEqual(counts, { free: 642, missed_long_run: 956 });
});

test('autoAdjustPlan: a long run the free make-up made longer is not made longer again after a move', () => {
	const weeks = (today: string, next: Partial<ReplanWorkout>, otherDay: string, answered: boolean): ReplanWeek[] => {
		const wo = (id: string, scheduledDate: string, kind: string, targetDistanceM: number): ReplanWorkout => ({
			id,
			scheduledDate,
			kind,
			targetDistanceM,
			completed: false,
			skipped: false,
			isPast: scheduledDate < today,
		});
		const week = { phase: 'build', plannedMetres: 60000, actualMetres: 0 };
		return [
			{ ...week, weekIndex: 0, isComplete: true, workouts: [{ ...wo('first', '2026-06-06', 'long', 30000), skipped: answered }] },
			{
				...week,
				weekIndex: 1,
				isComplete: false,
				workouts: [
					wo('other', otherDay, 'long', 30000),
					wo('easy', '2026-06-13', 'easy', 12000),
					{ ...wo('next', '2026-06-12', 'long', 20000), ...next },
				],
			},
			{ ...week, weekIndex: 2, isComplete: false, workouts: [wo('last', '2026-06-20', 'easy', 12000)] },
		];
	};
	const [free] = replanRemaining({ weeks: weeks('2026-06-08', {}, '2026-06-14', false), today: '2026-06-08' }).changes;
	assert.deepEqual([free.workoutId, free.toMetres, free.makesUp], ['next', 23000, ['first']]);
	const both = (lengthened: boolean) => {
		const later = weeks('2026-06-11', { targetDistanceM: free.toMetres, lengthened }, '2026-06-10', true);
		return [
			replanRemaining({ weeks: later, today: '2026-06-11' }).changes.map((c) => c.toMetres),
			autoAdjustPlan({ planId: 'p', weeks: later, todayIso: '2026-06-11', answeredIds: ['first'], handledKeys: [] })?.changes[0].after
				.targetDistanceM,
		];
	};
	assert.deepEqual(both(false), [[26450], 26450]);
	assert.deepEqual(both(true), [[], undefined]);
});
