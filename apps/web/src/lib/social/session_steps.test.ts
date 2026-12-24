import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import {
	expandSessionSteps,
	computeSessionAdherence,
	type SessionPlanInput,
	type SessionStep,
	type SessionStepResult
} from './session_steps';

// The case table mobile's session_steps_test.dart reads too.
const cases = JSON.parse(
	readFileSync(
		join(dirname(fileURLToPath(import.meta.url)), '../../../../../fixtures/session_steps_cases.json'),
		'utf8'
	)
);

function item(over: Partial<SessionPlanInput['items'][number]> = {}) {
	return {
		id: 'i',
		block_id: null,
		position: 0,
		movement_name: 'Pose',
		kind: 'hold' as const,
		duration_s: 30,
		reps: null,
		per_side: false,
		repeats: 1,
		rest_s: null,
		side_order: 'alternate' as const,
		tempo: null,
		cue: null,
		...over
	};
}

test('block flatten: blocks in position order, items in position order within', () => {
	const plan: SessionPlanInput = {
		blocks: [
			{ id: 'b2', position: 2, name: 'Standing' },
			{ id: 'b1', position: 1, name: 'Warm-up' }
		],
		items: [
			item({ id: 'b2i1', block_id: 'b2', position: 1, movement_name: 'Warrior II', duration_s: 60 }),
			item({ id: 'b1i2', block_id: 'b1', position: 2, movement_name: 'Cat-Cow', duration_s: 20 }),
			item({ id: 'b1i1', block_id: 'b1', position: 1, movement_name: 'Child', duration_s: 30 })
		]
	};
	const out = expandSessionSteps(plan);
	assert.deepEqual(
		out.steps.map((s) => s.movementName),
		['Child', 'Cat-Cow', 'Warrior II']
	);
	assert.deepEqual(
		out.steps.map((s) => s.cumulativeS),
		[30, 50, 110]
	);
	assert.equal(out.totalS, 110);
});

test('per-side split: a per_side item becomes consecutive Left then Right steps', () => {
	const plan: SessionPlanInput = {
		blocks: [],
		items: [item({ id: 'lunge', movement_name: 'Low Lunge', duration_s: 45, per_side: true })]
	};
	const out = expandSessionSteps(plan);
	assert.equal(out.steps.length, 2);
	assert.deepEqual(
		out.steps.map((s) => s.movementName),
		['Low Lunge', 'Low Lunge']
	);
	assert.deepEqual(
		out.steps.map((s) => s.side),
		['left', 'right']
	);
	assert.deepEqual(
		out.steps.map((s) => s.cumulativeS),
		[45, 90]
	);
	assert.equal(out.totalS, 90);
});

test('reps step with no duration contributes 0 to the time estimate', () => {
	const plan: SessionPlanInput = {
		blocks: [],
		items: [
			item({ id: 'hold', movement_name: 'Plank', kind: 'hold', duration_s: 60 }),
			item({
				id: 'roll',
				position: 1,
				movement_name: 'Roll-Up',
				kind: 'reps',
				duration_s: null,
				reps: 10
			}),
			item({ id: 'flow', position: 2, movement_name: 'Vinyasa', kind: 'flow', duration_s: 15 })
		]
	};
	const out = expandSessionSteps(plan);
	assert.deepEqual(
		out.steps.map((s) => s.cumulativeS),
		[60, 60, 75]
	);
	assert.equal(out.steps[1].reps, 10);
	assert.equal(out.steps[1].durationS, null);
	assert.equal(out.totalS, 75);
});

test('empty plan: no blocks, no items -> no steps, zero total', () => {
	const out = expandSessionSteps({ blocks: [], items: [] });
	assert.deepEqual(out.steps, []);
	assert.equal(out.totalS, 0);
});

test('single item: one non-per-side hold -> one step', () => {
	const out = expandSessionSteps({
		blocks: [],
		items: [item({ id: 'savasana', movement_name: 'Savasana', duration_s: 300, cue: 'Soften' })]
	});
	assert.equal(out.steps.length, 1);
	assert.equal(out.steps[0].movementName, 'Savasana');
	assert.equal(out.steps[0].side, null);
	assert.equal(out.steps[0].cue, 'Soften');
	assert.equal(out.steps[0].cumulativeS, 300);
	assert.equal(out.totalS, 300);
});

