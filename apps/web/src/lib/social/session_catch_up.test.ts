import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	beginCatchUp,
	beginSession,
	catchUpOrder,
	continueSession,
	endCatchUp,
	playOutcomes,
	playPlace,
	resumeCatchUp,
	type SessionPlay
} from './session_catch_up';
import { DEFAULT_PACING, tapPacing, tickPacing, type PacingOutcome, type PacingTap } from './session_pacing';
import {
	computeSessionAdherence,
	expandSessionSteps,
	type SessionPlanBlockInput,
	type SessionPlanItemInput,
	type SessionStep
} from './session_steps';
import { outlineSession, sessionProgress } from './session_outline';
import { resumeResults } from './session_resume';

const WAIT = DEFAULT_PACING;

function item(id: string, over: Partial<SessionPlanItemInput> = {}): SessionPlanItemInput {
	return {
		id,
		block_id: null,
		position: 0,
		movement_name: id.toUpperCase(),
		kind: 'reps',
		duration_s: null,
		reps: 10,
		per_side: false,
		repeats: 1,
		rest_s: null,
		side_order: 'alternate',
		tempo: null,
		cue: null,
		...over
	};
}

const hold = (id: string, over: Partial<SessionPlanItemInput> = {}) =>
	item(id, { kind: 'hold', duration_s: 30, reps: null, ...over });

const flat = (...items: SessionPlanItemInput[]): SessionStep[] =>
	expandSessionSteps({ blocks: [], items: items.map((it, position) => ({ ...it, position })) }).steps;

function rounds(n: number, rest: Partial<SessionPlanBlockInput>, ...items: SessionPlanItemInput[]): SessionStep[] {
	return expandSessionSteps({
		blocks: [{ id: 'k', position: 0, name: null, rounds: n, ...rest }],
		items: items.map((it, position) => ({ ...it, position, block_id: 'k' }))
	}).steps;
}

const done = (actualS: number | null = null): PacingOutcome => ({ status: 'completed', actualS });
const skipped = (actualS: number | null = null): PacingOutcome => ({ status: 'skipped', actualS });
const keys = (steps: SessionStep[], order: number[]) => order.map((i) => steps[i].key);

let clock = 0;
function tap(play: SessionPlay, steps: SessionStep[], kind: PacingTap): SessionPlay {
	clock += 1000;
	return { ...play, pacing: tapPacing(play.pacing, play.leg.order.map((i) => steps[i]), kind, clock, WAIT) };
}
function tick(play: SessionPlay, steps: SessionStep[], seconds: number): SessionPlay {
	clock += seconds * 1000;
	return { ...play, pacing: tickPacing(play.pacing, play.leg.order.map((i) => steps[i]), clock, WAIT) };
}
/** A session with these outcomes, standing at `index`. */
const at = (steps: SessionStep[], index: number, outcomes: (PacingOutcome | null)[]) =>
	continueSession(steps, index, steps.map((_, i) => outcomes[i] ?? null), clock);
const open = (play: SessionPlay, steps: SessionStep[], id: string) => beginCatchUp(play, steps, id, clock, WAIT);

test('a session plays every step of the plan in order', () => {
	const steps = flat(item('a'), hold('b'));
	const play = beginSession(steps, 0, WAIT);
	assert.deepEqual(play.leg.order, [0, 1]);
	assert.deepEqual(playPlace(play, steps), { index: 0, catchUp: null });
	const next = tap(play, steps, 'done');
	assert.deepEqual(playOutcomes(next, steps), [done(), null]);
	assert.equal(playPlace(next, steps).index, 1);
});

test('a skipped movement is done from a finished session, and the session is still over', () => {
	const steps = flat(item('a'), item('b'), item('c'));
	let play = open(at(steps, 3, [done(), skipped(), done()]), steps, 'b');
	assert.deepEqual(playPlace(play, steps), { index: 1, catchUp: { order: [1], returnIndex: 3 } });
	play = tap(play, steps, 'done');
	assert.equal(play.pacing.phase, 'done');
	play = endCatchUp(play, steps, clock);
	assert.equal(play.pacing.phase, 'done');
	assert.deepEqual(playPlace(play, steps), { index: 3, catchUp: null });
	assert.deepEqual(playOutcomes(play, steps), [done(), done(), done()]);
});

