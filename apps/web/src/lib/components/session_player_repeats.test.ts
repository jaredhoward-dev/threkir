import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

import { outlineSession, sessionProgress } from '../social/session_outline';
import {
	DEFAULT_PACING,
	startPacing,
	tapPacing,
	tickPacing,
	type PacingState,
	type PacingTap
} from '../social/session_pacing';
import type { Translate } from '../social/session_step_label';
import { expandSessionSteps, type SessionPlanInput } from '../social/session_steps';
import { sessionPhaseStatus, sessionPhaseWord, sessionRepeatLine } from './session_phase_line';

/**
 * The web session player on a movement with repeats (issue #1690).
 *
 * The player owns no timing: `SessionRunner.svelte` ticks a clock into
 * `session_pacing` and draws what comes back. So it is driven here the way
 * the component drives it (a 250 ms ticker, taps through `tapPacing`), and the
 * component's side of the bargain is pinned at source level, because a
 * DOM-free unit test cannot mount it.
 */

const t: Translate = (key, params) =>
	params
		? `${key}(${Object.entries(params)
				.map(([k, v]) => `${k}=${v}`)
				.join(',')})`
		: key;

const base = {
	block_id: null,
	kind: 'hold' as const,
	duration_s: 10,
	reps: null,
	tempo: null,
	cue: null
};

function plan(sideOrder: 'alternate' | 'halfway', restS: number | null): SessionPlanInput {
	return {
		blocks: [],
		items: [
			{
				...base,
				id: 'bird',
				position: 0,
				movement_name: 'Bird dog',
				per_side: true,
				repeats: 3,
				rest_s: restS,
				side_order: sideOrder
			},
			{
				...base,
				id: 'plank',
				position: 1,
				movement_name: 'Plank',
				per_side: false,
				repeats: 1,
				rest_s: null,
				side_order: 'alternate'
			}
		]
	};
}

const CONFIG = { ...DEFAULT_PACING, waitBetweenSteps: true };
const TICK_MS = 250;

/** Plays the plan to its end, tapping Start whenever it is asked and `tap`
 *  on every running movement step; returns the item each Start was asked on. */
function play(input: SessionPlanInput, tap: PacingTap | null): { asked: string[]; end: PacingState } {
	const { steps } = expandSessionSteps(input);
	let now = 0;
	let s = startPacing(steps, now, CONFIG);
	const asked: string[] = [];
	const tapped = new Set<number>();
	for (let guard = 0; guard < 4000 && s.phase !== 'done'; guard++) {
		if (s.phase === 'waiting') {
			asked.push(steps[s.index].itemId);
			now += 1000;
			s = tapPacing(s, steps, 'start', now, CONFIG);
			continue;
		}
		now += TICK_MS;
		s = tickPacing(s, steps, now, CONFIG);
		const step = steps[s.index];
		if (
			tap !== null &&
			s.phase === 'running' &&
			step.kind !== 'rest' &&
			!tapped.has(s.index) &&
			now - s.phaseStartMs >= 2000
		) {
			tapped.add(s.index);
			s = tapPacing(s, steps, tap, now, CONFIG);
		}
	}
	assert.equal(s.phase, 'done');
	return { asked, end: s };
}

test('with Wait for me on, Start is asked once for a three-repeat per-side movement and once for the next', () => {
	for (const sideOrder of ['alternate', 'halfway'] as const) {
		for (const restS of [10, null]) {
			for (const tap of [null, 'done', 'skip'] as const) {
				const { asked } = play(plan(sideOrder, restS), tap);
				assert.deepEqual(
					asked,
					['bird', 'plank'],
					`${sideOrder}, rest ${restS}, ${tap ?? 'left to run out'}`
				);
			}
		}
	}
});

