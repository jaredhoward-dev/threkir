import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	DEFAULT_PACING,
	pacingRemainingS,
	startPacing,
	tapPacing,
	tickPacing,
	type PacingConfig,
	type PacingStep
} from './session_pacing';
import { expandSessionSteps } from './session_steps';

function step(over: Partial<PacingStep> = {}): PacingStep {
	return { kind: 'hold', durationS: 30, side: null, itemId: 'a', round: 1, ...over };
}

const WAIT: PacingConfig = DEFAULT_PACING;
const AUTO: PacingConfig = { ...DEFAULT_PACING, waitBetweenSteps: false };

test('the first timed step waits for Start when waitBetweenSteps', () => {
	const s = startPacing([step()], 0, WAIT);
	assert.equal(s.phase, 'waiting');
	assert.equal(pacingRemainingS(s, [step()], 5000, WAIT), null);
	assert.equal(tickPacing(s, [step()], 60_000, WAIT).phase, 'waiting');
});

test('the first timed step leads in when waitBetweenSteps is off', () => {
	const steps = [step()];
	const s = startPacing(steps, 0, AUTO);
	assert.equal(s.phase, 'lead_in');
	assert.equal(pacingRemainingS(s, steps, 0, AUTO), 3);
	assert.equal(pacingRemainingS(s, steps, 2100, AUTO), 1);
});

test('Start runs a 3 s lead-in, then the step clock', () => {
	const steps = [step({ durationS: 10 })];
	let s = tapPacing(startPacing(steps, 0, WAIT), steps, 'start', 1000, WAIT);
	assert.equal(s.phase, 'lead_in');
	s = tickPacing(s, steps, 4000, WAIT);
	assert.equal(s.phase, 'running');
	assert.equal(s.phaseStartMs, 4000);
	assert.equal(pacingRemainingS(s, steps, 4000, WAIT), 10);
});

test('a phase ends at its boundary, not at the late tick', () => {
	const steps = [step({ durationS: 10 }), step({ itemId: 'b', durationS: 10 })];
	let s = startPacing(steps, 0, AUTO);
	s = tickPacing(s, steps, 13_500, AUTO);
	assert.equal(s.index, 1);
	assert.equal(s.phase, 'lead_in');
	assert.equal(s.phaseStartMs, 13_000);
	assert.deepEqual(s.outcomes[0], { status: 'completed', actualS: 10 });
});

test('a timed step that ends waits on the next step when waitBetweenSteps', () => {
	const steps = [step({ durationS: 5 }), step({ itemId: 'b' })];
	let s = tapPacing(startPacing(steps, 0, WAIT), steps, 'start', 0, WAIT);
	s = tickPacing(s, steps, 8000, WAIT);
	assert.equal(s.index, 1);
	assert.equal(s.phase, 'waiting');
});

test('the right side of a per-side item gets a switch pause, not a wait', () => {
	const steps = [step({ durationS: 5, side: 'left' }), step({ durationS: 5, side: 'right' })];
	let s = tapPacing(startPacing(steps, 0, WAIT), steps, 'start', 0, WAIT);
	s = tickPacing(s, steps, 8000, WAIT);
	assert.equal(s.phase, 'switching');
	assert.equal(pacingRemainingS(s, steps, 9000, WAIT), 2);
	s = tickPacing(s, steps, 11_000, WAIT);
	assert.equal(s.phase, 'running');
	assert.equal(pacingRemainingS(s, steps, 11_000, WAIT), 5);
});

test('a switch pause of 0 goes straight to the right side', () => {
	const cfg = { ...WAIT, switchS: 0 };
	const steps = [step({ durationS: 5, side: 'left' }), step({ durationS: 5, side: 'right' })];
	let s = tapPacing(startPacing(steps, 0, cfg), steps, 'start', 0, cfg);
	s = tickPacing(s, steps, 8000, cfg);
	assert.equal(s.phase, 'running');
	assert.equal(s.phaseStartMs, 8000);
});

