import { test } from 'node:test';
import assert from 'node:assert/strict';
import { outlineSession, sessionProgress } from './session_outline';
import type { PacingOutcome } from './session_pacing';
import { expandSessionSteps, type SessionPlanInput, type SessionPlanItemInput } from './session_steps';

function item(
	id: string,
	blockId: string | null,
	position: number,
	extra: Partial<SessionPlanItemInput> = {}
): SessionPlanItemInput {
	return {
		id,
		block_id: blockId,
		position,
		movement_name: id.toUpperCase(),
		kind: 'hold',
		duration_s: 30,
		reps: null,
		per_side: false,
		repeats: 1,
		rest_s: null,
		side_order: 'alternate',
		tempo: null,
		cue: null,
		...extra
	};
}

const warmAndCircuit: SessionPlanInput = {
	blocks: [
		{ id: 'c', position: 1, name: 'Circuit', rounds: 2, rest_between_s: 15, rest_between_rounds_s: 60 },
		{ id: 'w', position: 0, name: ' Warm-up ' }
	],
	items: [
		item('b', 'w', 1, { per_side: true }),
		item('a', 'w', 0),
		item('s', 'c', 0),
		item('p', 'c', 1, { kind: 'reps', duration_s: null, reps: 8 })
	]
};

const done = (actualS: number | null = 30): PacingOutcome => ({ status: 'completed', actualS });
const skip = (actualS: number | null = 0): PacingOutcome => ({ status: 'skipped', actualS });

function run(plan: SessionPlanInput, outcomes: (PacingOutcome | null)[], current: number | null) {
	return sessionProgress(outlineSession(plan), expandSessionSteps(plan).steps, outcomes, current);
}
const statuses = (p: ReturnType<typeof run>) =>
	p.blocks.map((b) => b.movements.map((m) => `${m.id}:${m.status}`));

test('an empty plan has no outline and no progress', () => {
	const empty = { blocks: [{ id: 'b', position: 0, name: 'Empty' }], items: [] };
	assert.deepEqual(outlineSession(empty), []);
	assert.equal(run(empty, [], null).total, 0);
});

test('blocks come in running order with their rounds, rests and own time', () => {
	const outline = outlineSession(warmAndCircuit);
	assert.deepEqual(
		outline.map((b) => [b.id, b.name, b.rounds, b.restBetweenS, b.restBetweenRoundsS, b.seconds]),
		[
			['w', 'Warm-up', 1, 0, 0, 90],
			['c', 'Circuit', 2, 15, 60, 150]
		]
	);
	assert.deepEqual(
		outline.map((b) => b.items.map((i) => i.id)),
		[
			['a', 'b'],
			['s', 'p']
		]
	);
});

test('items in no block come last under a null id', () => {
	const outline = outlineSession({
		blocks: [{ id: 'w', position: 0, name: '' }],
		items: [item('x', null, 0), item('a', 'w', 1)]
	});
	assert.deepEqual(
		outline.map((b) => [b.id, b.name, b.items.map((i) => i.id)]),
		[
			['w', null, ['a']],
			[null, null, ['x']]
		]
	);
});

test('the rest between rounds falls back to the rest between movements', () => {
	const block = (rounds: number, rest_between_rounds_s: number | null) =>
		outlineSession({
			blocks: [{ id: 'c', position: 0, name: null, rounds, rest_between_s: 20, rest_between_rounds_s }],
			items: [item('a', 'c', 0)]
		})[0];
	assert.deepEqual([block(3, null).restBetweenS, block(3, null).restBetweenRoundsS], [0, 20]);
	assert.equal(block(3, 0).restBetweenRoundsS, 0);
	assert.equal(block(1, 45).restBetweenRoundsS, 0);
});

