import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';

import { MAX_RUN_DURATION_S } from '../runs/run_duration';
import { dayExercise } from './day_exercise';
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
