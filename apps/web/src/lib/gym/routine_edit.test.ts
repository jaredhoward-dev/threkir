import { test } from 'node:test';
import assert from 'node:assert/strict';

import type { GymRoutineExercise, GymRoutineSet } from '../core/data';
import { formatWeightKg, parseWeightToKg, type WeightUnit } from '../format/weight';
import { expandRoutineSteps } from './gym_routine';
import {
	buildRoutineExercises,
	editExercisesFrom,
	emptyExercise,
	exercisesSnapshot,
	moveExercise,
	percentTarget,
	reshowWeights,
	routineProblem,
	type WeightFormat,
} from './routine_edit';

function weight(unit: WeightUnit): WeightFormat {
	return {
		show: (kg) => (kg == null ? '' : formatWeightKg(kg, unit).split(' ')[0]),
		parse: (raw) => parseWeightToKg(raw == null ? null : String(raw), unit),
	};
}
const kg = weight('kg');
const lbs = weight('lbs');

function set(id: string, over: Partial<GymRoutineSet> = {}): GymRoutineSet {
	return {
		id,
		set_index: 0,
		set_type: 'working',
		target_reps_min: 5,
		target_reps_max: null,
		target_weight_kg: 60,
		target_percent_1rm: null,
		target_rpe: null,
		rest_s: 90,
		target_duration_s: null,
		target_distance_m: null,
		...over,
	};
}

function exercise(
	id: string,
	position: number,
	over: Partial<GymRoutineExercise> = {},
): GymRoutineExercise {
	return {
		id,
		exercise_name: `Lift ${id}`,
		exercise_key: `lift ${id}`,
		position,
		superset_group: null,
		superset_order: null,
		modality: 'weight_reps',
		progression: 'none',
		progression_params: {},
		sets: [set(`${id}-s0`)],
		...over,
	};
}

test('a routine opened and built again is the routine that was stored, ids included', () => {
	const stored = [
		exercise('a', 0, {
			superset_group: 1,
			superset_order: 0,
			progression: 'five_by_five',
			progression_params: { incrementKg: 1.25, deloadFactor: 0.85 },
			sets: [
				set('a0', { set_type: 'warmup', target_weight_kg: 61.25 }),
				set('a1', { set_index: 1, target_reps_max: 5 }),
			],
		}),
		exercise('b', 1, {
			superset_group: 1,
			superset_order: 1,
			progression: 'percent_cycle',
			progression_params: { percent: 0.725, oneRmKg: 101.3 },
			sets: [set('b0', { target_weight_kg: null, target_percent_1rm: 72.5, target_reps_max: 8 })],
		}),
		exercise('c', 2, {
			modality: 'time',
			sets: [set('c0', { target_reps_min: 3, target_weight_kg: null, target_duration_s: 45, target_rpe: 7.5 })],
		}),
	];
	for (const unit of [kg, lbs]) {
		assert.deepEqual(
			buildRoutineExercises(editExercisesFrom(stored, unit), unit),
			stored.map((e) => ({ ...e })),
		);
	}
});

test('in pounds, a load nobody typed over keeps its exact kilograms and a typed one converts', () => {
	const edit = editExercisesFrom([exercise('a', 0, { sets: [set('s0'), set('s1', { set_index: 1 })] })], lbs);
	assert.equal(edit[0].sets[0].weight, '132.3');
	edit[0].name = 'Renamed';
	edit[0].sets[1].weight = 135;
	const [built] = buildRoutineExercises(edit, lbs);
	assert.equal(built.sets[0].target_weight_kg, 60);
	assert.ok(Math.abs(built.sets[1].target_weight_kg! - 61.235) < 0.001);
});

test('a number typed back to what the field showed is the stored load again', () => {
	const edit = editExercisesFrom([exercise('a', 0)], lbs);
	const clean = JSON.stringify(exercisesSnapshot(edit));
	edit[0].sets[0].weight = 140;
	assert.notEqual(JSON.stringify(exercisesSnapshot(edit)), clean);
	edit[0].sets[0].weight = 132.3;
	assert.equal(JSON.stringify(exercisesSnapshot(edit)), clean);
	assert.equal(buildRoutineExercises(edit, lbs)[0].sets[0].target_weight_kg, 60);
});

test('a unit preference landing late re-draws the untouched loads and is not an edit', () => {
	const edit = editExercisesFrom(
		[
			exercise('a', 0, {
				progression: 'linear',
				progression_params: { incrementKg: 2.5 },
				sets: [set('s0'), set('s1', { set_index: 1 })],
			}),
		],
		kg,
	);
	const clean = JSON.stringify(exercisesSnapshot(edit));
	reshowWeights(edit, lbs);
	assert.equal(edit[0].sets[0].weight, '132.3');
	assert.equal(edit[0].incrementKg, '5.5');
	assert.equal(JSON.stringify(exercisesSnapshot(edit)), clean);
	edit[0].sets[1].weight = 150;
	reshowWeights(edit, kg);
	assert.equal(edit[0].sets[1].weight, 150, 'a typed load is left as typed');
	assert.equal(edit[0].sets[0].weight, '60');
});

