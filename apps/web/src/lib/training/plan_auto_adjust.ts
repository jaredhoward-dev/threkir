/**
 * The Pro plan that adjusts itself around missed sessions (issue #1753): the
 * client runs `autoAdjustPlan` when the runner opens the app, and for a Pro
 * runner sends a non-null result to the `apply_plan_adjustment` RPC, which
 * re-checks it against the stored plan before writing. A free runner's client
 * only describes the result. The free re-plan suggestions (`plan_replan.ts`,
 * `plan_adaptive_replan.ts`) are separate and unchanged.
 *
 * Mirrors `apps/mobile_android/lib/plan_auto_adjust.dart` — keep in lockstep.
 */

import type { ReplanWeek } from './plan_replan';

export type AutoAdjustTrigger = 'missed_session' | 'missed_long_run' | 'missed_days' | 'pause_return';

export type AutoAdjustReason =
	| 'make_up_long'
	| 'move_key_session'
	| 'drop_key_session'
	| 'reduce_after_gap'
	| 'ramp_after_pause';

export interface AutoAdjustWorkoutState {
	/// ISO date (YYYY-MM-DD).
	scheduledDate: string;
	kind: string;
	targetDistanceM: number | null;
}

export interface AutoAdjustChange {
	workoutId: string;
	reason: AutoAdjustReason;
	before: AutoAdjustWorkoutState;
	after: AutoAdjustWorkoutState;
}

export interface AutoAdjustResult {
	trigger: AutoAdjustTrigger;
	/// The plan week the adjustment changed.
	weekIndex: number;
	/// The same missed session must always produce the same key: the server
	/// applies one adjustment per plan and key, so a second open of the app, or
	/// a second device, gets the first one back instead of adjusting again.
	occurrenceKey: string;
	changes: AutoAdjustChange[];
}

export interface AutoAdjustInput {
	planId: string;
	weeks: ReplanWeek[];
	/// ISO today (YYYY-MM-DD) in the runner's time zone.
	todayIso: string;
	/// The pause the runner has just come back from, if any.
	pause?: { fromIso: string; untilIso: string } | null;
}

/// Type aliases, not interfaces: only an alias gets the implicit index
/// signature the generated `Json` argument of the RPC needs.
export type AutoAdjustWorkoutStateJson = {
	scheduled_date: string;
	kind: string;
	target_distance_m: number | null;
};

export type AutoAdjustChangeJson = {
	workout_id: string;
	reason: AutoAdjustReason;
	before: AutoAdjustWorkoutStateJson;
	after: AutoAdjustWorkoutStateJson;
};

export function autoAdjustPlan(input: AutoAdjustInput): AutoAdjustResult | null {
	return null;
}

function stateJson(state: AutoAdjustWorkoutState): AutoAdjustWorkoutStateJson {
	return {
		scheduled_date: state.scheduledDate,
		kind: state.kind,
		target_distance_m: state.targetDistanceM,
	};
}

/// `p_changes` of `apply_plan_adjustment`.
export function autoAdjustChangesJson(result: AutoAdjustResult): AutoAdjustChangeJson[] {
	return result.changes.map((c) => ({
		workout_id: c.workoutId,
		reason: c.reason,
		before: stateJson(c.before),
		after: stateJson(c.after),
	}));
}
