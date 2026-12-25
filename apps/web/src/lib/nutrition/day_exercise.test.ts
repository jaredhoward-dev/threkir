import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import { MAX_RUN_DURATION_S } from '../runs/run_duration';
import { dayExercise, planDayTargets } from './day_exercise';
import { exerciseCaloriesForDay } from './exercise_calories';

const ok = <T extends object>(rows: T) => ({ ...rows, error: null });
const run = { distance_m: 10_000, duration_s: 3000 };
const lift = { duration_s: 1800, metadata: {} };

test('a day with a run and a lift is known, with their calories and minutes', () => {
	const got = dayExercise({
		runs: ok({ runs: [run] }),
		gym: ok({ workouts: [lift] }),
		weightKg: 70,
	});
	assert.deepEqual(got, {
		known: true,
		kcal: exerciseCaloriesForDay({
			runs: [{ distanceM: 10_000 }],
			gymSessions: [{ durationS: 1800, metadata: {} }],
			weightKg: 70,
		}),
		minutes: 80,
		trainingDay: true,
	});
	assert.ok(got.known && got.kcal > 0);
});

test('a read that succeeded and found nothing is a known day with no exercise', () => {
	assert.deepEqual(
		dayExercise({ runs: ok({ runs: [] }), gym: ok({ workouts: [] }), weightKg: 70 }),
		{ known: true, kcal: 0, minutes: 0, trainingDay: false },
	);
});

test('a failed runs read is unknown, not a day with no runs', () => {
	const error = new Error('runs read failed');
	const got = dayExercise({
		runs: { runs: [], error },
		gym: ok({ workouts: [lift] }),
		weightKg: 70,
	});
	assert.deepEqual(got, { known: false, error });
});

test('a failed lifts read is unknown, not a day with no lifts', () => {
	const error = new Error('gym read failed');
	const got = dayExercise({
		runs: ok({ runs: [run] }),
		gym: { workouts: [], error },
		weightKg: 70,
	});
	assert.deepEqual(got, { known: false, error });
});

test('both reads failing reports the runs failure', () => {
	const runsError = new Error('runs');
	const got = dayExercise({
		runs: { runs: [], error: runsError },
		gym: { workouts: [], error: new Error('gym') },
		weightKg: 70,
	});
	assert.deepEqual(got, { known: false, error: runsError });
});

test('an unknown bodyweight is a known training day with no calories to add', () => {
	assert.deepEqual(
		dayExercise({ runs: ok({ runs: [run] }), gym: ok({ workouts: [] }), weightKg: null }),
		{ known: true, kcal: 0, minutes: 50, trainingDay: true },
	);
});

test('an implausible or missing run duration adds no active minutes', () => {
	const got = dayExercise({
		runs: ok({
			runs: [
				{ distance_m: 5000, duration_s: MAX_RUN_DURATION_S },
				{ distance_m: 5000, duration_s: null },
				{ distance_m: 5000 },
			],
		}),
		gym: ok({ workouts: [{ duration_s: null }] }),
		weightKg: 70,
	});
	assert.ok(got.known);
	assert.equal(got.minutes, 0);
	assert.equal(got.trainingDay, true);
});

const plan = {
	targetCalories: 2200,
	targetProteinG: 150,
	targetCarbsG: 250,
	targetFatG: 70,
	trainingCalories: 2600,
	trainingCarbsG: 330,
};
const noOverride = { ...plan, trainingCalories: null, trainingCarbsG: null };

test('a plan with training-day targets and unread workouts withholds calories and carbs', () => {
	assert.deepEqual(planDayTargets(plan, null), {
		targets: { calories: null, proteinG: 150, carbsG: null, fatG: 70 },
		judged: null,
		withheld: true,
	});
});

test('only the quantity the plan overrides is withheld', () => {
	assert.deepEqual(planDayTargets({ ...plan, trainingCalories: null }, null), {
		targets: { calories: 2200, proteinG: 150, carbsG: null, fatG: 70 },
		judged: null,
		withheld: true,
	});
	assert.deepEqual(planDayTargets({ ...plan, trainingCarbsG: null }, null)?.targets, {
		calories: null,
		proteinG: 150,
		carbsG: 250,
		fatG: 70,
	});
});

test('a plan with no training-day targets is unaffected by unread workouts', () => {
	const rest = { calories: 2200, proteinG: 150, carbsG: 250, fatG: 70, isTrainingDay: false };
	assert.deepEqual(planDayTargets(noOverride, null), {
		targets: { calories: 2200, proteinG: 150, carbsG: 250, fatG: 70 },
		judged: rest,
		withheld: false,
	});
});

test('a training-day target equal to the rest-day one is not withheld', () => {
	const got = planDayTargets({ ...plan, trainingCalories: 2200, trainingCarbsG: 250 }, null);
	assert.equal(got?.withheld, false);
	assert.equal(got?.targets.calories, 2200);
	assert.equal(got?.judged?.isTrainingDay, false);
});

test('a known training day takes the training targets, a known rest day the rest ones', () => {
	assert.deepEqual(planDayTargets(plan, true), {
		targets: { calories: 2600, proteinG: 150, carbsG: 330, fatG: 70 },
		judged: { calories: 2600, proteinG: 150, carbsG: 330, fatG: 70, isTrainingDay: true },
		withheld: false,
	});
	assert.deepEqual(planDayTargets(plan, false), {
		targets: { calories: 2200, proteinG: 150, carbsG: 250, fatG: 70 },
		judged: { calories: 2200, proteinG: 150, carbsG: 250, fatG: 70, isTrainingDay: false },
		withheld: false,
	});
});

test('a plan with no calorie target prescribes nothing, read or unread', () => {
	const bare = { ...plan, targetCalories: Number.NaN };
	assert.equal(planDayTargets(bare, null), null);
	assert.equal(planDayTargets(bare, true), null);
});

test('/nutrition takes a governed day from planDayTargets, with unread workouts as null', () => {
	const src = readFileSync(new URL('../../routes/nutrition/+page.svelte', import.meta.url), 'utf8');
	assert.match(src, /planDayTargets\(\s*planTargetsOf\(governingPlan\),\s*exerciseUnknown \? null : isTrainingDay\s*\)/);
	assert.doesNotMatch(src, /\bprescribedTargets\(/);
});

for (const page of ['+page.svelte', 'targets/+page.svelte']) {
	test(`/nutrition ${page} reads the day's exercise through the error-carrying readers`, () => {
		const src = readFileSync(new URL(`../../routes/nutrition/${page}`, import.meta.url), 'utf8');
		assert.match(src, /\bfetchRunsWithError\(/);
		assert.match(src, /\bfetchGymWorkoutsWithError\(/);
		assert.match(src, /\bdayExercise\(/);
		assert.doesNotMatch(src, /\bfetchRuns\(/);
		assert.doesNotMatch(src, /\bfetchGymWorkouts\(/);
	});
}
