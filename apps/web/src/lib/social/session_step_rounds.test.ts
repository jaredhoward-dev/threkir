import { test } from 'node:test';
import assert from 'node:assert/strict';
import { groupSessionStepsByRound } from './session_step_rounds';
import { expandSessionSteps, type SessionPlanItemInput } from './session_steps';

function item(id: string, blockId: string | null, position: number, name: string): SessionPlanItemInput {
	return {
		id,
		block_id: blockId,
		position,
		movement_name: name,
		kind: 'reps',
		duration_s: null,
		reps: 10,
		per_side: false,
		repeats: 1,
		rest_s: null,
		side_order: 'alternate',
		tempo: null,
		cue: null
	};
}

const summary = (plan: Parameters<typeof expandSessionSteps>[0]) =>
	groupSessionStepsByRound(expandSessionSteps(plan).steps).map((g) => ({
		round: g.round,
		roundCount: g.roundCount,
		showHeading: g.showHeading,
		keys: g.steps.map((s) => s.key)
	}));

test('an empty plan has no groups', () => {
	assert.deepEqual(groupSessionStepsByRound([]), []);
});

test('a plan without rounds is one group with no heading', () => {
	const groups = summary({
		blocks: [{ id: 'b1', position: 0, name: 'Warm-up' }, { id: 'b2', position: 1, name: 'Main' }],
		items: [item('a', 'b1', 0, 'Squat'), item('b', 'b2', 0, 'Lunge'), item('c', null, 0, 'Plank')]
	});
	assert.deepEqual(groups, [
		{ round: 1, roundCount: 1, showHeading: false, keys: ['a:1', 'b:1', 'c:1'] }
	]);
});

test('a repeating block gives one headed group per round, rests in the round they follow', () => {
	const groups = summary({
		blocks: [{ id: 'b1', position: 0, name: 'Circuit', rounds: 2, rest_between_s: 30 }],
		items: [item('a', 'b1', 0, 'Squat'), item('b', 'b1', 1, 'Lunge')]
	});
	assert.deepEqual(groups, [
		{ round: 1, roundCount: 2, showHeading: true, keys: ['a:1', 'b1:rest:1:0', 'b:1', 'b1:rest:1:1'] },
		{ round: 2, roundCount: 2, showHeading: true, keys: ['a:2', 'b1:rest:2:0', 'b:2'] }
	]);
});

test('single-round blocks around a repeating one stay unheaded', () => {
	const groups = summary({
		blocks: [
			{ id: 'w', position: 0, name: 'Warm-up' },
			{ id: 'c', position: 1, name: 'Circuit', rounds: 2 },
			{ id: 'd', position: 2, name: 'Cool-down' }
		],
		items: [item('a', 'w', 0, 'Walk'), item('b', 'c', 0, 'Squat'), item('e', 'd', 0, 'Stretch')]
	});
	assert.deepEqual(groups, [
		{ round: 1, roundCount: 1, showHeading: false, keys: ['a:1'] },
		{ round: 1, roundCount: 2, showHeading: true, keys: ['b:1'] },
		{ round: 2, roundCount: 2, showHeading: true, keys: ['b:2'] },
		{ round: 1, roundCount: 1, showHeading: false, keys: ['e:1'] }
	]);
});

test('two repeating blocks in a row split at the block boundary', () => {
	const groups = summary({
		blocks: [
			{ id: 'x', position: 0, name: 'A', rounds: 2 },
			{ id: 'y', position: 1, name: 'B', rounds: 2 }
		],
		items: [item('a', 'x', 0, 'Squat'), item('b', 'y', 0, 'Lunge')]
	});
	assert.deepEqual(
		groups.map((g) => g.keys),
		[['a:1'], ['a:2'], ['b:1'], ['b:2']]
	);
});

test('each group keys on its first step', () => {
	const steps = expandSessionSteps({
		blocks: [{ id: 'b1', position: 0, name: null, rounds: 3 }],
		items: [item('a', 'b1', 0, 'Squat')]
	}).steps;
	assert.deepEqual(
		groupSessionStepsByRound(steps).map((g) => g.key),
		['a:1', 'a:2', 'a:3']
	);
});
