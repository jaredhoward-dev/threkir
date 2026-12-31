/**
 * Session catch-up — going back from the end summary to do a movement that was
 * skipped, not reached or only partly done, and then on with the session.
 *
 * Pure and clock-free, over `session_pacing`: the player always plays a leg, an
 * ordered list of the plan's steps. The session itself is one leg; a catch-up
 * is a short second one. Pacing runs over the leg, so every rule about waits,
 * sides, repeats and double taps is `session_pacing`'s, unchanged.
 *
 * Rules:
 *  - the unit is a movement as the summary lists it: one item, with all its
 *    sides, repeats and rounds. A catch-up plays only its steps that were not
 *    completed, in plan order, so a movement done in two rounds of three plays
 *    the third.
 *  - between two of those steps it keeps the rest the plan has straight before
 *    the second, and no other rest: none before the first or after the last.
 *  - a rest in a catch-up is not recorded: the session's own rests are.
 *  - a step's earlier outcome stands until the step is done or skipped again,
 *    so leaving a catch-up half way keeps what was done and changes nothing
 *    else, and Back inside one never turns a skip into a step not reached.
 *  - a catch-up ends where it was opened: the session's place is kept, clock
 *    included. When the catch-up settled the step the session was on, the
 *    session moves on, entering the next step as a resume does.
 *  - a session that goes on passes over the steps a catch-up already settled
 *    (done or skipped), and a rest that leads to one. With none left, it is over.
 *
 * Dart twin: apps/mobile_android/lib/session_catch_up.dart — keep in lockstep
 * (same algorithm, edge cases, outputs, and test count).
 */

import { startPacing, type PacingConfig, type PacingOutcome, type PacingState, type PacingStep } from './session_pacing';
import { resumePacing, type CatchUpPlace } from './session_resume';

type Outcomes = (PacingOutcome | null)[];

export interface SessionLeg {
	/** the plan's steps this leg plays, as indexes into the plan. */
	order: number[];
	/** every plan step's outcome when the leg began. */
	recorded: Outcomes;
	/** the session a catch-up was opened from; null on the session itself. */
	session: { order: number[]; pacing: PacingState } | null;
}

/** `pacing` counts in `leg.order`, not in the plan. */
export interface SessionPlay {
	leg: SessionLeg;
	pacing: PacingState;
}

const pick = <T>(order: number[], from: T[]): T[] => order.map((i) => from[i]);

/** Whether the session has nothing left to do at step `i`. */
function settled(steps: PacingStep[], outcomes: Outcomes, i: number): boolean {
	if (steps[i].kind !== 'rest') return outcomes[i] !== null;
	for (let j = i + 1; j < steps.length; j++) {
		if (steps[j].kind !== 'rest') return outcomes[j] !== null;
	}
	return outcomes[i] !== null;
}

function orderFrom(steps: PacingStep[], outcomes: Outcomes, index: number): number[] {
	return steps.map((_, i) => i).filter((i) => i <= index || !settled(steps, outcomes, i));
}

/** The session from its first step. */
export function beginSession(steps: PacingStep[], nowMs: number, config: PacingConfig): SessionPlay {
	return {
		leg: { order: steps.map((_, i) => i), recorded: steps.map(() => null), session: null },
		pacing: startPacing(steps, nowMs, config)
	};
}

/** The session at plan step `index`, or at the next one not yet settled. */
export function continueSession(
	steps: PacingStep[],
	index: number,
	outcomes: Outcomes,
	nowMs: number
): SessionPlay {
	const order = orderFrom(steps, outcomes, index);
	const moveOn = index >= steps.length || settled(steps, outcomes, index);
	const at = index >= steps.length ? order.length : order.indexOf(index) + (moveOn ? 1 : 0);
	return {
		leg: { order, recorded: outcomes.slice(), session: null },
		pacing: resumePacing(pick(order, steps), at, pick(order, outcomes), nowMs)
	};
}

/** The plan's outcomes as they stand now. */
export function playOutcomes({ leg, pacing }: SessionPlay, steps: PacingStep[]): Outcomes {
	const outcomes = leg.recorded.slice();
	leg.order.forEach((i, at) => {
		const outcome = pacing.outcomes[at] ?? null;
		if (leg.session === null) outcomes[i] = outcome;
		else if (outcome !== null && steps[i].kind !== 'rest') outcomes[i] = outcome;
	});
	return outcomes;
}

const planIndex = (steps: PacingStep[], order: number[], pacing: PacingState) =>
	order[pacing.index] ?? steps.length;

/** Where the player is, in the plan's own steps: what the record keeps. */
export function playPlace(
	{ leg, pacing }: SessionPlay,
	steps: PacingStep[]
): { index: number; catchUp: CatchUpPlace | null } {
	return {
		index: planIndex(steps, leg.order, pacing),
		catchUp: leg.session && {
			order: leg.order,
			returnIndex: planIndex(steps, leg.session.order, leg.session.pacing)
		}
	};
}

/** The steps a catch-up of the movement plays; empty when it is done. */
export function catchUpOrder(steps: PacingStep[], outcomes: Outcomes, itemId: string): number[] {
	const order: number[] = [];
	steps.forEach((step, i) => {
		if (step.itemId !== itemId || outcomes[i]?.status === 'completed') return;
		if (order.length > 0 && steps[i - 1].kind === 'rest') order.push(i - 1);
		order.push(i);
	});
	return order;
}

export function beginCatchUp(
	play: SessionPlay,
	steps: PacingStep[],
	itemId: string,
	nowMs: number,
	config: PacingConfig
): SessionPlay {
	const recorded = playOutcomes(play, steps);
	const order = catchUpOrder(steps, recorded, itemId);
	if (order.length === 0) return play;
	return {
		leg: { order, recorded, session: { order: play.leg.order, pacing: play.pacing } },
		// Opening it was a tap, so a double tap's second half is ignored.
		pacing: { ...startPacing(pick(order, steps), nowMs, config), lastTapMs: nowMs }
	};
}

/** Back into a catch-up the app was closed in the middle of. */
export function resumeCatchUp(
	steps: PacingStep[],
	index: number,
	outcomes: Outcomes,
	place: CatchUpPlace,
	nowMs: number
): SessionPlay {
	const session = continueSession(steps, place.returnIndex, outcomes, nowMs);
	return {
		leg: {
			order: place.order,
			recorded: outcomes.slice(),
			session: { order: session.leg.order, pacing: session.pacing }
		},
		pacing: resumePacing(
			pick(place.order, steps),
			place.order.indexOf(index),
			place.order.map(() => null),
			nowMs
		)
	};
}

/** Back to the session, whether the catch-up ran out or was left half way. */
export function endCatchUp(play: SessionPlay, steps: PacingStep[], nowMs: number): SessionPlay {
	const { session } = play.leg;
	if (session === null) return play;
	const outcomes = playOutcomes(play, steps);
	const index = planIndex(steps, session.order, session.pacing);
	if (index >= steps.length || settled(steps, outcomes, index)) {
		return continueSession(steps, index, outcomes, nowMs);
	}
	const order = orderFrom(steps, outcomes, index);
	return {
		leg: { order, recorded: outcomes, session: null },
		pacing: {
			...session.pacing,
			index: order.indexOf(index),
			phaseStartMs: nowMs,
			stepStartMs: nowMs,
			outcomes: pick(order, outcomes)
		}
	};
}