test('the movement counts as done, with its real time, in the summary, the results and the adherence', () => {
	const input = { blocks: [], items: [hold('a', { position: 0 }), hold('b', { position: 1 })] };
	const { steps } = expandSessionSteps(input);
	let play = open(at(steps, 2, [done(30), skipped(0)]), steps, 'b');
	play = tick(tap(play, steps, 'start'), steps, 33);
	play = endCatchUp(play, steps, clock);
	const outcomes = playOutcomes(play, steps);
	const progress = sessionProgress(outlineSession(input), steps, outcomes, null);
	assert.equal(progress.done, 2);
	assert.equal(progress.blocks[0].movements[1].actualS, 30);
	const results = resumeResults(steps, outcomes);
	assert.deepEqual(results.map((r) => [r.key, r.status, r.actualDurationS]), [
		['a:1', 'completed', 30],
		['b:1', 'completed', 30]
	]);
	assert.equal(computeSessionAdherence(steps, results).verdict, 'completed');
});

test('skipping it again leaves it skipped, and it can be done after that', () => {
	const steps = flat(item('a'), item('b'));
	let play = open(at(steps, 2, [done(), skipped()]), steps, 'b');
	play = endCatchUp(tap(play, steps, 'skip'), steps, clock);
	assert.deepEqual(playOutcomes(play, steps), [done(), skipped()]);
	play = endCatchUp(tap(open(play, steps, 'b'), steps, 'done'), steps, clock);
	assert.deepEqual(playOutcomes(play, steps), [done(), done()]);
});

test('both sides are played with the switch pause between them', () => {
	const steps = flat(item('a'), hold('b', { per_side: true }));
	let play = open(at(steps, 3, [done(), skipped(0), skipped(0)]), steps, 'b');
	assert.deepEqual(keys(steps, play.leg.order), ['b:1:left', 'b:1:right']);
	assert.equal(play.pacing.phase, 'waiting');
	play = tick(tap(play, steps, 'start'), steps, 33);
	assert.equal(play.pacing.phase, 'switching');
});

test('repeats keep the rest between them and gain none at either end', () => {
	const steps = flat(item('a'), hold('b', { repeats: 3, rest_s: 10 }), item('c'));
	const order = catchUpOrder(steps, steps.map(() => null), 'b');
	assert.deepEqual(keys(steps, order), ['b:1', 'b:rest:1:1', 'b:1:2', 'b:rest:1:2', 'b:1:3']);
});

test('only the part not done is played', () => {
	const steps = flat(hold('b', { per_side: true, repeats: 2, rest_s: 10 }));
	assert.deepEqual(keys(steps, steps.map((_, i) => i)), ['b:1:left', 'b:1:right', 'b:rest:1:1', 'b:1:left:2', 'b:1:right:2']);
	assert.deepEqual(keys(steps, catchUpOrder(steps, [done(30), skipped(0), done(10), done(30), null], 'b')), ['b:1:right', 'b:1:right:2']);
	assert.deepEqual(keys(steps, catchUpOrder(steps, [done(30), skipped(0), done(10), null, null], 'b')), ['b:1:right', 'b:rest:1:1', 'b:1:left:2', 'b:1:right:2']);
	assert.deepEqual(catchUpOrder(steps, steps.map(() => done()), 'b'), []);
});

test('a movement in several rounds plays the rounds it missed, resting as the plan does before each', () => {
	const steps = rounds(3, { rest_between_s: 5, rest_between_rounds_s: 20 }, item('a'), item('b'));
	assert.deepEqual(keys(steps, catchUpOrder(steps, steps.map(() => null), 'a')), ['a:1', 'k:rest:1:1', 'a:2', 'k:rest:2:1', 'a:3']);
	const outcomes = steps.map((s) => (s.key === 'a:1' ? done() : null));
	assert.deepEqual(keys(steps, catchUpOrder(steps, outcomes, 'a')), ['a:2', 'k:rest:2:1', 'a:3']);
	const bare = rounds(2, {}, item('a'), item('b'));
	assert.deepEqual(keys(bare, catchUpOrder(bare, bare.map(() => null), 'a')), ['a:1', 'a:2']);
});

test('a rest in a catch-up is not recorded', () => {
	const steps = flat(hold('b', { repeats: 2, rest_s: 10 }));
	let play = open(at(steps, 3, [skipped(0), done(10), skipped(0)]), steps, 'b');
	play = tick(tap(play, steps, 'start'), steps, 35);
	assert.equal(playPlace(play, steps).index, 1);
	play = tap(play, steps, 'done');
	assert.deepEqual(playOutcomes(play, steps), [done(30), done(10), skipped(0)]);
});

test('leaving half way keeps what was done and leaves the rest as it was', () => {
	const steps = flat(item('a'), item('b', { per_side: true }), item('c'));
	const play = tap(open(at(steps, 4, [done(), skipped(), skipped(), done()]), steps, 'b'), steps, 'done');
	const back = endCatchUp(play, steps, clock);
	assert.deepEqual(playOutcomes(back, steps), [done(), done(), skipped(), done()]);
	assert.deepEqual(catchUpOrder(steps, playOutcomes(back, steps), 'b'), [2]);
});