test('rounds: a block repeats its items, each step carrying round and roundCount', () => {
	const out = expandSessionSteps({
		blocks: [{ id: 'b', position: 0, name: 'Circuit', rounds: 2 }],
		items: [
			item({
				id: 'a',
				block_id: 'b',
				position: 0,
				movement_name: 'Squat',
				duration_s: 45
			}),
			item({
				id: 'c',
				block_id: 'b',
				position: 1,
				movement_name: 'Plank',
				duration_s: 30
			})
		]
	});
	assert.deepEqual(
		out.steps.map((s) => s.movementName),
		['Squat', 'Plank', 'Squat', 'Plank']
	);
	assert.deepEqual(
		out.steps.map((s) => s.round),
		[1, 1, 2, 2]
	);
	assert.deepEqual(
		out.steps.map((s) => s.roundCount),
		[2, 2, 2, 2]
	);
	assert.deepEqual(
		out.steps.map((s) => s.cumulativeS),
		[45, 75, 120, 150]
	);
	assert.equal(out.totalS, 150);
});

test('rests: between items and between rounds, none trailing the block', () => {
	const out = expandSessionSteps({
		blocks: [
			{
				id: 'b',
				position: 0,
				name: 'Circuit',
				rounds: 2,
				rest_between_s: 15,
				rest_between_rounds_s: 60
			}
		],
		items: [
			item({
				id: 'a',
				block_id: 'b',
				position: 0,
				movement_name: 'Squat',
				duration_s: 45
			}),
			item({
				id: 'c',
				block_id: 'b',
				position: 1,
				movement_name: 'Plank',
				duration_s: 30
			})
		]
	});
	assert.deepEqual(
		out.steps.map((s) => s.kind),
		['hold', 'rest', 'hold', 'rest', 'hold', 'rest', 'hold']
	);
	assert.deepEqual(
		out.steps.map((s) => s.durationS),
		[45, 15, 30, 60, 45, 15, 30]
	);
	assert.deepEqual(
		out.steps.map((s) => s.round),
		[1, 1, 1, 1, 2, 2, 2]
	);
	assert.equal(out.steps[1].itemId, 'b:rest');
	assert.equal(out.steps[1].movementName, '');
	assert.equal(out.totalS, 240);
});

test('keys: a 2-round block with rests and a per-side item gives every step a unique key', () => {
	const out = expandSessionSteps({
		blocks: [{ id: 'b', position: 0, name: null, rounds: 2, rest_between_s: 15 }],
		items: [
			item({ id: 'a', block_id: 'b', position: 0, duration_s: 30, per_side: true }),
			item({ id: 'c', block_id: 'b', position: 1, duration_s: 30 }),
			item({ id: 'd', block_id: 'b', position: 2, duration_s: 30 })
		]
	});
	const keys = out.steps.map((s) => s.key);
	assert.equal(new Set(keys).size, keys.length);
	assert.deepEqual(keys, [
		'a:1:left',
		'a:1:right',
		'b:rest:1:0',
		'c:1',
		'b:rest:1:1',
		'd:1',
		'b:rest:1:2',
		'a:2:left',
		'a:2:right',
		'b:rest:2:0',
		'c:2',
		'b:rest:2:1',
		'd:2'
	]);
	assert.ok(new Set(out.steps.map((s) => s.itemId)).size < keys.length);
});

test('rests: rest between rounds falls back to rest between items; 0 means none', () => {
	const fallback = expandSessionSteps({
		blocks: [{ id: 'b', position: 0, name: null, rounds: 2, rest_between_s: 10 }],
		items: [item({ id: 'a', block_id: 'b', duration_s: 20 })]
	});
	assert.deepEqual(
		fallback.steps.map((s) => s.durationS),
		[20, 10, 20]
	);
	const none = expandSessionSteps({
		blocks: [
			{
				id: 'b',
				position: 0,
				name: null,
				rounds: 2,
				rest_between_s: 10,
				rest_between_rounds_s: 0
			}
		],
		items: [item({ id: 'a', block_id: 'b', duration_s: 20 })]
	});
	assert.deepEqual(
		none.steps.map((s) => s.durationS),
		[20, 20]
	);
});