test('a movement is one item: sides and rounds are its steps, rests are not counted', () => {
	const p = run(warmAndCircuit, [], 0);
	assert.equal(p.total, 4);
	assert.deepEqual(
		p.blocks.flatMap((b) => b.movements.map((m) => m.steps.length)),
		[1, 2, 2, 2]
	);
	assert.deepEqual(statuses(p), [
		['a:current', 'b:upcoming'],
		['s:upcoming', 'p:upcoming']
	]);
	assert.equal(p.currentNumber, 1);
	assert.equal(p.notReached, 3);
});

test('completed, skipped and part-way movements each get their own status', () => {
	// steps: a, b left, b right, s1, rest, p1, rest, s2, rest, p2
	const p = run(warmAndCircuit, [skip(), done(), done(20), done(), done(15), done(null)], 7);
	assert.deepEqual(statuses(p), [
		['a:skipped', 'b:done'],
		['s:current', 'p:partial']
	]);
	assert.deepEqual([p.done, p.partial, p.skipped, p.notReached], [1, 1, 1, 0]);
	assert.equal(p.currentNumber, 3);
	const b = p.blocks[0].movements[1];
	assert.deepEqual([b.actualS, b.plannedS], [50, 60]);
});

test('one side done and the other skipped is part-way, not done', () => {
	const p = run({ blocks: [], items: [item('a', null, 0, { per_side: true })] }, [done(), skip(4)], null);
	assert.equal(p.blocks[0].movements[0].status, 'partial');
	assert.equal(p.blocks[0].movements[0].actualS, 34);
});

test('on a rest the current movement is the next one, or the last when none follows', () => {
	assert.equal(run(warmAndCircuit, [], 4).currentNumber, 4);
	assert.equal(run(warmAndCircuit, [], 6).currentNumber, 3);
	const endsOnRest = {
		blocks: [],
		items: [item('a', null, 0), item('r', null, 1, { kind: 'rest' as const, movement_name: '' })]
	};
	const p = run(endsOnRest, [done()], 1);
	assert.equal(p.total, 1);
	assert.equal(p.currentNumber, 1);
});

test('once the run has ended nothing is current and what was left is not reached', () => {
	const p = run(warmAndCircuit, [done(), skip()], null);
	assert.deepEqual(statuses(p), [
		['a:done', 'b:skipped'],
		['s:upcoming', 'p:upcoming']
	]);
	assert.deepEqual([p.currentNumber, p.done, p.skipped, p.notReached], [0, 1, 1, 2]);
});

test('a movement counted in reps has no seconds', () => {
	const p = run(warmAndCircuit, [], null);
	const reps = p.blocks[1].movements[1];
	assert.deepEqual([reps.plannedS, reps.actualS, reps.steps[0].step.reps], [0, 0, 8]);
});

test('a block of rests alone has an outline but no progress row', () => {
	const plan = {
		blocks: [{ id: 'r', position: 0, name: 'Breathe' }],
		items: [item('x', 'r', 0, { kind: 'rest' as const }), item('a', null, 1)]
	};
	assert.equal(outlineSession(plan).length, 2);
	assert.deepEqual(statuses(run(plan, [], 0)), [['a:current']]);
});

test('a movement with repeats is one movement, its rests inside its time', () => {
	const plan: SessionPlanInput = {
		blocks: [{ id: 'b', position: 0, name: 'Core' }],
		items: [item('a', 'b', 0, { duration_s: 10, repeats: 3, rest_s: 10 }), item('c', 'b', 1)]
	};
	const [block] = outlineSession(plan);
	assert.deepEqual(
		[block.items.map((i) => i.id), block.restBetweenS, block.seconds],
		[['a', 'c'], 0, 80]
	);
	const resting = run(plan, [done(10)], 1);
	assert.deepEqual([statuses(resting), resting.total], [[['a:current', 'c:upcoming']], 2]);
	const after = run(plan, [done(10), done(10), done(10), done(10), skip()], 5);
	assert.deepEqual(statuses(after), [['a:partial', 'c:current']]);
	const [first] = after.blocks[0].movements;
	assert.deepEqual([first.completedSteps, first.plannedS, first.actualS], [2, 30, 20]);
});
