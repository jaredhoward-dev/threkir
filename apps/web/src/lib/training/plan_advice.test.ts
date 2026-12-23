import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { en } from '../i18n/locales/en';
import { startsBackToBack, weekAdviceKind, workoutAdviceKind } from './plan_advice.ts';
import { generatePlan, isStepBackWeek, type GoalEvent } from './training.ts';

const wo = (kind: string) => ({ kind });

test('weekAdviceKind: race, taper and graduation weeks read their phase', () => {
	assert.equal(weekAdviceKind('race', [wo('race')]), 'race');
	assert.equal(weekAdviceKind('taper', [wo('long')]), 'taper');
	assert.equal(weekAdviceKind('graduation', [wo('walk_run')]), 'graduation');
});

test('weekAdviceKind: a walk-run week asks the runner to take the walk breaks', () => {
	assert.equal(
		weekAdviceKind('build', [wo('walk_run'), wo('rest')]),
		'walk_breaks'
	);
});

test('weekAdviceKind: a week holding two long runs is a back-to-back weekend', () => {
	assert.equal(
		weekAdviceKind('build', [wo('long'), wo('easy'), wo('long')]),
		'back_to_back'
	);
	assert.equal(weekAdviceKind('peak', [wo('long'), wo('long')]), 'back_to_back');
});

test('weekAdviceKind: a stored step_back key reads as a step-back week, below the phase lines', () => {
	assert.equal(weekAdviceKind('build', [wo('long'), wo('easy')], 'step_back'), 'step_back');
	assert.equal(weekAdviceKind('base', [wo('easy')], 'step_back'), 'step_back');
	assert.equal(weekAdviceKind('taper', [wo('long')], 'step_back'), 'taper');
	assert.equal(weekAdviceKind('build', [wo('easy')], 'unknown'), null);
});

test('weekAdviceKind: an ordinary build week has no advice', () => {
	assert.equal(weekAdviceKind('build', [wo('long'), wo('easy')]), null);
	assert.equal(weekAdviceKind('base', [wo('easy')]), null);
	assert.equal(weekAdviceKind('peak', []), null);
});

test('workoutAdviceKind: a long run set by time with no pace is time on feet', () => {
	const base = { target_distance_m: 20_000, target_pace_sec_per_km: null };
	assert.equal(workoutAdviceKind({ kind: 'long', ...base, target_duration_seconds: 10_800 }), 'time_on_feet');
	assert.equal(
		workoutAdviceKind({ kind: 'long', ...base, target_duration_seconds: 10_800, target_pace_sec_per_km: 360 }),
		'long'
	);
	assert.equal(workoutAdviceKind({ kind: 'long', ...base, target_duration_seconds: null }), 'long');
});

test('workoutAdviceKind: a race past the marathon is an ultra race', () => {
	const w = { target_duration_seconds: null, target_pace_sec_per_km: null };
	assert.equal(workoutAdviceKind({ kind: 'race', target_distance_m: 50_000, ...w }), 'ultra_race');
	assert.equal(workoutAdviceKind({ kind: 'race', target_distance_m: 42_195, ...w }), 'race');
	assert.equal(workoutAdviceKind({ kind: 'race', target_distance_m: null, ...w }), 'race');
});

test('workoutAdviceKind: the other kinds keep their own advice, recovery reads as easy', () => {
	const w = { target_distance_m: null, target_duration_seconds: null, target_pace_sec_per_km: null };
	assert.equal(workoutAdviceKind({ kind: 'recovery', ...w }), 'easy');
	for (const k of ['easy', 'tempo', 'interval', 'marathon_pace', 'walk_run'] as const) {
		assert.equal(workoutAdviceKind({ kind: k, ...w }), k);
	}
	assert.equal(workoutAdviceKind({ kind: 'rest', ...w }), 'rest');
});