test('rest and reps steps run at once, and a reps step has no deadline', () => {
	const steps = [step({ kind: 'rest', durationS: 5 }), step({ kind: 'reps', durationS: null })];
	let s = startPacing(steps, 0, WAIT);
	assert.equal(s.phase, 'running');
	s = tickPacing(s, steps, 5000, WAIT);
	assert.equal(s.index, 1);
	assert.equal(s.phase, 'running');
	assert.equal(pacingRemainingS(s, steps, 600_000, WAIT), null);
	assert.equal(tickPacing(s, steps, 600_000, WAIT).index, 1);
});

test('a second tap within the guard window is ignored', () => {
	const steps = [step()];
	let s = tapPacing(startPacing(steps, 0, WAIT), steps, 'start', 1000, WAIT);
	s = tapPacing(s, steps, 'pause', 1500, WAIT);
	assert.equal(s.phase, 'lead_in');
	s = tapPacing(s, steps, 'pause', 1700, WAIT);
	assert.equal(s.phase, 'paused');
});

test('a Done right after a step becomes current is ignored, and so is a Pause after a Done', () => {
	const steps = [step({ kind: 'reps', durationS: null }), step({ itemId: 'b' }), step({ itemId: 'c' })];
	let s = tapPacing(startPacing(steps, 0, AUTO), steps, 'done', 1000, AUTO);
	assert.equal(s.index, 1);
	s = tapPacing(s, steps, 'pause', 1200, AUTO);
	assert.equal(s.phase, 'lead_in');
	s = tapPacing(s, steps, 'done', 1300, AUTO);
	assert.equal(s.index, 1);
	assert.equal(s.outcomes[1], null);
	s = tapPacing(s, steps, 'done', 1800, AUTO);
	assert.equal(s.index, 2);
	assert.deepEqual(s.outcomes[1], { status: 'skipped', actualS: 0 });
});

test('a double-tapped Skip skips one step, and quick deliberate Skips all count', () => {
	const steps = ['a', 'b', 'c'].map((itemId) => step({ kind: 'reps', durationS: null, itemId }));
	let s = tapPacing(startPacing(steps, 0, AUTO), steps, 'skip', 100, AUTO);
	assert.equal(s.index, 1);
	s = tapPacing(s, steps, 'skip', 399, AUTO);
	assert.equal(s.index, 1);
	assert.equal(s.outcomes[1], null);
	s = tapPacing(s, steps, 'skip', 400, AUTO);
	assert.equal(s.index, 2);
});

test('a Done just after a step ends on its own lands on nothing', () => {
	const cfg = { ...AUTO, leadInS: 0 };
	const steps = [step({ durationS: 5 }), step({ itemId: 'b' })];
	let s = tapPacing(startPacing(steps, 0, cfg), steps, 'done', 5300, cfg);
	assert.equal(s.index, 1);
	assert.deepEqual(s.outcomes[0], { status: 'completed', actualS: 5 });
	assert.equal(s.outcomes[1], null);
	s = tapPacing(s, steps, 'done', 5800, cfg);
	assert.deepEqual(s.outcomes[1], { status: 'completed', actualS: 1 });
});

test('Done on a timed step whose clock never ran records skipped', () => {
	const one = [step()];
	let s = tapPacing(startPacing(one, 0, WAIT), one, 'done', 1000, WAIT);
	assert.deepEqual(s.outcomes[0], { status: 'skipped', actualS: 0 });
	s = tapPacing(startPacing(one, 0, AUTO), one, 'done', 1000, AUTO);
	assert.deepEqual(s.outcomes[0], { status: 'skipped', actualS: 0 });
	const sides = [step({ durationS: 5, side: 'left' }), step({ durationS: 5, side: 'right' })];
	s = tapPacing(startPacing(sides, 0, WAIT), sides, 'start', 0, WAIT);
	s = tickPacing(s, sides, 8500, WAIT);
	assert.equal(s.phase, 'switching');
	s = tapPacing(s, sides, 'done', 9000, WAIT);
	assert.deepEqual(s.outcomes[0], { status: 'completed', actualS: 5 });
	assert.deepEqual(s.outcomes[1], { status: 'skipped', actualS: 0 });
});

