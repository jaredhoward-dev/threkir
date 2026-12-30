/**
 * What the plan page says about a plan that adjusted itself (issue #1753):
 * which stored adjustment the card shows, the before and after of each
 * changed workout, and what a failed apply or revert means for the page.
 * Pure: the card formats dates and distances, the client talks to the server.
 */

import type { AutoAdjustResult, AutoAdjustTrigger, AutoAdjustWorkoutState } from './plan_auto_adjust';
import { breakWindow } from './plan_break';

/// How long an adjustment stays on the plan page after it was made.
export const ADJUSTMENT_CARD_DAYS = 14;

/// The missed-workout prompt looks back this many days, so an adjustment
/// younger than this answers the same miss the prompt would ask about.
export const ADJUSTMENT_COVERS_MISS_DAYS = 7;

const DAY_MS = 86_400_000;

const TRIGGERS: readonly AutoAdjustTrigger[] = [
	'missed_session',
	'missed_long_run',
	'missed_days',
	'pause_return',
];

export interface AdjustmentRow {
	id: string;
	trigger: string;
	week_index: number;
	occurrence_key: string;
	changes: unknown;
	created_at: string;
	reverted_at: string | null;
}

export interface AdjustmentLine {
	workoutId: string;
	before: AutoAdjustWorkoutState;
	after: AutoAdjustWorkoutState;
}

export interface AdjustmentView {
	id: string;
	trigger: AutoAdjustTrigger;
	occurrenceKey: string;
	createdAtMs: number;
	lines: AdjustmentLine[];
	/// How many workouts the adjustment changed, as stored.
	changeCount: number;
}

function parseState(raw: unknown): AutoAdjustWorkoutState | null {
	if (typeof raw !== 'object' || raw === null) return null;
	const s = raw as Record<string, unknown>;
	if (typeof s.scheduled_date !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(s.scheduled_date)) return null;
	if (typeof s.kind !== 'string' || s.kind === '') return null;
	const d = s.target_distance_m;
	if (d != null && (typeof d !== 'number' || !Number.isFinite(d) || d < 0)) return null;
	return { scheduledDate: s.scheduled_date, kind: s.kind, targetDistanceM: d ?? null };
}

function sameState(a: AutoAdjustWorkoutState, b: AutoAdjustWorkoutState): boolean {
	return a.scheduledDate === b.scheduledDate && a.kind === b.kind && a.targetDistanceM === b.targetDistanceM;
}

function ordered(lines: AdjustmentLine[]): AdjustmentLine[] {
	return lines
		.filter((l) => !sameState(l.before, l.after))
		.sort(
			(a, b) =>
				a.before.scheduledDate.localeCompare(b.before.scheduledDate) ||
				a.workoutId.localeCompare(b.workoutId),
		);
}

/// The lines of a stored `plan_adjustments.changes` value, earliest original
/// day first. A change that reads wrong is left out rather than guessed at,
/// and one that changed nothing is not a line.
export function storedAdjustmentLines(changes: unknown): AdjustmentLine[] {
	if (!Array.isArray(changes)) return [];
	const lines: AdjustmentLine[] = [];
	for (const raw of changes) {
		if (typeof raw !== 'object' || raw === null) continue;
		const c = raw as Record<string, unknown>;
		const before = parseState(c.before);
		const after = parseState(c.after);
		if (typeof c.workout_id !== 'string' || !before || !after) continue;
		lines.push({ workoutId: c.workout_id, before, after });
	}
	return ordered(lines);
}

/// The same lines for an engine result that was not applied (a free runner).
export function resultAdjustmentLines(result: AutoAdjustResult): AdjustmentLine[] {
	return ordered(result.changes.map((c) => ({ workoutId: c.workoutId, before: c.before, after: c.after })));
}

export function parseAdjustTrigger(raw: string): AutoAdjustTrigger | null {
	return TRIGGERS.find((t) => t === raw) ?? null;
}

