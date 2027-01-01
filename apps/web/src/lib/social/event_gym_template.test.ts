import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	parseGymTemplate,
	gymTemplateFromInputs,
	workoutDraftFromTemplate,
	setsFromSessionResults,
	workoutDraftFromSession,
	workoutDraftFromRoutine
} from './event_gym_template';
import type { SessionStep, SessionStepResult } from './session_steps';

function step(over: Partial<SessionStep>): SessionStep {
	return {
		key: 'i:1',
		itemId: 'i',
		movementName: 'Move',
		kind: 'hold',
		durationS: 30,
		reps: null,
		tempo: null,
		cue: null,
		side: null,
		cumulativeS: 30,
		round: 1,
		roundCount: 1,
		repeat: 1,
		repeatCount: 1,
		...over
	};
}

test('parseGymTemplate: valid full template', () => {
	assert.deepEqual(parseGymTemplate({ discipline: 'Vinyasa yoga', duration_min: 60 }), {
		discipline: 'Vinyasa yoga',
		duration_min: 60
	});
});

test('parseGymTemplate: null / non-object / array -> null', () => {
	assert.equal(parseGymTemplate(null), null);
	assert.equal(parseGymTemplate(undefined), null);
	assert.equal(parseGymTemplate('yoga'), null);
	assert.equal(parseGymTemplate(42), null);
	assert.equal(parseGymTemplate([1, 2]), null);
});

test('parseGymTemplate: empty object -> null (treated as no template)', () => {
	assert.equal(parseGymTemplate({}), null);
});

test('parseGymTemplate: discipline only', () => {
	assert.deepEqual(parseGymTemplate({ discipline: 'Spin' }), {
		discipline: 'Spin',
		duration_min: null
	});
});

test('parseGymTemplate: duration only', () => {
	assert.deepEqual(parseGymTemplate({ duration_min: 45 }), {
		discipline: null,
		duration_min: 45
	});
});

test('parseGymTemplate: wrong-typed values are dropped', () => {
	// numeric discipline + string duration + blank discipline all coerce to null
	assert.equal(parseGymTemplate({ discipline: 123, duration_min: 'long' }), null);
	assert.equal(parseGymTemplate({ discipline: '   ', duration_min: 0 }), null);
	assert.equal(parseGymTemplate({ discipline: '  ', duration_min: -10 }), null);
	assert.deepEqual(parseGymTemplate({ discipline: '  Pilates ', duration_min: 30.9 }), {
		discipline: 'Pilates',
		duration_min: 30
	});
});

test('gymTemplateFromInputs: both empty -> null', () => {
	assert.equal(gymTemplateFromInputs('', null), null);
	assert.equal(gymTemplateFromInputs('   ', null), null);
	assert.equal(gymTemplateFromInputs(null, undefined), null);
	assert.equal(gymTemplateFromInputs('', 0), null);
});

test('gymTemplateFromInputs: discipline only', () => {
	assert.deepEqual(gymTemplateFromInputs('Strength', null), {
		discipline: 'Strength',
		duration_min: null
	});
});

test('gymTemplateFromInputs: duration only', () => {
	assert.deepEqual(gymTemplateFromInputs('', 50), {
		discipline: null,
		duration_min: 50
	});
});

test('gymTemplateFromInputs: both, trims + floors', () => {
	assert.deepEqual(gymTemplateFromInputs('  Yoga  ', 60.7), {
		discipline: 'Yoga',
		duration_min: 60
	});
});

test('workoutDraftFromTemplate: duration -> seconds, title from discipline', () => {
	assert.deepEqual(workoutDraftFromTemplate({ discipline: 'Spin', duration_min: 45 }, 'Sat ride'), {
		title: 'Spin',
		duration_s: 45 * 60
	});
});

test('workoutDraftFromTemplate: title falls back to event title when no discipline', () => {
	assert.deepEqual(
		workoutDraftFromTemplate({ discipline: null, duration_min: 30 }, 'Morning Strength'),
		{ title: 'Morning Strength', duration_s: 30 * 60 }
	);
});

test('workoutDraftFromTemplate: null template + null title -> empty draft', () => {
	assert.deepEqual(workoutDraftFromTemplate(null, null), { title: null, duration_s: null });
	assert.deepEqual(workoutDraftFromTemplate(null, '  '), { title: null, duration_s: null });
});

test('workoutDraftFromSession: title from discipline when present', () => {
	const draft = workoutDraftFromSession({ steps: [], totalS: 0 }, 'Morning Flow', 'Vinyasa yoga');
	assert.equal(draft.title, 'Vinyasa yoga');
});

