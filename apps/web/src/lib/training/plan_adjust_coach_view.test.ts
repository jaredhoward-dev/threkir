import { test } from 'node:test';
import assert from 'node:assert/strict';

import {
	COACH_ADJUSTMENT_LIMIT,
	coachAdjustmentViews,
	coachCardState,
	coachSeesAdjustments,
} from './plan_adjust_coach_view';
import type { AdjustmentRow } from './plan_adjust_view';

function state(date: string, kind: string, m: number | null) {
	return { scheduled_date: date, kind, target_distance_m: m };
}

function change(id: string, before: ReturnType<typeof state>, after: ReturnType<typeof state>) {
	return { workout_id: id, reason: 'reduce_after_gap', before, after, restore: {} };
}

function row(over: Partial<AdjustmentRow> = {}): AdjustmentRow {
	return {
		id: 'a1',
		trigger: 'missed_days',
		week_index: 0,
		occurrence_key: 'k1',
		changes: [change('w1', state('2026-03-21', 'easy', 6000), state('2026-03-21', 'easy', 5000))],
		created_at: '2026-03-20T08:00:00Z',
		reverted_at: null,
		...over,
	};
}

const TWO = [
	change('w1', state('2026-03-21', 'easy', 6000), state('2026-03-21', 'easy', 5000)),
	change('w2', state('2026-03-22', 'easy', 6000), state('2026-03-22', 'easy', 5000)),
];

const COACH = 'coach-1';
const RUNNER = 'runner-1';

test('coachSeesAdjustments: the coach the plan names, on the runner\'s plan', () => {
	assert.equal(coachSeesAdjustments(COACH, { user_id: RUNNER, is_template: false, assigned_by_coach_id: COACH }), true);
});

test('coachSeesAdjustments: not the runner, another coach, a template, a self-made plan or a signed-out viewer', () => {
	assert.equal(coachSeesAdjustments(RUNNER, { user_id: RUNNER, assigned_by_coach_id: COACH }), false);
	assert.equal(coachSeesAdjustments('coach-2', { user_id: RUNNER, assigned_by_coach_id: COACH }), false);
	assert.equal(coachSeesAdjustments(COACH, { user_id: RUNNER, is_template: true, assigned_by_coach_id: COACH }), false);
	assert.equal(coachSeesAdjustments(COACH, { user_id: RUNNER, assigned_by_coach_id: null }), false);
	assert.equal(coachSeesAdjustments(COACH, { user_id: COACH, assigned_by_coach_id: COACH }), false);
	assert.equal(coachSeesAdjustments(null, { user_id: RUNNER, assigned_by_coach_id: COACH }), false);
	assert.equal(coachSeesAdjustments(COACH, null), false);
});

test('coachAdjustmentViews: newest first, with each adjustment\'s lines', () => {
	const views = coachAdjustmentViews([
		row({ id: 'old', created_at: '2026-03-10T08:00:00Z' }),
		row({
			id: 'new',
			trigger: 'missed_session',
			created_at: '2026-03-20T08:00:00Z',
			changes: [
				change('w2', state('2026-03-24', 'easy', 6000), state('2026-03-24', 'tempo', 6000)),
				change('w1', state('2026-03-22', 'tempo', 6000), state('2026-03-22', 'easy', 6000)),
			],
		}),
	]);
	assert.deepEqual(views.map((v) => v.id), ['new', 'old']);
	assert.equal(views[0].trigger, 'missed_session');
	assert.deepEqual(views[0].lines.map((l) => l.workoutId), ['w1', 'w2']);
	assert.equal(views[0].lines[0].after.kind, 'easy');
	assert.equal(views[1].lines[0].after.targetDistanceM, 5000);
});

