import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	sessionAmount,
	sessionBlockMeta,
	sessionStepLabel,
	sessionStepName,
	type Translate
} from './session_step_label';
import type { SessionStep } from './session_steps';

const t: Translate = (key, params) =>
	params
		? `${key}(${Object.entries(params)
				.map(([k, v]) => `${k}=${v}`)
				.join(',')})`
		: key;

function step(over: Partial<SessionStep> = {}): SessionStep {
	return {
		key: 'i:1',
		itemId: 'i',
		movementName: 'Plank',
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

test('hold, reps and flow steps read with their own wording', () => {
	assert.equal(sessionStepLabel(t, step()), 'session.stepHold(name=Plank,seconds=30)');
	assert.equal(
		sessionStepLabel(t, step({ kind: 'reps', durationS: null, reps: 12 })),
		'session.stepReps(name=Plank,reps=12)'
	);
	assert.equal(
		sessionStepLabel(t, step({ kind: 'flow', durationS: 15 })),
		'session.stepFlow(name=Plank,seconds=15)'
	);
});

test('a per-side step names its side', () => {
	assert.equal(sessionStepName(t, step({ side: 'left' })), 'session.sideLeft(name=Plank)');
	assert.equal(sessionStepName(t, step({ side: 'right' })), 'session.sideRight(name=Plank)');
});

test('an inserted rest reads as Rest; a named rest keeps its name', () => {
	assert.equal(
		sessionStepLabel(t, step({ kind: 'rest', movementName: '', durationS: 15 })),
		'session.stepRest(name=session.rest,seconds=15)'
	);
	assert.equal(
		sessionStepLabel(t, step({ kind: 'rest', movementName: 'Breathe', durationS: 20 })),
		'session.stepRest(name=Breathe,seconds=20)'
	);
});

test('an amount is seconds or reps, and says when it is for each side', () => {
	const item = { kind: 'hold' as const, durationS: 30, reps: null, perSide: false };
	assert.equal(sessionAmount(t, item), 'session.amountSeconds(seconds=30)');
	assert.equal(
		sessionAmount(t, { kind: 'reps', durationS: null, reps: 8, perSide: true }),
		'session.amountEachSide(amount=session.amountReps(n=8))'
	);
	assert.equal(
		sessionAmount(t, { ...item, kind: 'rest', perSide: true }),
		'session.amountSeconds(seconds=30)'
	);
	assert.equal(sessionAmount(t, { ...item, durationS: null }), '');
});

test('a block says its rounds and only the rests it has', () => {
	assert.equal(
		sessionBlockMeta(t, { rounds: 1, restBetweenS: 0, restBetweenRoundsS: 0 }),
		'session.roundCount(n=1)'
	);
	assert.equal(
		sessionBlockMeta(t, { rounds: 2, restBetweenS: 15, restBetweenRoundsS: 60 }),
		'session.roundCount(n=2) · session.metaRest(seconds=15) · session.metaRoundRest(seconds=60)'
	);
});
