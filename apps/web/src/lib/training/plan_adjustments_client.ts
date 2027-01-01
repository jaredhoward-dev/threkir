/**
 * The server side of the plan that adjusts itself (issue #1753): a plan's
 * recorded adjustments, `apply_plan_adjustment` and `revert_plan_adjustment`.
 * A failure is thrown as a `DbError` carrying the SQLSTATE; read it with
 * `adjustErrorKind`.
 */

import { auth } from '../stores/auth.svelte';
import { supabase } from '../core/supabase';
import { TABLES } from '../core/schema';
import { dbError } from '../core/supabase_error';
import { autoAdjustChangesJson, type AutoAdjustResult } from './plan_auto_adjust';
import type { AdjustmentRow, PlanReturnState } from './plan_adjust_view';

export { adjustErrorKind, type AdjustErrorKind } from './plan_adjust_view';

/// At most one adjustment exists per missed occurrence, so this reaches back
/// months; an occurrence older than that is no longer one the engine raises.
const LIST_LIMIT = 40;

/// The plan's latest adjustments, newest first, reverted ones included: a
/// reverted occurrence must still be known so it is not applied or described
/// again.
export async function listPlanAdjustments(planId: string): Promise<AdjustmentRow[]> {
	const { data, error } = await supabase
		.from(TABLES.plan_adjustments)
		.select('id, trigger, week_index, occurrence_key, changes, created_at, reverted_at, restored_count')
		.eq('plan_id', planId)
		.order('created_at', { ascending: false })
		.limit(LIST_LIMIT);
	if (error) throw dbError(error);
	return data ?? [];
}

/// Read from the server because only it has every run of the account.
export async function planReturnState(planId: string): Promise<PlanReturnState> {
	const { data, error } = await supabase
		.rpc('plan_return_state', { p_plan_id: planId }, { get: true })
		.single();
	if (error) throw dbError(error);
	return { spent: data.spent, easedIds: data.eased_workout_ids };
}

/// True when `coachId` is a coach of the signed-in runner with an active
/// link: the one case in which the server tells that coach of an adjustment
/// to a plan they assigned and lets them read it (decisions § 3596, § 3612).
/// A former coach is neither told nor shown anything.
export async function coachLinkIsActive(coachId: string): Promise<boolean> {
	const userId = auth.user?.id;
	if (!userId || userId === coachId) return false;
	const { data, error } = await supabase
		.from(TABLES.coach_athletes)
		.select('id')
		.eq('coach_id', coachId)
		.eq('athlete_id', userId)
		.eq('status', 'active')
		.limit(1);
	if (error) throw dbError(error);
	return (data ?? []).length > 0;
}

const applying = new Map<string, Promise<string>>();

/// Applies an engine result and returns the adjustment's id. Two calls for
/// the same plan and occurrence while one is in flight share one request; the
/// server returns the existing id for a repeat after that.
export function applyPlanAdjustment(planId: string, result: AutoAdjustResult): Promise<string> {
	const key = `${planId}:${result.occurrenceKey}`;
	const running = applying.get(key);
	if (running) return running;
	const request = (async () => {
		const { data, error } = await supabase.rpc('apply_plan_adjustment', {
			p_plan_id: planId,
			p_trigger: result.trigger,
			p_week_index: result.weekIndex,
			p_occurrence_key: result.occurrenceKey,
			p_changes: autoAdjustChangesJson(result),
		});
		if (error) throw dbError(error);
		return data;
	})().finally(() => applying.delete(key));
	applying.set(key, request);
	return request;
}

/// "Keep the original week": puts back every workout the adjustment changed
/// that can still go back, and returns how many did. 0 when none could, or
/// when it was already reverted.
export async function revertPlanAdjustment(adjustmentId: string): Promise<number> {
	const { data, error } = await supabase.rpc('revert_plan_adjustment', { p_adjustment_id: adjustmentId });
	if (error) throw dbError(error);
	return data ?? 0;
}