test('workoutDraftFromSession: title from planTitle when discipline null', () => {
	const draft = workoutDraftFromSession({ steps: [], totalS: 0 }, 'Morning Flow', null);
	assert.equal(draft.title, 'Morning Flow');
});

test('workoutDraftFromSession: whitespace-only discipline falls back to planTitle', () => {
	const draft = workoutDraftFromSession({ steps: [], totalS: 0 }, 'Morning Flow', '   ');
	assert.equal(draft.title, 'Morning Flow');
});

test('workoutDraftFromSession: duration_s = totalS when > 0', () => {
	const draft = workoutDraftFromSession({ steps: [], totalS: 600 }, 'Flow', 'Yoga');
	assert.equal(draft.duration_s, 600);
});

test('workoutDraftFromSession: duration_s null when totalS 0', () => {
	const draft = workoutDraftFromSession({ steps: [], totalS: 0 }, 'Flow', 'Yoga');
	assert.equal(draft.duration_s, null);
});

test('workoutDraftFromSession: one set per step', () => {
	const expanded = {
		steps: [
			step({ itemId: 'a', movementName: 'Plank', durationS: 30 }),
			step({ itemId: 'b', movementName: 'Bridge', durationS: 45 })
		],
		totalS: 75
	};
	const draft = workoutDraftFromSession(expanded, 'Flow', 'Yoga');
	assert.deepEqual(draft.sets, [
		{ exercise_name: 'Plank', duration_s: 30, reps: null },
		{ exercise_name: 'Bridge', duration_s: 45, reps: null }
	]);
});

test('workoutDraftFromSession: per-side step -> two sets', () => {
	const expanded = {
		steps: [
			step({ itemId: 'a', movementName: 'Lunge', durationS: 30, side: 'left' }),
			step({ itemId: 'a', movementName: 'Lunge', durationS: 30, side: 'right' })
		],
		totalS: 60
	};
	const draft = workoutDraftFromSession(expanded, 'Flow', 'Yoga');
	assert.deepEqual(draft.sets, [
		{ exercise_name: 'Lunge', duration_s: 30, reps: null },
		{ exercise_name: 'Lunge', duration_s: 30, reps: null }
	]);
});

test('workoutDraftFromSession: a rest step logs no set', () => {
	const expanded = {
		steps: [
			step({ itemId: 'a', movementName: 'Squat', durationS: 45 }),
			step({ itemId: 'b:rest', movementName: '', kind: 'rest', durationS: 15 }),
			step({ itemId: 'c', movementName: 'Plank', durationS: 30 })
		],
		totalS: 90
	};
	const draft = workoutDraftFromSession(expanded, 'Flow', 'Yoga');
	assert.deepEqual(draft.sets, [
		{ exercise_name: 'Squat', duration_s: 45, reps: null },
		{ exercise_name: 'Plank', duration_s: 30, reps: null }
	]);
	assert.equal(draft.duration_s, 90);
});

test('workoutDraftFromSession: reps step carries reps, null duration', () => {
	const expanded = {
		steps: [step({ movementName: 'Push-up', kind: 'reps', durationS: null, reps: 12 })],
		totalS: 0
	};
	const draft = workoutDraftFromSession(expanded, 'Flow', 'Yoga');
	assert.deepEqual(draft.sets, [{ exercise_name: 'Push-up', duration_s: null, reps: 12 }]);
});

const ROUTINE = {
	title: 'Lower Body',
	exercises: [
		{
			exerciseName: 'Romanian Deadlift',
			position: 1,
			sets: [{ setIndex: 0, targetRepsMin: 8, targetRepsMax: 10, targetWeightKg: 50, targetRpe: null }]
		},
		{
			exerciseName: 'Back Squat',
			position: 0,
			sets: [
				{ setIndex: 1, targetRepsMin: 5, targetRepsMax: 5, targetWeightKg: 62.5, targetRpe: 8 },
				{ setIndex: 0, targetRepsMin: 5, targetRepsMax: 5, targetWeightKg: 60, targetRpe: 7.5 }
			]
		}
	]
};

test('workoutDraftFromRoutine: title from discipline when present', () => {
	const draft = workoutDraftFromRoutine(ROUTINE, 'Strength 101');
	assert.equal(draft.title, 'Strength 101');
	assert.equal(draft.duration_s, null);
});

test('workoutDraftFromRoutine: whitespace-only discipline falls back to the routine title', () => {
	assert.equal(workoutDraftFromRoutine(ROUTINE, '  ').title, 'Lower Body');
	assert.equal(workoutDraftFromRoutine(ROUTINE, null).title, 'Lower Body');
});

