// The connected-app changes to the plans the Coach reads (issue #1672 J4,
// decisions § 3116), so the Coach can say "Claude moved your tempo on
// Tuesday" instead of treating the change as the runner's own. Only the day,
// kind, size and skip of each workout are sent: never notes or steps, which
// may carry a heart-rate target.
import type { SupabaseClient } from '@supabase/supabase-js';
import { TABLES } from '../core/schema';
import { dbError } from '../core/supabase_error';
import { clientDisplayName } from '../oauth/client_name';
import { planAppChangeLines, type PlanAppWorkoutState } from '../training/plan_app_change';

export const COACH_PLAN_APP_CHANGES_DAYS = 14;
export const COACH_PLAN_APP_CHANGES_CAP = 5;

export interface PlanAppChangeRow {
	plan_id: string;
	client_name: string | null;
	changes: unknown;
	goal?: unknown;
	created_at: string;
	undone_at: string | null;
}

interface CoachWorkoutState {
	date: string;
	kind: string;
	distance_m: number | null;
	duration_s: number | null;
	skipped: boolean;
}

function state(s: PlanAppWorkoutState): CoachWorkoutState {
	return {
		date: s.scheduledDate,
		kind: s.kind,
		distance_m: s.distanceM,
		duration_s: s.durationS,
		skipped: s.skipped,
	};
}

/// One entry per saved change: which app, when, whether the runner undid it,
/// what moved and any new goal time. `app` is null when the app's name was not recorded.
export function coachPlanAppChanges(rows: readonly PlanAppChangeRow[]): Record<string, unknown>[] {
	return rows.map((r) => {
		const { goal, lines } = planAppChangeLines(r.changes, r.goal);
		return {
			plan_id: r.plan_id,
			app: clientDisplayName(r.client_name),
			made_at: r.created_at,
			undone_at: r.undone_at,
			...(goal && { goal_time: { before_s: goal.beforeS, after_s: goal.afterS, paces_follow: goal.pacesFollow } }),
			changes: lines.map((l) =>
				'before' in l
					? { change: l.kind, before: state(l.before), after: state(l.after) }
					: { change: l.kind, after: state(l.after) },
			),
		};
	});
}

export async function loadPlanAppChanges(
	supabase: SupabaseClient,
	userId: string,
	planIds: readonly string[],
	now = Date.now(),
): Promise<Record<string, unknown>[]> {
	if (planIds.length === 0) return [];
	const since = new Date(now - COACH_PLAN_APP_CHANGES_DAYS * 86_400_000).toISOString();
	const { data, error } = await supabase
		.from(TABLES.plan_changes)
		.select('plan_id, client_name, changes, goal, created_at, undone_at')
		.eq('user_id', userId)
		.in('plan_id', [...planIds])
		.gte('created_at', since)
		.order('created_at', { ascending: false })
		.limit(COACH_PLAN_APP_CHANGES_CAP);
	if (error) throw dbError(error);
	return coachPlanAppChanges((data ?? []) as PlanAppChangeRow[]);
}
