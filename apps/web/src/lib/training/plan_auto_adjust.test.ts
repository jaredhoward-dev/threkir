import { test } from 'node:test';
import assert from 'node:assert/strict';
import { autoAdjustChangesJson, autoAdjustPlan, type AutoAdjustResult } from './plan_auto_adjust';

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