test('pause freezes the clock and resume picks it up', () => {
	const steps = [step({ durationS: 10 })];
	let s = startPacing(steps, 0, { ...AUTO, leadInS: 0 });
	const cfg = { ...AUTO, leadInS: 0 };
	s = tapPacing(s, steps, 'pause', 4000, cfg);
	assert.equal(s.phase, 'paused');
	assert.equal(pacingRemainingS(s, steps, 50_000, cfg), 6);
	s = tapPacing(s, steps, 'pause', 50_000, cfg);
	assert.equal(s.phase, 'running');
	assert.equal(pacingRemainingS(s, steps, 50_000, cfg), 6);
	s = tickPacing(s, steps, 56_000, cfg);
	assert.equal(s.phase, 'done');
});

test('waiting and a reps step cannot be paused', () => {
	const steps = [step()];
	const s = tapPacing(startPacing(steps, 0, WAIT), steps, 'pause', 1000, WAIT);
	assert.equal(s.phase, 'waiting');
	const reps = [step({ kind: 'reps', durationS: null })];
	assert.equal(tapPacing(startPacing(reps, 0, WAIT), reps, 'pause', 1000, WAIT).phase, 'running');
});

test('Skip records skipped, never completed, and leads in the next step', () => {
	const steps = [step({ durationS: 10 }), step({ itemId: 'b' })];
	let s = startPacing(steps, 0, { ...AUTO, leadInS: 0 });
	s = tapPacing(s, steps, 'skip', 4000, AUTO);
	assert.deepEqual(s.outcomes[0], { status: 'skipped', actualS: 4 });
	assert.equal(s.index, 1);
	assert.equal(s.phase, 'lead_in');
});

test('Done records completed with the seconds actually run', () => {
	const steps = [step({ durationS: 30 }), step({ kind: 'reps', durationS: null, itemId: 'b' })];
	let s = startPacing(steps, 0, { ...AUTO, leadInS: 0 });
	s = tapPacing(s, steps, 'done', 12_400, AUTO);
	assert.deepEqual(s.outcomes[0], { status: 'completed', actualS: 12 });
	s = tapPacing(s, steps, 'done', 20_000, AUTO);
	assert.deepEqual(s.outcomes[1], { status: 'completed', actualS: null });
	assert.equal(s.phase, 'done');
});

test('Back past the threshold restarts the current step', () => {
	const steps = [step({ itemId: 'a' }), step({ itemId: 'b' })];
	let s = tapPacing(startPacing(steps, 0, AUTO), steps, 'skip', 1000, AUTO);
	s = tickPacing(s, steps, 9000, AUTO);
	assert.equal(s.phase, 'running');
	s = tapPacing(s, steps, 'back', 9000, AUTO);
	assert.equal(s.index, 1);
	assert.equal(s.phase, 'lead_in');
	assert.equal(s.phaseStartMs, 9000);
	assert.deepEqual(s.outcomes[0], { status: 'skipped', actualS: 0 });
});

test('Back at the start of a step goes to the previous one and clears its outcome', () => {
	const steps = [step({ itemId: 'a' }), step({ itemId: 'b' })];
	let s = tapPacing(startPacing(steps, 0, AUTO), steps, 'skip', 1000, AUTO);
	s = tapPacing(s, steps, 'back', 2000, AUTO);
	assert.equal(s.index, 0);
	assert.equal(s.phase, 'lead_in');
	assert.equal(s.outcomes[0], null);
});

test('Back on the first step restarts it', () => {
	const steps = [step()];
	const s = tapPacing(startPacing(steps, 0, WAIT), steps, 'back', 1000, WAIT);
	assert.equal(s.index, 0);
	assert.equal(s.phase, 'lead_in');
});

