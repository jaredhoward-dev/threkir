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

/// The adjustment the card shows: the newest one not reverted, made in the
/// last `ADJUSTMENT_CARD_DAYS`, with at least one line to show. Null when
/// there is none, or when the newest one has a trigger this build does not
/// know (an older one is not shown in its place: it is not what last changed
/// the plan).
export function latestAdjustment(rows: readonly AdjustmentRow[], nowMs: number): AdjustmentView | null {
	const newest = rows
		.filter((r) => r.reverted_at == null)
		.map((r) => ({ row: r, at: Date.parse(r.created_at) }))
		.filter((r) => Number.isFinite(r.at) && nowMs - r.at < ADJUSTMENT_CARD_DAYS * DAY_MS)
		.sort((a, b) => b.at - a.at)[0];
	if (!newest) return null;
	const trigger = parseAdjustTrigger(newest.row.trigger);
	const lines = storedAdjustmentLines(newest.row.changes);
	if (!trigger || lines.length === 0) return null;
	return {
		id: newest.row.id,
		trigger,
		occurrenceKey: newest.row.occurrence_key,
		createdAtMs: newest.at,
		lines,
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

/// The `pause` the plan page hands `autoAdjustPlan`, or null. A plan resumed
/// on this page comes first (`resumed`: the day it was paused to the day it
/// was resumed; the server keeps no record of a finished pause, so only the
/// page that resumed it knows). Otherwise it is the break the runner last
/// answered in this plan (`plan_break_dismissed`). Never while the break
/// offer is showing or still loading: the runner has not yet chosen what to
/// do with the missed weeks.
export function autoAdjustPause(input: {
	planId: string;
	breakOfferQuiet: boolean;
	dismissedPref: unknown;
	resumed: { planId: string; fromIso: string; untilIso: string } | null;
}): { fromIso: string; untilIso: string } | null {
	if (!input.breakOfferQuiet) return null;
	const resumed = input.resumed?.planId === input.planId ? input.resumed : null;
	const found = resumed ?? breakWindow(null, input.dismissedPref, input.planId, '');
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
