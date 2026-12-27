/**
 * Session runner pacing — the follow-along runner's timing state machine.
 *
 * Pure and clock-free: every transition takes an explicit `nowMs`, so both
 * platforms drive it from their own ticker and the whole flow is unit-testable
 * without a timer. The runner owns the ticker, TTS and rendering; this module
 * owns which phase the runner is in, when it ends, and what each step's
 * outcome was.
 *
 * Phases (names are persisted by resume, #1655 — keep them stable):
 *  - waiting   a timed step is shown with a Start button; nothing counts.
 *  - lead_in   the "3, 2, 1, go" countdown before a timed step.
 *  - running   the step's own clock (a reps step runs with no deadline).
 *  - paused    any counting phase frozen; Resume returns to it.
 *  - switching the pause between the two sides of a per-side item.
 *  - done      past the last step.
 *
 * Rules:
 *  - reaching a timed step, whether the step before ran out or was ended with
 *    Done or Skip: the other side of the same item enters `switching` (skipped
 *    when switchS is 0); a repeat of the same item (its next repeat, or the
 *    next round) runs on
 *    with no wait, straight from the rest before it when that rest ran out,
 *    else through `lead_in`; any other step enters `waiting` when
 *    waitBetweenSteps, else `lead_in`. The waits fall between movements, not
 *    inside one: nobody holding a position can tap every ten seconds.
 *  - Back to the previous step enters `waiting` when waitBetweenSteps, else
 *    `lead_in`.
 *  - Start, Restart, and a Back that restarts the current step enter `lead_in`
 *    (skipped when leadInS is 0).
 *  - the first step enters as if a step had just ended.
 *  - a rest step and an untimed step (reps, or no positive duration) always
 *    enter `running` directly.
 *  - a phase that ends on its own ends at its exact boundary, not at the tick
 *    that noticed it, so a late tick never shortens the next phase.
 *  - a Start, Pause/Resume, Back or Restart within doubleTapMs of the last
 *    accepted tap is ignored, so a double tap can't start and then pause, or
 *    land a Done's second tap on the next step's Pause.
 *  - a Skip within skipDoubleTapMs of the last accepted tap is ignored, so a
 *    double-tapped Skip can't skip the next step too. The window is short
 *    because skipping several steps in a row on purpose is ordinary.
 *  - a Done within doubleTapMs of the current step becoming current is
 *    ignored, so a double-tapped Done can't record the next step completed.
 *  - Back restarts the current step when it has run at least
 *    backRestartThresholdMs, else goes to the previous step and clears its
 *    outcome (the first step just restarts).
 *  - Skip records `skipped`, never `completed`; Done records `completed` with
 *    the seconds actually run; a step that runs out records its full target.
 *    Done on a timed step whose clock never ran (waiting, lead_in, switching,
 *    or a pause of one) records `skipped`: nothing was done. A reps step's
 *    Done always records `completed`.
 *
 * Dart twin: apps/mobile_android/lib/session_pacing.dart — keep in lockstep
 * (same algorithm, edge cases, outputs, and test count).
 */

import { SESSION_SWITCH_S } from './session_steps';

export type PacingPhase = 'waiting' | 'lead_in' | 'running' | 'paused' | 'switching' | 'done';

export type PacingStatus = 'completed' | 'skipped';

export interface PacingStep {
	kind: 'hold' | 'reps' | 'flow' | 'rest';
	durationS: number | null;
	side: 'left' | 'right' | null;
	itemId: string;
	round: number;
}

export interface PacingConfig {
	waitBetweenSteps: boolean;
	leadInS: number;
	switchS: number;
	doubleTapMs: number;
	skipDoubleTapMs: number;
	backRestartThresholdMs: number;
}

export const DEFAULT_PACING: PacingConfig = {
	waitBetweenSteps: true,
	leadInS: 3,
	switchS: SESSION_SWITCH_S,
	doubleTapMs: 700,
	skipDoubleTapMs: 300,
	backRestartThresholdMs: 2000
};

export interface PacingOutcome {
	status: PacingStatus;
	actualS: number | null;
}