test('Restart puts the current step back to its lead-in', () => {
	const steps = [step({ durationS: 30 })];
	let s = startPacing(steps, 0, { ...AUTO, leadInS: 0 });
	s = tapPacing(s, steps, 'restart', 20_000, AUTO);
	assert.equal(s.phase, 'lead_in');
	assert.equal(s.phaseStartMs, 20_000);
	assert.equal(s.outcomes[0], null);
});

test('the next movement waits for Start however it is reached', () => {
	const steps = [step({ durationS: 5 }), step({ itemId: 'b' })];
	const running = tickPacing(tapPacing(startPacing(steps, 0, WAIT), steps, 'start', 0, WAIT), steps, 4000, WAIT);
	assert.equal(running.phase, 'running');
	assert.equal(tickPacing(running, steps, 8000, WAIT).phase, 'waiting');
	for (const tap of ['skip', 'done'] as const) {
		const s = tapPacing(running, steps, tap, 5000, WAIT);
		assert.equal(s.index, 1);
		assert.equal(s.phase, 'waiting', tap);
	}
	const unstarted = tapPacing(startPacing(steps, 0, WAIT), steps, 'skip', 1000, WAIT);
	assert.equal(unstarted.phase, 'waiting');
	const back = tapPacing(unstarted, steps, 'back', 3000, WAIT);
	assert.equal(back.index, 0);
	assert.equal(back.phase, 'waiting');
});

test('a rest starts by itself and the movement after it waits, skipped or not', () => {
	const steps = [step({ durationS: 5 }), step({ kind: 'rest', durationS: 10, itemId: 'r' }), step({ itemId: 'b' })];
	const resting = tapPacing(startPacing(steps, 0, WAIT), steps, 'skip', 1000, WAIT);
	assert.equal(resting.index, 1);
	assert.equal(resting.phase, 'running');
	assert.equal(tickPacing(resting, steps, 11_000, WAIT).phase, 'waiting');
	for (const tap of ['skip', 'done'] as const) {
		const s = tapPacing(resting, steps, tap, 3000, WAIT);
		assert.equal(s.index, 2);
		assert.equal(s.phase, 'waiting', tap);
	}
});

test('skipping the left side goes to the switch pause', () => {
	const steps = [step({ side: 'left' }), step({ side: 'right' })];
	const s = tapPacing(startPacing(steps, 0, WAIT), steps, 'skip', 1000, WAIT);
	assert.equal(s.index, 1);
	assert.equal(s.phase, 'switching');
});

test('Restart leads in again without a wait', () => {
	const steps = [step()];
	const s = tickPacing(tapPacing(startPacing(steps, 0, WAIT), steps, 'start', 0, WAIT), steps, 9000, WAIT);
	assert.equal(tapPacing(s, steps, 'restart', 9000, WAIT).phase, 'lead_in');
});

test('hold 10, rest 10, repeat runs through on one Start', () => {
	const rest = step({ kind: 'rest', durationS: 10, itemId: 'r' });
	const hold = (round: number) => step({ durationS: 10, round });
	const steps = [hold(1), rest, hold(2), rest, hold(3), step({ itemId: 'b' })];
	let s = tapPacing(startPacing(steps, 0, WAIT), steps, 'start', 0, WAIT);
	s = tickPacing(s, steps, 13_000, WAIT);
	assert.deepEqual([s.index, s.phase], [1, 'running']);
	const early = tapPacing(s, steps, 'skip', 15_000, WAIT);
	assert.deepEqual([early.index, early.phase], [2, 'lead_in']);
	s = tickPacing(s, steps, 23_000, WAIT);
	assert.deepEqual([s.index, s.phase], [2, 'running']);
	s = tickPacing(s, steps, 53_000, WAIT);
	assert.deepEqual([s.index, s.phase], [5, 'waiting']);
});

