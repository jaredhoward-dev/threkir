/**
 * The coach's read of what a plan changed about itself (issue #1753,
 * decisions § 3612). Web only: the coach's view of an athlete's plan is a web
 * surface (decisions § 24), so this has no Dart twin. It reads the same
 * `plan_adjustments` rows through the runner's own line parser in
 * `plan_adjust_view`.
 */

import {
	parseAdjustTrigger,
	revertOutcome,
	storedAdjustmentLines,
	type AdjustmentLine,
	type AdjustmentRow,
	type RevertOutcome,
} from './plan_adjust_view';
import type { AutoAdjustTrigger } from './plan_auto_adjust';

/// How many adjustments the coach's card lists, newest first.
export const COACH_ADJUSTMENT_LIMIT = 10;

export interface CoachRevert {
	/// `unknown`: reverted before the server kept how many workouts went back.
	outcome: RevertOutcome | 'unknown';
	restored: number;
	total: number;
}

export interface CoachAdjustmentView {
	id: string;
	trigger: AutoAdjustTrigger;
	createdAtMs: number;
	lines: AdjustmentLine[];
	/// What Keep the original week did, null while the adjustment stands.
	/// Some of its workouts may not have gone back, so the lines stay listed
	/// beside the fact.
	revert: CoachRevert | null;
}

/// Who the server lets read a plan's adjustments besides its runner: the
/// coach the plan names, on a plan that is someone else's and not a template.
/// The server also needs the coaching link to be active; a coach without one
/// cannot open the plan at all.
export function coachSeesAdjustments(
	viewerId: string | null | undefined,
	plan: { user_id: string; is_template?: boolean | null; assigned_by_coach_id?: string | null } | null,
): boolean {
	if (!viewerId || !plan) return false;
	if (plan.is_template === true) return false;
	return plan.user_id !== viewerId && plan.assigned_by_coach_id === viewerId;
}

function coachRevert(row: AdjustmentRow, lineCount: number): CoachRevert | null {
	if (row.reverted_at == null) return null;
	const total = Array.isArray(row.changes) ? row.changes.length : lineCount;
	if (row.restored_count == null) return { outcome: 'unknown', restored: 0, total };
	return { outcome: revertOutcome(row.restored_count, total), restored: row.restored_count, total };
}

/// The server keeps a row whose every workout reads the same before and after
/// when a pause had nothing left to ease (decisions § 3667).
function changedSomething({ before, after }: AdjustmentLine): boolean {
	return JSON.stringify(before) !== JSON.stringify(after);
}

/// Every adjustment the card can describe, newest first, reverted ones
/// included. A row this build cannot read (an unknown trigger, a bad date, no
/// line that changed anything) is left out, not guessed at.
export function coachAdjustmentViews(
	rows: readonly AdjustmentRow[],
	limit: number = COACH_ADJUSTMENT_LIMIT,
): CoachAdjustmentView[] {
	const views: CoachAdjustmentView[] = [];
	for (const row of rows) {
		const createdAtMs = Date.parse(row.created_at);
		const trigger = parseAdjustTrigger(row.trigger);
		const lines = storedAdjustmentLines(row.changes).filter(changedSomething);
		if (!Number.isFinite(createdAtMs) || !trigger || lines.length === 0) continue;
		views.push({ id: row.id, trigger, createdAtMs, lines, revert: coachRevert(row, lines.length) });
	}
	return views
		.sort((a, b) => b.createdAtMs - a.createdAtMs || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0))
		.slice(0, Math.max(0, limit));
}

export type CoachCardState = 'loading' | 'failed' | 'none' | 'list';

/// What the card shows. A failed read is never "no changes": `failed` wins
/// over an empty list, and the first read shows `loading`, while a later one
/// keeps what is already on screen.
export function coachCardState(input: {
	loading: boolean;
	failed: boolean;
	loaded: boolean;
	count: number;
}): CoachCardState {
	if (input.failed) return 'failed';
	if (!input.loaded) return 'loading';
	if (input.loading && input.count === 0) return 'loading';
	return input.count > 0 ? 'list' : 'none';
}