test('generatePlan: an ultra plan reads back-to-back weekends and time-on-feet long runs from its rows', () => {
	const plan = generatePlan({
		goalEvent: 'custom',
		goalDistanceM: 100_000,
		startDate: '2026-11-01',
		daysPerWeek: 5,
		recent5kSec: 1_500
	});
	const kinds = plan.weeks.map((w) => weekAdviceKind(w.phase, w.workouts));
	assert.ok(kinds.includes('back_to_back'));
	assert.equal(kinds.at(-1), 'race');
	const long = plan.weeks.flatMap((w) => w.workouts).find((w) => w.kind === 'long');
	assert.equal(long && workoutAdviceKind(long), 'time_on_feet');
	const race = plan.weeks.flatMap((w) => w.workouts).find((w) => w.kind === 'race');
	assert.equal(race && workoutAdviceKind(race), 'ultra_race');
});

test('generatePlan: stores step_back on exactly the base, build and peak weeks the cadence steps back', () => {
	for (const [extraRecovery, masters] of [
		[false, false],
		[true, true]
	] as const) {
		for (const goal of [
			{ goalEvent: 'distance_full' as const },
			{ goalEvent: 'custom' as const, goalDistanceM: 100_000 }
		]) {
			const plan = generatePlan({
				...goal,
				startDate: '2026-11-02',
				daysPerWeek: 5,
				recent5kSec: 1_500,
				extraRecovery
			});
			for (const w of plan.weeks) {
				const expected =
					(w.phase === 'base' || w.phase === 'build' || w.phase === 'peak') &&
					isStepBackWeek(w.week_index, masters);
				assert.equal(w.advice ?? null, expected ? 'step_back' : null, `week ${w.week_index}`);
				if (expected) assert.equal(weekAdviceKind(w.phase, w.workouts, w.advice), 'step_back');
			}
			assert.ok(plan.weeks.some((w) => w.advice === 'step_back'));
		}
	}
});

test('startsBackToBack: only a long run holding the stored key', () => {
	assert.equal(startsBackToBack({ kind: 'long', advice: 'back_to_back' }), true);
	assert.equal(startsBackToBack({ kind: 'easy', advice: 'back_to_back' }), false);
	assert.equal(startsBackToBack({ kind: 'long', advice: null }), false);
	assert.equal(startsBackToBack({ kind: 'long' }), false);
	assert.equal(startsBackToBack({ kind: 'long', advice: 'unknown' }), false);
});

interface BackToBackCases {
	start_date: string;
	cases: {
		name: string;
		input: {
			goal_event: GoalEvent;
			goal_distance_m?: number;
			days_per_week: number;
			recent_5k_sec?: number;
			age?: number;
			beginner_walk_run?: boolean;
		};
		first_days: number[];
	}[];
}

test('generatePlan: marks exactly the first of two consecutive long runs, and no other plan', () => {
	const fixture: BackToBackCases = JSON.parse(
		readFileSync(new URL('../../../../../fixtures/plan_back_to_back_cases.json', import.meta.url), 'utf8')
	);
	for (const { name, input, first_days } of fixture.cases) {
		const days = generatePlan({
			goalEvent: input.goal_event,
			goalDistanceM: input.goal_distance_m,
			startDate: fixture.start_date,
			daysPerWeek: input.days_per_week,
			recent5kSec: input.recent_5k_sec,
			age: input.age,
			beginnerWalkRun: input.beginner_walk_run
		}).weeks.flatMap((w) => w.workouts);
		const marked = days.flatMap((d, i) => ('advice' in d ? [i] : []));
		assert.deepEqual(marked, first_days, name);
		for (const i of marked) {
			assert.ok(startsBackToBack(days[i]), `${name}: day ${i}`);
			assert.equal(days[i + 1].kind, 'long', `${name}: the day after ${i}`);
		}
	}
});

test('workout detail shows the back-to-back line behind startsBackToBack and nothing else', () => {
	const page = readFileSync(
		new URL('../../routes/plans/[id]/workouts/[wid]/+page.svelte', import.meta.url),
		'utf8'
	);
	assert.match(
		page,
		/\{#if startsBackToBack\(workout\)\}\s*<p data-testid="workout-back-to-back">\{t\('workoutDetail\.adviceBackToBack'\)\}<\/p>\s*\{\/if\}/
	);
	assert.match(en['workoutDetail.adviceBackToBack'], /^Tomorrow is a long run too\./);
});