test('rest items: never split, never doubled by an inserted rest; rounds clamp to 1..10', () => {
	const out = expandSessionSteps({
		blocks: [{ id: 'b', position: 0, name: null, rounds: 0, rest_between_s: 15 }],
		items: [
			item({
				id: 'a',
				block_id: 'b',
				position: 0,
				duration_s: 40,
				per_side: true
			}),
			item({
				id: 'r',
				block_id: 'b',
				position: 1,
				movement_name: 'Breathe',
				kind: 'rest',
				duration_s: 30,
				per_side: true
			}),
			item({ id: 'c', block_id: 'b', position: 2, duration_s: 20 })
		]
	});
	assert.deepEqual(
		out.steps.map((s) => [s.itemId, s.side]),
		[
			['a', 'left'],
			['a', 'right'],
			['r', null],
			['c', null]
		]
	);
	assert.equal(out.steps[0].roundCount, 1);
	const capped = expandSessionSteps({
		blocks: [{ id: 'b', position: 0, name: null, rounds: 25 }],
		items: [item({ id: 'a', block_id: 'b', duration_s: 5 })]
	});
	assert.equal(capped.steps.length, 10);
	assert.equal(capped.steps[9].round, 10);
});

function step(over: Partial<SessionStep> = {}): SessionStep {
	return {
		key: 'i:1',
		itemId: 'i',
		movementName: 'Pose',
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

function result(over: Partial<SessionStepResult> = {}): SessionStepResult {
	return {
		itemId: 'i',
		movementName: 'Pose',
		kind: 'hold',
		side: null,
		round: 1,
		targetDurationS: 30,
		actualDurationS: 30,
		status: 'completed',
		...over
	};
}

test('adherence: all steps completed -> completed verdict, pct 1.0', () => {
	const steps = [step({ itemId: 'a' }), step({ itemId: 'b' }), step({ itemId: 'c' })];
	const results = [
		result({ itemId: 'a' }),
		result({ itemId: 'b' }),
		result({ itemId: 'c' })
	];
	const out = computeSessionAdherence(steps, results);
	assert.equal(out.completedSteps, 3);
	assert.equal(out.totalSteps, 3);
	assert.equal(out.adherencePct, 1);
	assert.equal(out.verdict, 'completed');
});

test('adherence: zero completed -> abandoned verdict', () => {
	const steps = [step({ itemId: 'a' }), step({ itemId: 'b' })];
	const results = [
		result({ itemId: 'a', status: 'skipped', actualDurationS: null }),
		result({ itemId: 'b', status: 'skipped', actualDurationS: null })
	];
	const out = computeSessionAdherence(steps, results);
	assert.equal(out.completedSteps, 0);
	assert.equal(out.adherencePct, 0);
	assert.equal(out.verdict, 'abandoned');
});

test('adherence: 80% boundary -> completed verdict', () => {
	const steps = ['a', 'b', 'c', 'd', 'e'].map((id) => step({ itemId: id }));
	const results = [
		result({ itemId: 'a' }),
		result({ itemId: 'b' }),
		result({ itemId: 'c' }),
		result({ itemId: 'd' }),
		result({ itemId: 'e', status: 'skipped', actualDurationS: null })
	];
	const out = computeSessionAdherence(steps, results);
	assert.equal(out.completedSteps, 4);
	assert.equal(out.adherencePct, 0.8);
	assert.equal(out.verdict, 'completed');
});

test('adherence: below 80% -> partial verdict', () => {
	const steps = ['a', 'b', 'c', 'd'].map((id) => step({ itemId: id }));
	const results = [
		result({ itemId: 'a' }),
		result({ itemId: 'b' }),
		result({ itemId: 'c', status: 'skipped', actualDurationS: null }),
		result({ itemId: 'd', status: 'skipped', actualDurationS: null })
	];
	const out = computeSessionAdherence(steps, results);
	assert.equal(out.completedSteps, 2);
	assert.equal(out.adherencePct, 0.5);
	assert.equal(out.verdict, 'partial');
});

test('adherence: a skipped step counts toward total but not completed', () => {
	const steps = [step({ itemId: 'a' }), step({ itemId: 'b' })];
	const results = [
		result({ itemId: 'a' }),
		result({ itemId: 'b', status: 'skipped', actualDurationS: null })
	];
	const out = computeSessionAdherence(steps, results);
	assert.equal(out.totalSteps, 2);
	assert.equal(out.completedSteps, 1);
	assert.equal(out.adherencePct, 0.5);
	assert.equal(out.verdict, 'partial');
});

test('adherence: more completed results than steps clamps to 1.0', () => {
	const steps = [step({ itemId: 'a' }), step({ itemId: 'b' })];
	const results = [
		result({ itemId: 'a' }),
		result({ itemId: 'a' }),
		result({ itemId: 'b' })
	];
	const out = computeSessionAdherence(steps, results);
	assert.equal(out.totalSteps, 2);
	assert.equal(out.completedSteps, 2);
	assert.equal(out.adherencePct, 1);
	assert.equal(out.verdict, 'completed');
});

test('adherence: results with itemIds not matching any step are ignored', () => {
	const steps = [step({ itemId: 'a' }), step({ itemId: 'b' })];
	const results = [
		result({ itemId: 'a' }),
		result({ itemId: 'ghost' }),
		result({ itemId: 'phantom' })
	];
	const out = computeSessionAdherence(steps, results);
	assert.equal(out.totalSteps, 2);
	assert.equal(out.completedSteps, 1);
	assert.equal(out.adherencePct, 0.5);
	assert.equal(out.verdict, 'partial');
});

test('adherence: rest steps and rest results are not counted', () => {
	const steps = [
		step({ itemId: 'a' }),
		step({ itemId: 'b:rest', kind: 'rest', durationS: 15 }),
		step({ itemId: 'c' })
	];
	const results = [
		result({ itemId: 'a' }),
		result({ itemId: 'b:rest', kind: 'rest' }),
		result({ itemId: 'c', status: 'skipped', actualDurationS: null })
	];
	const out = computeSessionAdherence(steps, results);
	assert.equal(out.totalSteps, 2);
	assert.equal(out.completedSteps, 1);
	assert.equal(out.adherencePct, 0.5);
	assert.equal(out.verdict, 'partial');
});

test('a plan saved before items had repeats keeps exactly its old steps', () => {
	assert.ok(cases.unchanged.length > 30);
	for (const c of cases.unchanged) {
		const out = expandSessionSteps(c.plan);
		assert.deepEqual(
			out.steps.map((s) => cases.columns.map((k: keyof SessionStep) => s[k])),
			c.steps
		);
		assert.equal(out.totalS, c.totalS);
		assert.ok(out.steps.every((s) => s.repeat === 1 && s.repeatCount === 1));
	}
});

test("a movement's time and steps: repeats, rests and side switches", () => {
	for (const c of cases.repeats) {
		const out = expandSessionSteps({
			blocks: [],
			items: [item({ id: 'i', ...c.item })]
		});
		assert.deepEqual(
			out.steps.map((s) => [s.key, s.side, s.durationS, s.cumulativeS, s.repeat]),
			c.steps,
			c.name
		);
		assert.equal(out.totalS, c.totalS, c.name);
	}
});

test('repeats: clamped to 1..20, inside a circuit, every key unique', () => {
	const count = (repeats: number) =>
		expandSessionSteps({ blocks: [], items: [item({ repeats })] }).steps.length;
	assert.deepEqual([0, -3, 1, 20, 21].map(count), [1, 1, 1, 20, 20]);

	const out = expandSessionSteps({
		blocks: [{ id: 'b', position: 0, name: null, rounds: 2, rest_between_s: 15 }],
		items: [
			item({ id: 'a', block_id: 'b', position: 0, repeats: 3, rest_s: 10, per_side: true }),
			item({ id: 'c', block_id: 'b', position: 1 })
		]
	});
	const keys = out.steps.map((s) => s.key);
	assert.equal(new Set(keys).size, keys.length);
	assert.deepEqual(
		out.steps.filter((s) => s.kind === 'rest' && s.round === 1).map((s) => s.itemId),
		['a:rest', 'a:rest', 'b:rest', 'b:rest']
	);
	assert.ok(out.steps.every((s) => s.roundCount === 2));
});