test('Back inside a catch-up does not turn a skip into a step not reached', () => {
	const steps = flat(item('b', { per_side: true }));
	let play = open(at(steps, 2, [skipped(), skipped()]), steps, 'b');
	play = tap(tap(play, steps, 'done'), steps, 'back');
	assert.deepEqual(playOutcomes(endCatchUp(play, steps, clock), steps), [skipped(), skipped()]);
});

test('a double tap on opening it does not start the clock', () => {
	const steps = flat(hold('a'));
	const play = open(at(steps, 1, [skipped(0)]), steps, 'a');
	assert.equal(tapPacing(play.pacing, steps, 'start', clock + 300, WAIT).phase, 'waiting');
	assert.equal(tapPacing(play.pacing, steps, 'start', clock + 800, WAIT).phase, 'lead_in');
});

test('a movement already done opens nothing', () => {
	const steps = flat(item('a'));
	const play = at(steps, 1, [done()]);
	assert.equal(open(play, steps, 'a'), play);
});

test('a session ended early gets its place and its stopped clock back', () => {
	const steps = flat(item('a'), hold('b'), item('c'));
	let play = tap(tap(beginSession(steps, clock, WAIT), steps, 'skip'), steps, 'start');
	play = tap(tick(play, steps, 13), steps, 'pause');
	const elapsed = play.pacing.pausedElapsedMs;
	assert.ok(elapsed >= 10_000);
	play = endCatchUp(tap(open(play, steps, 'a'), steps, 'done'), steps, clock);
	assert.equal(play.pacing.phase, 'paused');
	assert.equal(play.pacing.pausedElapsedMs, elapsed);
	assert.equal(playPlace(play, steps).index, 1);
	assert.deepEqual(playOutcomes(play, steps), [done(), null, null]);
});

test('a session that goes on passes over a movement already caught up, and the rest before it', () => {
	const steps = rounds(1, { rest_between_s: 5 }, item('a'), item('b'), item('c'));
	assert.deepEqual(keys(steps, steps.map((_, i) => i)), ['a:1', 'k:rest:1:0', 'b:1', 'k:rest:1:1', 'c:1']);
	let play = endCatchUp(tap(open(beginSession(steps, clock, WAIT), steps, 'b'), steps, 'done'), steps, clock);
	assert.deepEqual(keys(steps, play.leg.order), ['a:1', 'k:rest:1:1', 'c:1']);
	play = tap(play, steps, 'done');
	assert.equal(playPlace(play, steps).index, 3);
	play = tap(tap(play, steps, 'done'), steps, 'done');
	assert.equal(play.pacing.phase, 'done');
	assert.deepEqual(playOutcomes(play, steps).map((o) => o?.status ?? null), ['completed', null, 'completed', 'completed', 'completed']);
});

test('catching up the movement the session was on moves it to the next one, waiting', () => {
	const steps = flat(item('a'), hold('b'));
	const play = endCatchUp(tap(open(beginSession(steps, clock, WAIT), steps, 'a'), steps, 'done'), steps, clock);
	assert.equal(playPlace(play, steps).index, 1);
	assert.equal(play.pacing.phase, 'waiting');
});

test('a session with nothing left to reach is over', () => {
	const steps = flat(item('a'), item('b'));
	let play = at(steps, 1, [done()]);
	play = endCatchUp(tap(open(play, steps, 'b'), steps, 'skip'), steps, clock);
	assert.equal(play.pacing.phase, 'done');
	assert.deepEqual(playPlace(play, steps), { index: 2, catchUp: null });
});

test('closed in the middle of a catch-up, it comes back to the same step and then to the session', () => {
	const steps = flat(item('a'), hold('b', { per_side: true }), item('c'));
	let play = open(at(steps, 3, [done(), skipped(0), skipped(0)]), steps, 'b');
	play = tick(tap(play, steps, 'start'), steps, 33);
	const place = playPlace(play, steps);
	assert.equal(place.index, 2);
	let back = resumeCatchUp(steps, place.index, playOutcomes(play, steps), place.catchUp!, clock);
	assert.deepEqual(playPlace(back, steps), place);
	assert.equal(back.pacing.phase, 'waiting');
	back = endCatchUp(tick(tap(back, steps, 'start'), steps, 33), steps, clock);
	assert.deepEqual(playPlace(back, steps), { index: 3, catchUp: null });
	assert.deepEqual(playOutcomes(back, steps), [done(), done(30), done(30), null]);
});