test('the player takes every phase from session_pacing and shows Start only while it waits', () => {
	const runner = readFileSync(new URL('./SessionRunner.svelte', import.meta.url), 'utf8');
	const band = readFileSync(new URL('./SessionExecutionBand.svelte', import.meta.url), 'utf8');
	const writes = [...runner.matchAll(/\n\t+pacing = ([^;]+);/g)].map((w) => w[1]);
	assert.ok(writes.length >= 3, 'the pacing writes moved: read them again');
	for (const write of writes) {
		assert.match(write, /^(tickPacing|tapPacing)\(|^\{ \.\.\.pacing, lastTapMs: null \}$/, write);
	}
	const legs = [...runner.matchAll(/\n\t+play\(([^;]+)\);/g)].map((w) => w[1]);
	assert.equal(legs.length, 2, 'a leg is started or ended somewhere new: read it');
	for (const leg of legs) assert.match(leg, /^(beginCatchUp|endCatchUp)\(/, leg);
	assert.match(runner, /waitBetweenSteps: plan\.wait_between_steps/);
	assert.match(band, /const waiting = \$derived\(phase === 'waiting'\);/);
	assert.match(band, /\(waiting \? onStart : onDone\)\(\);/);
	assert.match(band, /\{waiting \? m\('session\.run\.startStep'\) : doneLabel\}/);
});

test('the strip and the summary count a repeated movement once', () => {
	const input = plan('alternate', 10);
	const { steps } = expandSessionSteps(input);
	const outline = outlineSession(input);
	assert.equal(steps.filter((s) => s.itemId === 'bird').length, 6);

	const rest = steps.findIndex((s) => s.kind === 'rest');
	const during = sessionProgress(outline, steps, steps.map(() => null), rest);
	assert.equal(during.total, 2);
	assert.equal(during.currentNumber, 1, 'a rest between repeats is still the first movement');
	assert.deepEqual(
		during.blocks.map((b) => b.movements.map((m) => [m.id, m.steps.length])),
		[[['bird', 6], ['plank', 1]]]
	);

	const { end } = play(input, null);
	const after = sessionProgress(outline, steps, end.outcomes, null);
	assert.deepEqual(
		[after.total, after.done, after.partial, after.skipped, after.notReached],
		[2, 2, 0, 0, 0]
	);
	assert.equal(after.blocks[0].movements[0].plannedS, 60, 'six holds, the rests left out');

	const half = sessionProgress(
		outline,
		steps,
		steps.map((s, i) => (s.itemId === 'bird' && i < 3 ? { status: 'completed', actualS: 10 } : null)),
		null
	);
	assert.deepEqual([half.total, half.done, half.partial], [2, 0, 1], 'some repeats done is one part-done movement');
});

test('the phase is said in words, with the repeat beside it', () => {
	const { steps } = expandSessionSteps(plan('alternate', 10));
	const second = steps.find((s) => s.repeat === 2 && s.kind === 'hold');
	const rest = steps.find((s) => s.kind === 'rest');
	const once = steps[steps.length - 1];
	assert.ok(second && rest);

	assert.equal(sessionPhaseWord(second, 'running', false), 'hold');
	assert.equal(sessionPhaseWord(rest, 'running', false), 'rest');
	assert.equal(sessionPhaseWord(second, 'switching', false), 'switchSides');
	assert.equal(sessionPhaseWord(second, 'lead_in', false), 'getReady');
	assert.equal(sessionPhaseWord(second, 'waiting', false), 'ready');
	assert.equal(sessionPhaseWord(second, 'running', true), 'paused');
	assert.equal(sessionPhaseWord({ ...second, kind: 'flow' }, 'running', false), 'go');

	assert.equal(sessionRepeatLine(t, second, null), 'session.run.repeat(repeat=2,total=3)');
	assert.equal(sessionRepeatLine(t, once, null), '');
});

test('a rest between repeats names the repeat coming next, whichever way the sides go', () => {
	for (const sideOrder of ['alternate', 'halfway'] as const) {
		const { steps } = expandSessionSteps(plan(sideOrder, 10));
		const said = steps.flatMap((s, i) => (s.kind === 'rest' ? [sessionRepeatLine(t, s, steps[i + 1])] : []));
		const each = [2, 3].map((n) => `session.run.then(step=session.run.repeat(repeat=${n},total=3))`);
		assert.deepEqual(said, sideOrder === 'alternate' ? each : [...each, ...each], sideOrder);
	}
	const { steps } = expandSessionSteps(plan('alternate', 10));
	assert.equal(sessionRepeatLine(t, { kind: 'rest', repeat: 1, repeatCount: 1 }, steps[0]), '', 'a rest of its own');
});

test('a screen reader hears each hold, rest and switch of a repeating movement with its repeat', () => {
	const { steps } = expandSessionSteps(plan('alternate', 10));
	const second = steps.find((s) => s.repeat === 2 && s.kind === 'hold');
	const rest = steps.find((s) => s.kind === 'rest');
	const once = steps[steps.length - 1];
	assert.ok(second && rest);
	const repeat = 'session.run.repeat(repeat=2,total=3)';

	assert.equal(sessionPhaseStatus(t, second, null, 'running'), `session.run.hold, ${repeat}`);
	assert.equal(sessionPhaseStatus(t, second, null, 'switching'), `session.run.switchSides, ${repeat}`);
	assert.equal(sessionPhaseStatus(t, second, null, 'lead_in'), `session.run.getReady, ${repeat}`);
	assert.equal(
		sessionPhaseStatus(t, rest, second, 'running'),
		`session.rest, session.run.then(step=${repeat})`
	);
	assert.equal(sessionPhaseStatus(t, second, null, 'waiting'), '');

	assert.equal(sessionPhaseStatus(t, once, null, 'lead_in'), 'session.run.getReady');
	assert.equal(sessionPhaseStatus(t, once, null, 'running'), '', 'a movement done once stays quiet');
	assert.equal(sessionPhaseStatus(t, null, null, 'done'), '');
	assert.equal(sessionPhaseStatus(t, once, null, null), '');
});