test('coachAdjustmentViews: a reverted adjustment stays, with what went back', () => {
	const views = coachAdjustmentViews([
		row({ id: 'all', reverted_at: '2026-03-20T09:00:00Z', restored_count: 2, changes: TWO }),
		row({ id: 'none', reverted_at: '2026-03-20T09:00:00Z', restored_count: 0, changes: TWO, created_at: '2026-03-19T08:00:00Z' }),
		row({ id: 'some', reverted_at: '2026-03-20T09:00:00Z', restored_count: 1, changes: TWO, created_at: '2026-03-18T08:00:00Z' }),
		row({ id: 'old', reverted_at: '2026-03-20T09:00:00Z', restored_count: null, changes: TWO, created_at: '2026-03-17T08:00:00Z' }),
		row({ id: 'live', restored_count: null, created_at: '2026-03-16T08:00:00Z' }),
	]);
	assert.deepEqual(
		views.map((v) => [v.id, v.revert]),
		[
			['all', { outcome: 'all', restored: 2, total: 2 }],
			['none', { outcome: 'none', restored: 0, total: 2 }],
			['some', { outcome: 'some', restored: 1, total: 2 }],
			['old', { outcome: 'unknown', restored: 0, total: 2 }],
			['live', null],
		],
	);
});

test('coachAdjustmentViews: a row it cannot read is left out', () => {
	const views = coachAdjustmentViews([
		row({ id: 'trigger', trigger: 'something_new' }),
		row({ id: 'date', created_at: 'not a date' }),
		row({ id: 'shape', changes: { not: 'a list' } }),
		row({ id: 'same', changes: [change('w1', state('2026-03-21', 'easy', 6000), state('2026-03-21', 'easy', 6000))] }),
		row({ id: 'good' }),
	]);
	assert.deepEqual(views.map((v) => v.id), ['good']);
});

test('coachAdjustmentViews: a stored row that changed nothing is not an adjustment, nor an undo', () => {
	const same = state('2026-03-21', 'easy', 3000);
	assert.deepEqual(
		coachAdjustmentViews([
			row({ changes: [change('w1', same, { ...same })], reverted_at: '2026-03-20T08:00:00Z', restored_count: 0 }),
		]),
		[],
	);
});

test('coachAdjustmentViews: capped at the limit, keeping the newest', () => {
	const rows = Array.from({ length: COACH_ADJUSTMENT_LIMIT + 3 }, (_, i) =>
		row({ id: `a${String(i).padStart(2, '0')}`, created_at: `2026-03-${String(i + 1).padStart(2, '0')}T08:00:00Z` }),
	);
	const views = coachAdjustmentViews(rows);
	assert.equal(views.length, COACH_ADJUSTMENT_LIMIT);
	assert.equal(views[0].id, 'a12');
	assert.equal(views.at(-1)?.id, 'a03');
	assert.deepEqual(coachAdjustmentViews(rows, 0), []);
});

test('coachAdjustmentViews: equal times order by id, so the list is stable', () => {
	const views = coachAdjustmentViews([row({ id: 'b' }), row({ id: 'a' })]);
	assert.deepEqual(views.map((v) => v.id), ['a', 'b']);
});

test('coachCardState: a failed read is never "none"', () => {
	assert.equal(coachCardState({ loading: false, failed: true, loaded: true, count: 0 }), 'failed');
	assert.equal(coachCardState({ loading: false, failed: true, loaded: false, count: 0 }), 'failed');
	assert.equal(coachCardState({ loading: false, failed: true, loaded: true, count: 2 }), 'failed');
});

test('coachCardState: loading until the first read, then the list or none', () => {
	assert.equal(coachCardState({ loading: true, failed: false, loaded: false, count: 0 }), 'loading');
	assert.equal(coachCardState({ loading: false, failed: false, loaded: false, count: 0 }), 'loading');
	assert.equal(coachCardState({ loading: false, failed: false, loaded: true, count: 0 }), 'none');
	assert.equal(coachCardState({ loading: false, failed: false, loaded: true, count: 3 }), 'list');
});

test('coachCardState: a re-read keeps the list on screen and does not flash "none"', () => {
	assert.equal(coachCardState({ loading: true, failed: false, loaded: true, count: 3 }), 'list');
	assert.equal(coachCardState({ loading: true, failed: false, loaded: true, count: 0 }), 'loading');
});