test('an equal rep pair shows as one number, so raising it leaves no backwards range', () => {
	const edit = editExercisesFrom([exercise('a', 0, { sets: [set('s0', { target_reps_max: 5 })] })], kg);
	assert.equal(edit[0].sets[0].repsMax, '');
	edit[0].sets[0].reps = 8;
	const s = buildRoutineExercises(edit, kg)[0].sets[0];
	assert.equal(s.target_reps_min, 8);
	assert.equal(s.target_reps_max, null);
});

test('a share of a max stays until a load is typed', () => {
	const edit = editExercisesFrom(
		[exercise('a', 0, { sets: [set('s0', { target_weight_kg: null, target_percent_1rm: 75 })] })],
		kg,
	);
	assert.equal(percentTarget(edit[0].sets[0]), 75);
	assert.equal(buildRoutineExercises(edit, kg)[0].sets[0].target_percent_1rm, 75);
	edit[0].sets[0].weight = 80;
	const s = buildRoutineExercises(edit, kg)[0].sets[0];
	assert.equal(s.target_weight_kg, 80);
	assert.equal(s.target_percent_1rm, null, 'the table refuses a load and a share together');
});

test('changing the measure drops the old targets, and clearing a field clears it', () => {
	const edit = editExercisesFrom([exercise('a', 0)], kg);
	edit[0].modality = 'time';
	edit[0].sets[0].duration = 30;
	edit[0].sets[0].rest = null;
	const s = buildRoutineExercises(edit, kg)[0].sets[0];
	assert.equal(s.target_duration_s, 30);
	assert.equal(s.target_reps_min, null);
	assert.equal(s.target_weight_kg, null);
	assert.equal(s.rest_s, null);
});

test('a new progression rule starts from its own numbers', () => {
	const edit = editExercisesFrom(
		[exercise('a', 0, { progression: 'five_by_five', progression_params: { incrementKg: 2.5, deloadFactor: 0.8 } })],
		kg,
	);
	edit[0].progression = 'rpe_autoreg';
	edit[0].targetRpe = 8;
	assert.deepEqual(buildRoutineExercises(edit, kg)[0].progression_params, { incrementKg: 2.5, targetRpe: 8 });
});

test('a superset stored with a lift between its members keeps the order it is run in', () => {
	const stored = [
		exercise('a', 0, { superset_group: 4, superset_order: 0 }),
		exercise('b', 1),
		exercise('c', 2, { superset_group: 4, superset_order: 1 }),
	];
	const order = (exs: { exercise_name: string; position: number; superset_group?: number | null; superset_order?: number | null; sets: unknown[] }[]) =>
		expandRoutineSteps({
			title: '',
			exercises: exs.map((e) => ({
				exerciseName: e.exercise_name,
				position: e.position,
				supersetGroup: e.superset_group,
				supersetOrder: e.superset_order,
				sets: e.sets.map((_, i) => ({ setIndex: i, targetRepsMin: 5, targetRepsMax: null, targetWeightKg: null, targetRpe: null })),
			})),
		}).steps.map((s) => s.exerciseName);
	const built = buildRoutineExercises(editExercisesFrom(stored, kg), kg);
	assert.deepEqual(built.map((e) => e.id), ['a', 'c', 'b']);
	assert.deepEqual(order(built), order(stored));
});

test('moving, adding and removing keep the ids of what stays', () => {
	let edit = editExercisesFrom([exercise('a', 0), exercise('b', 1), exercise('c', 2)], kg);
	edit = moveExercise(edit, 2, 0).filter((e) => e.stored?.row.id !== 'b');
	edit.push({ ...emptyExercise(), name: 'New' }, emptyExercise());
	const built = buildRoutineExercises(edit, kg);
	assert.deepEqual(built.map((e) => [e.id, e.position]), [['c', 0], ['a', 1], [null, 2]]);
	assert.deepEqual(built[0].sets.map((s) => s.id), ['c-s0']);
	assert.deepEqual(moveExercise(edit, 0, -1), edit, 'a move past the end is nothing');
});

test('a form that cannot be saved says why', () => {
	assert.equal(routineProblem([emptyExercise()]), 'needExercise');
	const cleared = editExercisesFrom([exercise('a', 0), exercise('b', 1)], kg);
	cleared[0].name = ' ';
	assert.equal(routineProblem(cleared), 'needExerciseName', 'clearing a name is not a delete');
	const range = editExercisesFrom([exercise('a', 0)], kg);
	range[0].sets[0].repsMax = 3;
	assert.equal(routineProblem(range), 'repsRange');
	range[0].modality = 'time';
	assert.equal(routineProblem(range), null, 'a range the measure hides is not judged');
});