export interface PacingState {
	phase: PacingPhase;
	index: number;
	phaseStartMs: number;
	/** the phase a pause froze, else null. */
	pausedFrom: PacingPhase | null;
	/** ms the frozen phase had run when paused (0 when not paused). */
	pausedElapsedMs: number;
	lastTapMs: number | null;
	/** when the step at `index` became current. */
	stepStartMs: number;
	/** one per step: null until the step is done or skipped. */
	outcomes: (PacingOutcome | null)[];
}

export type PacingTap = 'start' | 'pause' | 'done' | 'skip' | 'back' | 'restart';

const GUARDED_TAPS: ReadonlySet<PacingTap> = new Set(['start', 'pause', 'back', 'restart']);

export function isTimedStep(step: PacingStep): boolean {
	return step.kind !== 'reps' && step.durationS !== null && step.durationS > 0;
}

function phaseLengthMs(phase: PacingPhase, step: PacingStep, config: PacingConfig): number | null {
	if (phase === 'lead_in') return config.leadInS * 1000;
	if (phase === 'switching') return config.switchS * 1000;
	if (phase === 'running' && isTimedStep(step)) return (step.durationS as number) * 1000;
	return null;
}

function isOtherSide(steps: PacingStep[], index: number): boolean {
	if (index < 1) return false;
	const prev = steps[index - 1];
	const step = steps[index];
	return prev.itemId === step.itemId && prev.side !== step.side;
}

/** Whether the movement before the step, past any rest, was the same item. */
export function isRepeatStep(steps: PacingStep[], index: number): boolean {
	let i = index - 1;
	while (i >= 0 && steps[i].kind === 'rest') i--;
	return i >= 0 && steps[i].itemId === steps[index].itemId;
}

type EntryCause = 'ended' | 'moved_on' | 'back' | 'begin';

function entryPhase(
	steps: PacingStep[],
	index: number,
	cause: EntryCause,
	config: PacingConfig
): PacingPhase {
	if (index >= steps.length) return 'done';
	const step = steps[index];
	if (step.kind === 'rest' || !isTimedStep(step)) return 'running';
	if (cause === 'ended' || cause === 'moved_on') {
		if (isOtherSide(steps, index)) return config.switchS > 0 ? 'switching' : 'running';
		if (isRepeatStep(steps, index)) {
			const rested = cause === 'ended' && steps[index - 1].kind === 'rest';
			return rested || config.leadInS <= 0 ? 'running' : 'lead_in';
		}
	}
	if (cause !== 'begin' && config.waitBetweenSteps) return 'waiting';
	return config.leadInS > 0 ? 'lead_in' : 'running';
}

function enter(
	state: PacingState,
	steps: PacingStep[],
	index: number,
	cause: EntryCause,
	atMs: number,
	config: PacingConfig
): PacingState {
	return {
		...state,
		index,
		phase: entryPhase(steps, index, cause, config),
		phaseStartMs: atMs,
		stepStartMs: index === state.index ? state.stepStartMs : atMs,
		pausedFrom: null,
		pausedElapsedMs: 0
	};
}

function withOutcome(state: PacingState, index: number, outcome: PacingOutcome | null): PacingState {
	const outcomes = state.outcomes.slice();
	outcomes[index] = outcome;
	return { ...state, outcomes };
}

export function startPacing(steps: PacingStep[], nowMs: number, config: PacingConfig): PacingState {
	const empty: PacingState = {
		phase: 'done',
		index: 0,
		phaseStartMs: nowMs,
		pausedFrom: null,
		pausedElapsedMs: 0,
		lastTapMs: null,
		stepStartMs: nowMs,
		outcomes: steps.map(() => null)
	};
	return enter(empty, steps, 0, 'ended', nowMs, config);
}

/** ms the current step's own clock has run (0 outside running / paused-running). */
export function runElapsedMs(state: PacingState, nowMs: number): number {
	if (state.phase === 'running') return Math.max(0, nowMs - state.phaseStartMs);
	if (state.phase === 'paused' && state.pausedFrom === 'running') return state.pausedElapsedMs;
	return 0;
}

/**
 * Whole seconds left on the counting phase (lead_in, switching, a timed
 * running step, or the phase a pause froze), else null.
 */