test('workoutDraftFromRoutine: one set per planned set, by position then set index', () => {
	assert.deepEqual(workoutDraftFromRoutine(ROUTINE, null).sets, [
		{ exercise_name: 'Back Squat', reps: 5, weight_kg: 60, rpe: 7.5 },
		{ exercise_name: 'Back Squat', reps: 5, weight_kg: 62.5, rpe: 8 },
		{ exercise_name: 'Romanian Deadlift', reps: 8, weight_kg: 50, rpe: null }
	]);
});

test('workoutDraftFromRoutine: a fractional rep target reads as no reps', () => {
	const draft = workoutDraftFromRoutine(
		{
			title: 'T',
			exercises: [
				{
					exerciseName: 'Plank',
					position: 0,
					sets: [{ setIndex: 0, targetRepsMin: 7.5, targetRepsMax: null, targetWeightKg: null, targetRpe: null }]
				}
			]
		},
		null
	);
	assert.deepEqual(draft.sets, [{ exercise_name: 'Plank', reps: null, weight_kg: null, rpe: null }]);
});

test('workoutDraftFromRoutine: empty routine has no sets; a set-less exercise keeps one blank row', () => {
	assert.deepEqual(workoutDraftFromRoutine({ title: 'Empty', exercises: [] }, null).sets, []);
	const draft = workoutDraftFromRoutine(
		{
			title: 'T',
			exercises: [
				{ exerciseName: '  ', position: 0, sets: [] },
				{ exerciseName: 'Burpee', position: 1, sets: [] }
			]
		},
		null
	);
	assert.deepEqual(draft.sets, [{ exercise_name: 'Burpee', reps: null, weight_kg: null, rpe: null }]);
});

const move = (itemId: string, kind: SessionStep['kind'], durationS: number | null, reps: number | null) =>
	({ itemId, movementName: itemId, kind, durationS, reps }) as SessionStep;

const did = (
	itemId: string,
	kind: SessionStep['kind'],
	status: SessionStepResult['status'],
	actualDurationS: number | null,
	round = 1,
	side: SessionStepResult['side'] = null
): SessionStepResult => ({
	itemId,
	movementName: itemId,
	kind,
	side,
	round,
	targetDurationS: kind === 'reps' ? null : 30,
	actualDurationS,
	status
});

test('setsFromSessionResults: a skipped movement logs no set', () => {
	const steps = [move('Plank', 'hold', 30, null), move('Squat', 'reps', null, 10)];
	assert.deepEqual(
		setsFromSessionResults(steps, [did('Plank', 'hold', 'skipped', 4), did('Squat', 'reps', 'completed', null)]),
		[{ exercise_name: 'Squat', duration_s: null, reps: 10 }]
	);
});

test('setsFromSessionResults: a hold cut short logs the time it was held', () => {
	assert.deepEqual(
		setsFromSessionResults([move('Plank', 'hold', 30, null)], [did('Plank', 'hold', 'completed', 12)]),
		[{ exercise_name: 'Plank', duration_s: 12, reps: null }]
	);
});

test('setsFromSessionResults: a movement partly done logs only its done sides and rounds', () => {
	const steps = [move('Lunge', 'hold', 30, null)];
	const results = [
		did('Lunge', 'hold', 'completed', 30, 1, 'left'),
		did('Lunge', 'hold', 'skipped', 0, 1, 'right'),
		did('Lunge', 'hold', 'completed', 21, 2, 'left')
	];
	assert.deepEqual(
		setsFromSessionResults(steps, results).map((s) => s.duration_s),
		[30, 21]
	);
});

test('setsFromSessionResults: a step never reached and a rest log none', () => {
	const steps = [move('Plank', 'hold', 30, null), move('b:rest', 'rest', 30, null), move('Squat', 'reps', null, 10)];
	const results = [did('Plank', 'hold', 'completed', 30), did('b:rest', 'rest', 'completed', 30)];
	assert.deepEqual(
		setsFromSessionResults(steps, results).map((s) => s.exercise_name),
		['Plank']
	);
});

test('setsFromSessionResults: everything skipped logs nothing', () => {
	const steps = [move('Plank', 'hold', 30, null), move('Squat', 'reps', null, 10)];
	const results = [did('Plank', 'hold', 'skipped', 0), did('Squat', 'reps', 'skipped', null)];
	assert.deepEqual(setsFromSessionResults(steps, results), []);
});
