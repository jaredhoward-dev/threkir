/**
 * Session resume — the follow-along runner's in-progress record.
 *
 * Pure and clock-free. The runner writes one record per user after every
 * step transition and every few seconds; on opening the plan it reads it back
 * and asks "Resume <plan> at step N?". This module owns the record's wire
 * shape, its validation, the 12 h expiry, whether a changed plan can still be
 * resumed, and the measured session time the log records.
 *
 * Rules:
 *  - the wire shape is JSON with `v: 1`; anything else, any missing or
 *    mistyped field, or a phase outside the session_pacing vocabulary parses
 *    as null (a corrupt record is discarded, never half-read).
 *  - a record is expired once its `savedAtMs` is more than 12 h before now
 *    (wall clock); an expired record can only be saved as partial or
 *    discarded.
 *  - unchanged plan (`planUpdatedAt` equal) and the step at `stepIndex` still
 *    carries `stepKey`: resume there. Otherwise resume by step key: the record's
 *    step key and every recorded outcome's key must exist in the plan's steps;
 *    if any is missing, offer Save as partial only.
 *  - resume enters the step without a countdown: a timed step (or a rest)
 *    lands in `waiting`, an untimed reps step in `running` (it has no clock).
 *  - measured time = the session's active time, start to finish minus pauses,
 *    summed across resumes (the time the app was closed is not counted). The
 *    runner accrues it from a monotonic clock (performance.now on web,
 *    Stopwatch on mobile): only the persisted anchors (`startedAtMs`,
 *    `savedAtMs`) are wall clock. Lead-ins, side switches and waits for Start
 *    count; pauses do not.
 *  - an idle interval (a wait for Start, or an untimed reps step) counts for
 *    at most SESSION_IDLE_CAP_MS from the moment it began, so a phone left on
 *    a waiting step does not log the afternoon; a backwards clock adds
 *    nothing. The logged total is bounded at twice the plan's estimate plus
 *    30 min, the plausibility rule isPlausibleRunDuration applies to runs.
 *  - `checkin` is a slot for the check-in score (#1656): `{ label, score }` or
 *    null; a malformed one reads as null rather than failing the record.
 *  - `workoutId` is the id the session's gym workout is logged under, chosen
 *    when the run starts, so a save retried after a lost response finds the
 *    row it already wrote; absent or mistyped reads as null.
 *  - a record whose phase is `done` is a finished run whose save did not
 *    land: it resolves to `finish` (log it with its computed verdict), never
 *    to a resume.
 *  - `catchUp` is set while the player is in a catch-up (session_catch_up.ts):
 *    the keys of the steps it plays, and of the step the session itself is on,
 *    null when the session had run to its end. `stepIndex` / `stepKey` are then
 *    the catch-up's step. Absent (a record from before catch-ups) reads as null;
 *    a malformed one fails the record, because without it the step would be
 *    read as the session's own place.
 *  - a catch-up of a session that had run to its end resolves to `finish` when
 *    it can no longer be resumed: nothing in the plan was left unreached.
 *
 * Dart twin: apps/mobile_android/lib/session_resume.dart — keep in lockstep
 * (same algorithm, edge cases, outputs, and test count).
 */

import {
	isTimedStep,
	type PacingOutcome,
	type PacingPhase,
	type PacingState,
	type PacingStep
} from './session_pacing';
import type { SessionStep, SessionStepResult } from './session_steps';

export const SESSION_RESUME_VERSION = 1;
export const SESSION_RESUME_TTL_MS = 12 * 60 * 60 * 1000;
/** how often the runner rewrites the record between transitions. */
export const SESSION_RESUME_SAVE_EVERY_MS = 5000;
/** the most one idle interval (a wait, an untimed step) adds to active time. */
export const SESSION_IDLE_CAP_MS = 10 * 60 * 1000;
/** the logged total's margin over twice the plan's estimate. */
export const SESSION_DURATION_MARGIN_S = 30 * 60;

const PHASES: readonly PacingPhase[] = ['waiting', 'lead_in', 'running', 'paused', 'switching', 'done'];
const KINDS = ['hold', 'reps', 'flow', 'rest'] as const;

export interface ResumeCheckin {
	label: string;
	score: number;
}

export interface ResumeResult extends SessionStepResult {
	/** the step's expansion key: what a changed plan is matched on. */
	key: string;
}

export interface ResumeCatchUp {
	stepKeys: string[];
	returnKey: string | null;
}

/** A catch-up in the plan's own step indexes. */
export interface CatchUpPlace {
	order: number[];
	/** the step the session is on; the plan's length when it is over. */
	returnIndex: number;
}

export interface SessionResumeRecord {
	v: 1;
	planId: string;
	planUpdatedAt: string;
	planTitle: string;
	stepIndex: number;
	stepKey: string;
	phase: PacingPhase;
	startedAtMs: number;
	savedAtMs: number;
	activeMs: number;
	results: ResumeResult[];
	checkin: ResumeCheckin | null;
	workoutId: string | null;
	catchUp: ResumeCatchUp | null;
}