export function pacingRemainingS(
	state: PacingState,
	steps: PacingStep[],
	nowMs: number,
	config: PacingConfig
): number | null {
	if (state.index >= steps.length) return null;
	const phase = state.phase === 'paused' ? state.pausedFrom : state.phase;
	if (phase === null) return null;
	const length = phaseLengthMs(phase, steps[state.index], config);
	if (length === null) return null;
	const elapsed =
		state.phase === 'paused' ? state.pausedElapsedMs : Math.max(0, nowMs - state.phaseStartMs);
	return Math.max(0, Math.ceil((length - elapsed) / 1000));
}

/** Advance every phase whose boundary is at or before nowMs. */
export function tickPacing(
	state: PacingState,
	steps: PacingStep[],
	nowMs: number,
	config: PacingConfig
): PacingState {
	let s = state;
	for (let guard = 0; guard <= steps.length * 3 + 1; guard++) {
		if (s.phase === 'done' || s.phase === 'paused' || s.phase === 'waiting') return s;
		const step = steps[s.index];
		const length = phaseLengthMs(s.phase, step, config);
		if (length === null) return s;
		const endMs = s.phaseStartMs + length;
		if (nowMs < endMs) return s;
		if (s.phase === 'running') {
			s = withOutcome(s, s.index, { status: 'completed', actualS: step.durationS });
			s = enter(s, steps, s.index + 1, 'ended', endMs, config);
		} else {
			s = { ...s, phase: 'running', phaseStartMs: endMs };
		}
	}
	return s;
}

function finishStep(
	state: PacingState,
	steps: PacingStep[],
	status: PacingStatus,
	nowMs: number,
	config: PacingConfig
): PacingState {
	const step = steps[state.index];
	const timed = isTimedStep(step);
	const actualS = timed ? Math.round(runElapsedMs(state, nowMs) / 1000) : null;
	const clockRan =
		state.phase === 'running' || (state.phase === 'paused' && state.pausedFrom === 'running');
	const recorded: PacingStatus = timed && !clockRan ? 'skipped' : status;
	const s = withOutcome(state, state.index, { status: recorded, actualS });
	return enter(s, steps, state.index + 1, 'moved_on', nowMs, config);
}

/**
 * Apply a user tap. Ticks to nowMs first so a tap lands on the phase the user
 * actually sees. A tap the double-tap guard swallows, or one the phase does
 * not take, returns the ticked state unchanged.
 */
export function tapPacing(
	state: PacingState,
	steps: PacingStep[],
	tap: PacingTap,
	nowMs: number,
	config: PacingConfig
): PacingState {
	const s = tickPacing(state, steps, nowMs, config);
	if (s.phase === 'done') return s;
	if (
		GUARDED_TAPS.has(tap) &&
		s.lastTapMs !== null &&
		nowMs - s.lastTapMs < config.doubleTapMs
	) {
		return s;
	}
	if (tap === 'skip' && s.lastTapMs !== null && nowMs - s.lastTapMs < config.skipDoubleTapMs) {
		return s;
	}
	if (tap === 'done' && nowMs - s.stepStartMs < config.doubleTapMs) return s;
	const tapped = { ...s, lastTapMs: nowMs };
	switch (tap) {
		case 'start':
			if (s.phase !== 'waiting') return s;
			return enter(tapped, steps, s.index, 'begin', nowMs, config);
		case 'pause':
			if (s.phase === 'paused') {
				return {
					...tapped,
					phase: s.pausedFrom as PacingPhase,
					phaseStartMs: nowMs - s.pausedElapsedMs,
					pausedFrom: null,
					pausedElapsedMs: 0
				};
			}
			if (s.phase === 'waiting') return s;
			if (s.phase === 'running' && !isTimedStep(steps[s.index])) return s;
			return {
				...tapped,
				phase: 'paused',
				pausedFrom: s.phase,
				pausedElapsedMs: Math.max(0, nowMs - s.phaseStartMs)
			};
		case 'done':
			return finishStep(tapped, steps, 'completed', nowMs, config);
		case 'skip':
			return finishStep(tapped, steps, 'skipped', nowMs, config);
		case 'restart':
			return enter(tapped, steps, s.index, 'begin', nowMs, config);
		case 'back': {
			if (s.index === 0 || runElapsedMs(s, nowMs) >= config.backRestartThresholdMs) {
				return enter(tapped, steps, s.index, 'begin', nowMs, config);
			}
			const prev = withOutcome(tapped, s.index - 1, null);
			return enter(prev, steps, s.index - 1, 'back', nowMs, config);
		}
	}
}
