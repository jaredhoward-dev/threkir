import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { savableSessionItems, sessionRepeatFields, sessionRepeatLine } from './session_plan_items';
import type { Translate } from './session_step_label';
import { expandSessionSteps, type SessionPlanItemInput } from './session_steps';

const t: Translate = (key, params) =>
	params
		? `${key}(${Object.entries(params)
				.map(([k, v]) => `${k}=${v}`)
				.join(',')})`
		: key;

function item(over: Partial<SessionPlanItemInput>): SessionPlanItemInput {
	return {
		id: 'i',
		block_id: null,
		position: 0,
		movement_name: 'Move',
		kind: 'hold',
		duration_s: 10,
		reps: null,
		per_side: false,
		tempo: null,
		cue: null,
		repeats: 1,
		rest_s: null,
		side_order: 'alternate',
		...over
	};
}

test('an unnamed rest is kept; an unnamed move is dropped', () => {
	const rows = [
		{ movement_name: 'Squat', kind: 'hold' as const },
		{ movement_name: '', kind: 'rest' as const },
		{ movement_name: '  ', kind: 'reps' as const },
		{ movement_name: 'Breathe', kind: 'rest' as const }
	];
	assert.deepEqual(
		savableSessionItems(rows).map((r) => r.movement_name),
		['Squat', '', 'Breathe']
	);
});

test('the session plan editor saves through savableSessionItems', () => {
	const source = readFileSync(resolve('src/lib/components/SessionPlanEditor.svelte'), 'utf-8');
	assert.match(source, /const validItems = savableSessionItems\(items\);/);
});

test('the repeat fields save inside the database limits', () => {
	const f = (repeats: number | string | null, rest_s: number | string | null) =>
		sessionRepeatFields({ kind: 'hold', repeats, rest_s, side_order: 'alternate' });
	assert.deepEqual(f(3, '10'), { repeats: 3, rest_s: 10, side_order: 'alternate' });
	assert.deepEqual(f(3, 10), { repeats: 3, rest_s: 10, side_order: 'alternate' });
	assert.equal(f(0, '').repeats, 1);
	assert.equal(f(null, '').repeats, 1);
	assert.equal(f('abc', '').repeats, 1);
	assert.equal(f(2.9, '').repeats, 2);
	assert.equal(f(21, '').repeats, 20);
	assert.equal(f(3, '').rest_s, null);
	assert.equal(f(3, null).rest_s, null);
	assert.equal(f(3, '0').rest_s, null);
	assert.equal(f(3, '-5').rest_s, null);
	assert.equal(f(3, '601').rest_s, 600);
	assert.equal(f(3, '1').rest_s, 1);
});

test('a movement done once has no rest between repeats, and a rest has no repeats', () => {
	assert.deepEqual(
		sessionRepeatFields({ kind: 'hold', repeats: 1, rest_s: '10', side_order: 'halfway' }),
		{ repeats: 1, rest_s: null, side_order: 'halfway' }
	);
	assert.deepEqual(
		sessionRepeatFields({ kind: 'rest', repeats: 3, rest_s: '10', side_order: 'alternate' }),
		{ repeats: 1, rest_s: null, side_order: 'alternate' }
	);
});

test('what the editor loads is what it saves again', () => {
	const stored = { kind: 'hold' as const, repeats: 3, rest_s: 10, side_order: 'halfway' as const };
	const inForm = { ...stored, rest_s: String(stored.rest_s) };
	assert.deepEqual(sessionRepeatFields(inForm), { repeats: 3, rest_s: 10, side_order: 'halfway' });
	const none = { kind: 'reps' as const, repeats: 4, rest_s: null, side_order: 'alternate' as const };
	assert.deepEqual(sessionRepeatFields({ ...none, rest_s: '' }), {
		repeats: 4,
		rest_s: null,
		side_order: 'alternate'
	});
});

test('repeats read in words; a movement done once has no line', () => {
	assert.equal(sessionRepeatLine(t, item({})), '');
	assert.equal(sessionRepeatLine(t, item({ per_side: true, side_order: 'halfway' })), '');
	assert.equal(sessionRepeatLine(t, item({ repeats: 3 })), 'session.repeatTimes(n=3)');
	assert.equal(
		sessionRepeatLine(t, item({ repeats: 3, rest_s: 10 })),
		'session.repeatTimesRest(n=3,seconds=10)'
	);
	assert.equal(
		sessionRepeatLine(t, item({ repeats: 3, per_side: true })),
		'session.repeatTimes(n=3) · session.repeatAlternate'
	);
	assert.equal(
		sessionRepeatLine(t, item({ repeats: 3, rest_s: 10, per_side: true, side_order: 'halfway' })),
		'session.repeatTimesRest(n=3,seconds=10) · session.repeatHalfway'
	);
	assert.equal(sessionRepeatLine(t, item({ kind: 'rest', repeats: 3 })), '');
});

test('the three movements of issue #1690 expand from the saved fields as its table says', () => {
	const saved = (over: Partial<SessionPlanItemInput>, form: { repeats: number; rest_s: string }) =>
		item({ ...over, ...sessionRepeatFields({ kind: 'hold', side_order: 'alternate', ...over, ...form }) });
	const heard = (it: SessionPlanItemInput) =>
		expandSessionSteps({ blocks: [], items: [it] }).steps.map((s) =>
			s.kind === 'rest' ? 'rest' : (s.side ?? 'hold')
		);
	assert.deepEqual(heard(saved({ duration_s: 30, per_side: true }, { repeats: 1, rest_s: '' })), [
		'left',
		'right'
	]);
	assert.deepEqual(heard(saved({}, { repeats: 3, rest_s: '10' })), [
		'hold',
		'rest',
		'hold',
		'rest',
		'hold'
	]);
	assert.deepEqual(heard(saved({ per_side: true }, { repeats: 3, rest_s: '' })), [
		'left',
		'right',
		'left',
		'right',
		'left',
		'right'
	]);
});

test('the editor saves and estimates through sessionRepeatFields', () => {
	const source = readFileSync(resolve('src/lib/components/SessionPlanEditor.svelte'), 'utf-8');
	assert.equal(source.match(/\.\.\.sessionRepeatFields\(it\)/g)?.length, 2);
	assert.match(source, /expandSessionSteps\(expandInput\)\.totalS/);
});