export type ResumePlan =
	| {
			mode: 'resume';
			index: number;
			outcomes: (PacingOutcome | null)[];
			catchUp: CatchUpPlace | null;
	  }
	| { mode: 'finish' }
	| { mode: 'partial_only' };

export function serializeResume(record: SessionResumeRecord): string {
	return JSON.stringify(record);
}

function isInt(v: unknown): v is number {
	return typeof v === 'number' && Number.isInteger(v);
}

function intOrNull(v: unknown): v is number | null {
	return v === null || isInt(v);
}

function parseCheckin(raw: unknown): ResumeCheckin | null {
	if (raw === null || typeof raw !== 'object') return null;
	const c = raw as Record<string, unknown>;
	if (typeof c.label !== 'string' || typeof c.score !== 'number' || !Number.isFinite(c.score)) {
		return null;
	}
	return { label: c.label, score: c.score };
}

function parseResult(raw: unknown): ResumeResult | null {
	if (raw === null || typeof raw !== 'object') return null;
	const r = raw as Record<string, unknown>;
	if (typeof r.key !== 'string' || typeof r.itemId !== 'string') return null;
	if (typeof r.movementName !== 'string') return null;
	if (!(KINDS as readonly unknown[]).includes(r.kind)) return null;
	if (r.side !== null && r.side !== 'left' && r.side !== 'right') return null;
	if (!isInt(r.round) || r.round < 1) return null;
	if (!intOrNull(r.targetDurationS) || !intOrNull(r.actualDurationS)) return null;
	if (r.status !== 'completed' && r.status !== 'skipped') return null;
	return {
		key: r.key,
		itemId: r.itemId,
		movementName: r.movementName,
		kind: r.kind as ResumeResult['kind'],
		side: r.side as ResumeResult['side'],
		round: r.round,
		targetDurationS: r.targetDurationS,
		actualDurationS: r.actualDurationS,
		status: r.status
	};
}

function parseCatchUp(raw: unknown): ResumeCatchUp | null | 'malformed' {
	if (raw === null || raw === undefined) return null;
	if (typeof raw !== 'object') return 'malformed';
	const { stepKeys, returnKey } = raw as Record<string, unknown>;
	if (!Array.isArray(stepKeys) || stepKeys.length === 0) return 'malformed';
	if (!stepKeys.every((k) => typeof k === 'string')) return 'malformed';
	if (returnKey !== null && typeof returnKey !== 'string') return 'malformed';
	return { stepKeys, returnKey };
}

export function parseResume(raw: string | null): SessionResumeRecord | null {
	if (raw === null) return null;
	let o: Record<string, unknown>;
	try {
		const parsed: unknown = JSON.parse(raw);
		if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return null;
		o = parsed as Record<string, unknown>;
	} catch {
		return null;
	}
	if (o.v !== SESSION_RESUME_VERSION) return null;
	if (typeof o.planId !== 'string' || o.planId === '') return null;
	if (typeof o.planUpdatedAt !== 'string' || typeof o.planTitle !== 'string') return null;
	if (!isInt(o.stepIndex) || o.stepIndex < 0 || typeof o.stepKey !== 'string') return null;
	if (!(PHASES as readonly unknown[]).includes(o.phase)) return null;
	if (!isInt(o.startedAtMs) || !isInt(o.savedAtMs) || !isInt(o.activeMs) || o.activeMs < 0) {
		return null;
	}
	if (!Array.isArray(o.results)) return null;
	const results: ResumeResult[] = [];
	for (const r of o.results) {
		const parsed = parseResult(r);
		if (parsed === null) return null;
		results.push(parsed);
	}
	const catchUp = parseCatchUp(o.catchUp);
	if (catchUp === 'malformed') return null;
	return {
		v: SESSION_RESUME_VERSION,
		planId: o.planId,
		planUpdatedAt: o.planUpdatedAt,
		planTitle: o.planTitle,
		stepIndex: o.stepIndex,
		stepKey: o.stepKey,
		phase: o.phase as PacingPhase,
		startedAtMs: o.startedAtMs,
		savedAtMs: o.savedAtMs,
		activeMs: o.activeMs,
		results,
		checkin: parseCheckin(o.checkin),
		workoutId: typeof o.workoutId === 'string' && o.workoutId !== '' ? o.workoutId : null,
		catchUp
	};
}

export function isResumeExpired(record: SessionResumeRecord, nowWallMs: number): boolean {
	return nowWallMs - record.savedAtMs > SESSION_RESUME_TTL_MS;
}

/** The catch-up as the record keeps it: by step key. */
export function recordCatchUp(steps: SessionStep[], place: CatchUpPlace | null): ResumeCatchUp | null {
	return (
		place && {
			stepKeys: place.order.map((i) => steps[i].key),
			returnKey: steps[place.returnIndex]?.key ?? null
		}
	);
}