/// The adjustment the card shows: the plan's newest one, when it was made in
/// the last `ADJUSTMENT_CARD_DAYS`, is not reverted and has at least one line
/// to show. Null otherwise. An older one never stands in for a newest one
/// that was reverted or that this build cannot read: it is not what last
/// changed the plan, and right after Keep the original week it would read as
/// the change the runner just turned down.
export function latestAdjustment(rows: readonly AdjustmentRow[], nowMs: number): AdjustmentView | null {
	const newest = rows
		.map((r) => ({ row: r, at: Date.parse(r.created_at) }))
		.filter((r) => Number.isFinite(r.at))
		.sort((a, b) => b.at - a.at)[0];
	if (!newest || newest.row.reverted_at != null) return null;
	if (nowMs - newest.at >= ADJUSTMENT_CARD_DAYS * DAY_MS) return null;
	const trigger = parseAdjustTrigger(newest.row.trigger);
	const lines = storedAdjustmentLines(newest.row.changes);
	if (!trigger || lines.length === 0) return null;
	return {
		id: newest.row.id,
		trigger,
		occurrenceKey: newest.row.occurrence_key,
		createdAtMs: newest.at,
		lines,
		changeCount: Array.isArray(newest.row.changes) ? newest.row.changes.length : lines.length,
	};
}

/// True while the card shown answers the miss the missed-workout prompt would
/// ask about, so the page shows one card for it, not two.
export function adjustmentCoversRecentMiss(view: AdjustmentView | null, nowMs: number): boolean {
	return view != null && nowMs - view.createdAtMs < ADJUSTMENT_COVERS_MISS_DAYS * DAY_MS;
}

/// True when this occurrence was already adjusted on the server, reverted or
/// not: the engine's result for it is neither applied nor described again.
export function occurrenceHandled(rows: readonly AdjustmentRow[], occurrenceKey: string): boolean {
	return rows.some((r) => r.occurrence_key === occurrenceKey);
}

/// What a failed `apply_plan_adjustment` or `revert_plan_adjustment` means:
///  - `pro_required` (PADJ1): the runner is not Pro; describe, do not write;
///  - `coach_assigned_plan` (PADJ2): a coach's plan never adjusts itself;
///  - `stale` (PADJ3): the plan changed under the engine; read it again;
///  - `refused` (22023, 42501): the server's rules or ownership said no;
///  - `failed`: anything else, the network included.
export type AdjustErrorKind = 'pro_required' | 'coach_assigned_plan' | 'stale' | 'refused' | 'failed';

export function adjustErrorKind(err: unknown): AdjustErrorKind {
	const code = typeof err === 'object' && err !== null ? (err as { code?: unknown }).code : undefined;
	switch (code) {
		case 'PADJ1':
			return 'pro_required';
		case 'PADJ2':
			return 'coach_assigned_plan';
		case 'PADJ3':
			return 'stale';
		case '22023':
		case '42501':
			return 'refused';
		default:
			return 'failed';
	}
}

const ISO_DAY = /^\d{4}-\d{2}-\d{2}$/;

/// The mark "Keep the plan as it is" leaves on `plan_break_dismissed`. The
/// pref is also written, without it, when the runner accepts a break change.
export const BREAK_ANSWER_KEPT = 'kept';

/// True when the answered break was dismissed, not accepted. Accepting
/// already reshaped the plan, so easing the week back on top of it would cut
/// the weeks the runner just approved. A pref with no mark (an accepted
/// change, or one written before the mark existed) reads as accepted.
export function breakKeptAsIs(dismissedPref: unknown): boolean {
	return (
		typeof dismissedPref === 'object' &&
		dismissedPref !== null &&
		!Array.isArray(dismissedPref) &&
		(dismissedPref as Record<string, unknown>).answer === BREAK_ANSWER_KEPT
	);
}