test('a per-side repeat switches sides in both directions with no wait', () => {
	const side = (which: 'left' | 'right', round: number) => step({ durationS: 10, side: which, round });
	const steps = [side('left', 1), side('right', 1), side('left', 2), side('right', 2)];
	let s = tapPacing(startPacing(steps, 0, WAIT), steps, 'start', 0, WAIT);
	s = tickPacing(s, steps, 13_000, WAIT);
	assert.deepEqual([s.index, s.phase], [1, 'switching']);
	s = tickPacing(s, steps, 26_000, WAIT);
	assert.deepEqual([s.index, s.phase], [2, 'switching']);
	assert.equal(tickPacing(s, steps, 52_000, WAIT).phase, 'done');
});

test('a movement with repeats plays through on one Start, for as long as its estimate', () => {
	const base = {
		block_id: null,
		movement_name: 'Bird dog',
		kind: 'hold' as const,
		duration_s: 10,
		reps: null,
		tempo: null,
		cue: null
	};
	for (const [per_side, side_order] of [
		[false, 'alternate'],
		[true, 'alternate'],
		[true, 'halfway']
	] as const) {
		const { steps, totalS } = expandSessionSteps({
			blocks: [],
			items: [
				{ ...base, id: 'a', position: 0, per_side, side_order, repeats: 3, rest_s: 10 },
				{ ...base, id: 'b', position: 1, per_side: false, side_order, repeats: 1, rest_s: null }
			]
		});
		const last = steps.length - 1;
		const endMs = (WAIT.leadInS + totalS - 10) * 1000;
		let s = tapPacing(startPacing(steps, 0, WAIT), steps, 'start', 0, WAIT);
		const phases = new Set<string>();
		for (let t = 0; t < endMs; t += 1000) {
			s = tickPacing(s, steps, t, WAIT);
			phases.add(s.phase);
			assert.ok(s.index < last && s.phase !== 'waiting', `${side_order} at ${t}`);
		}
		assert.equal(phases.has('switching'), per_side);
		s = tickPacing(s, steps, endMs, WAIT);
		assert.deepEqual([s.index, s.phase], [last, 'waiting']);
	}
});

test('leg swings, curl-up and bird dog need one Start per movement', () => {
	const item = (
		id: string,
		position: number,
		duration_s: number,
		over: { per_side?: boolean; repeats?: number; rest_s?: number | null } = {}
	) => ({
		id,
		block_id: null,
		position,
		movement_name: id,
		kind: 'hold' as const,
		duration_s,
		reps: null,
		tempo: null,
		cue: null,
		per_side: false,
		side_order: 'alternate' as const,
		repeats: 1,
		rest_s: null,
		...over
	});
	const { steps } = expandSessionSteps({
		blocks: [],
		items: [
			item('front', 0, 30, { per_side: true }),
			item('side', 1, 30, { per_side: true }),
			item('curl', 2, 10, { repeats: 3, rest_s: 10 }),
			item('dog', 3, 10, { per_side: true, repeats: 3 })
		]
	});
	let s = startPacing(steps, 0, WAIT);
	const startedOn: string[] = [];
	for (let t = 0; s.phase !== 'done' && t < 3_600_000; t += 1000) {
		s = tickPacing(s, steps, t, WAIT);
		if (s.phase === 'waiting') {
			startedOn.push(steps[s.index].itemId);
			s = tapPacing(s, steps, 'start', t, WAIT);
		}
	}
	assert.equal(s.phase, 'done');
	assert.deepEqual(startedOn, ['front', 'side', 'curl', 'dog']);
});

test('an empty plan is done at once and ignores taps', () => {
	const s = startPacing([], 0, WAIT);
	assert.equal(s.phase, 'done');
	assert.equal(tapPacing(s, [], 'start', 1000, WAIT).phase, 'done');
	assert.equal(pacingRemainingS(s, [], 1000, WAIT), null);
});