/** Whether the session had run to its end, a catch-up from its summary or not. */
export function sessionHadEnded(record: SessionResumeRecord): boolean {
	return record.phase === 'done' || (record.catchUp !== null && record.catchUp.returnKey === null);
}

/** Where the record lands in the plan's current steps, or that it can't. */
export function resolveResume(
	record: SessionResumeRecord,
	steps: SessionStep[],
	planUpdatedAt: string,
	nowWallMs: number
): ResumePlan {
	if (record.phase === 'done') return { mode: 'finish' };
	const { catchUp } = record;
	const unresumable: ResumePlan = {
		mode: sessionHadEnded(record) ? 'finish' : 'partial_only'
	};
	if (isResumeExpired(record, nowWallMs)) return unresumable;
	const indexByKey = new Map(steps.map((s, i) => [s.key, i]));
	let index: number | undefined;
	if (
		record.planUpdatedAt === planUpdatedAt &&
		record.stepIndex < steps.length &&
		steps[record.stepIndex].key === record.stepKey
	) {
		index = record.stepIndex;
	} else {
		index = indexByKey.get(record.stepKey);
	}
	if (index === undefined) return unresumable;
	const outcomes: (PacingOutcome | null)[] = steps.map(() => null);
	for (const r of record.results) {
		const i = indexByKey.get(r.key);
		if (i === undefined) return unresumable;
		outcomes[i] = { status: r.status, actualS: r.actualDurationS };
	}
	if (catchUp === null) return { mode: 'resume', index, outcomes, catchUp: null };
	const returnIndex =
		catchUp.returnKey === null ? steps.length : indexByKey.get(catchUp.returnKey);
	const order = catchUp.stepKeys.map((key) => indexByKey.get(key) ?? -1);
	if (returnIndex === undefined || order.includes(-1) || !order.includes(index)) {
		return unresumable;
	}
	return { mode: 'resume', index, outcomes, catchUp: { order, returnIndex } };
}

/** The pacing state a resume enters: the step, never mid-countdown. */
export function resumePacing(
	steps: PacingStep[],
	index: number,
	outcomes: (PacingOutcome | null)[],
	nowMs: number
): PacingState {
	const phase: PacingPhase =
		index >= steps.length ? 'done' : isTimedStep(steps[index]) ? 'waiting' : 'running';
	return {
		phase,
		index,
		phaseStartMs: nowMs,
		pausedFrom: null,
		pausedElapsedMs: 0,
		lastTapMs: null,
		stepStartMs: nowMs,
		outcomes: outcomes.slice()
	};
}

/** The results so far, in step order, each carrying its step key. */
export function resumeResults(
	steps: SessionStep[],
	outcomes: (PacingOutcome | null)[]
): ResumeResult[] {
	const results: ResumeResult[] = [];
	outcomes.forEach((outcome, i) => {
		if (!outcome || i >= steps.length) return;
		const step = steps[i];
		results.push({
			key: step.key,
			itemId: step.itemId,
			movementName: step.movementName,
			kind: step.kind,
			side: step.side,
			round: step.round,
			targetDurationS: step.durationS ?? null,
			actualDurationS: outcome.actualS,
			status: outcome.status
		});
	});
	return results;
}

/**
 * Whether there is anything to save: at least one movement was completed.
 * Skipped steps and rests are nothing done.
 */
export function hasCompletedMovement(results: SessionStepResult[]): boolean {
	return results.some((r) => r.kind !== 'rest' && r.status === 'completed');
}

/**
 * When the current idle interval began: the phase start of a wait for Start
 * or of an untimed (reps) step running, else null.
 */
export function sessionIdleSinceMs(state: PacingState, steps: PacingStep[]): number | null {
	if (state.phase === 'waiting') return state.phaseStartMs;
	if (state.phase === 'running' && state.index < steps.length && !isTimedStep(steps[state.index])) {
		return state.phaseStartMs;
	}
	return null;
}

/**
 * Accrue active time from one monotonic sample to the next: the interval
 * counts unless the runner was paused (or done) over it, and an idle one
 * (`idleSinceMs` non-null) only up to SESSION_IDLE_CAP_MS after it began.
 */
export function accrueActiveMs(
	activeMs: number,
	phaseOverInterval: PacingPhase,
	fromMs: number,
	toMs: number,
	idleSinceMs: number | null = null
): number {
	if (phaseOverInterval === 'paused' || phaseOverInterval === 'done') return activeMs;
	const end = idleSinceMs === null ? toMs : Math.min(toMs, idleSinceMs + SESSION_IDLE_CAP_MS);
	return activeMs + Math.max(0, end - fromMs);
}

/**
 * The logged duration: whole seconds of active time, null when none ran,
 * bounded at twice the plan's estimate plus SESSION_DURATION_MARGIN_S when
 * the plan has one.
 */
export function measuredDurationS(activeMs: number, estimateS = 0): number | null {
	const s = Math.round(activeMs / 1000);
	if (s <= 0) return null;
	return estimateS > 0 ? Math.min(s, 2 * estimateS + SESSION_DURATION_MARGIN_S) : s;
}