/// The `pause` the plan page hands `autoAdjustPlan`, or null. A plan resumed
/// on this page comes first (`resumed`: the day it was paused to the day it
/// was resumed; the server keeps no record of a finished pause, so only the
/// page that resumed it knows). Otherwise it is the last break in this plan
/// the runner answered with "Keep the plan as it is" (`breakKeptAsIs`); a
/// break change they accepted is no pause. Never while the break offer is
/// showing or still loading: the runner has not yet chosen what to do with
/// the missed weeks.
export function autoAdjustPause(input: {
	planId: string;
	breakOfferQuiet: boolean;
	dismissedPref: unknown;
	resumed: { planId: string; fromIso: string; untilIso: string } | null;
}): { fromIso: string; untilIso: string } | null {
	if (!input.breakOfferQuiet) return null;
	const resumed = input.resumed?.planId === input.planId ? input.resumed : null;
	const kept = breakKeptAsIs(input.dismissedPref) ? input.dismissedPref : null;
	const found = resumed ?? breakWindow(null, kept, input.planId, '');
	if (!found || !ISO_DAY.test(found.fromIso) || !ISO_DAY.test(found.untilIso)) return null;
	if (found.fromIso > found.untilIso) return null;
	return { fromIso: found.fromIso, untilIso: found.untilIso };
}

/// What a link that opens a re-plan preview on the plan page (`?makeup=1`,
/// `?review=`) does when the plan may also adjust itself. A Pro runner's
/// automatic adjustment wins: the link waits for the check, and when the
/// adjustment card answers a recent miss it only opens the plan, as it does
/// under the break offer, so one miss is never changed twice. A free runner's
/// plan is never written, so their link opens its preview at once.
export type PreviewLinkAction = 'open' | 'wait' | 'plan_only';

export function previewLinkAction(input: {
	adjustActive: boolean;
	pro: boolean;
	checked: boolean;
	covers: boolean;
}): PreviewLinkAction {
	if (!input.adjustActive || !input.pro) return 'open';
	if (!input.checked) return 'wait';
	return input.covers ? 'plan_only' : 'open';
}

/// `handledKeys` of the engine input: every occurrence the plan already has
/// an adjustment for, reverted or not.
export function handledOccurrenceKeys(rows: readonly AdjustmentRow[]): string[] {
	return [...new Set(rows.map((r) => r.occurrence_key))];
}

/// `answeredIds` of the engine input: the workouts whose miss the runner
/// answered through the missed-workout prompt (`missed_ack_at`).
export function answeredWorkoutIds(
	workouts: readonly { id: string; missed_ack_at: string | null }[],
): string[] {
	return workouts.filter((w) => w.missed_ack_at != null).map((w) => w.id);
}

/// What Keep the original week did. `revert_plan_adjustment` returns how many
/// workouts it put back; a workout since run, skipped, changed or now in the
/// past stays as it is.
export type RevertOutcome = 'all' | 'some' | 'none';

export function revertOutcome(restored: number, changeCount: number): RevertOutcome {
	if (!(restored > 0)) return 'none';
	return restored < changeCount ? 'some' : 'all';
}

/// The one change a free runner is told about, and how many more there were:
/// the long run for a long-run make-up, otherwise the earliest change.
export function headlineChange(
	trigger: AutoAdjustTrigger,
	lines: readonly AdjustmentLine[],
): { line: AdjustmentLine; others: number } | null {
	if (lines.length === 0) return null;
	const long = trigger === 'missed_long_run' ? lines.find((l) => l.before.kind === 'long') : undefined;
	return { line: long ?? lines[0], others: lines.length - 1 };
}

/// How often one occurrence is applied again after the server called the
/// plan stale (`PADJ3`).
export const STALE_RETRIES = 1;

/// Which occurrences the card may still send to `apply_plan_adjustment` in
/// this visit. An occurrence is sent once. A stale refusal frees it for
/// `STALE_RETRIES` more tries, against the plan read again; a failed request
/// frees it for the runner's Try again; anything else keeps it spent.
export function createApplyAttempts(): {
	mayApply(key: string): boolean;
	begin(key: string): void;
	failed(key: string): void;
	/// True when the occurrence may be tried again.
	stale(key: string): boolean;
} {
	const spent = new Set<string>();
	const staleCount = new Map<string, number>();
	return {
		mayApply: (key) => !spent.has(key),
		begin: (key) => void spent.add(key),
		failed: (key) => void spent.delete(key),
		stale: (key) => {
			const n = (staleCount.get(key) ?? 0) + 1;
			staleCount.set(key, n);
			if (n > STALE_RETRIES) return false;
			spent.delete(key);
			return true;
		},
	};
}
