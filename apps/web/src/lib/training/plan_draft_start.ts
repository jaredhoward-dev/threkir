// A whole training plan a connected app drafted, read for the "Start plan"
// card (issue #1672 C5/C8, decisions § 3113). Parity pair with mobile
// `plan_draft_start.dart` (docs/architecture/parity_pairs.md).
//
// `training_plan_drafts` stores the plan and weeks as create_training_plan
// takes them, the grade's reasons, and the plans starting it would end.
// start_drafted_plan refuses with SQLSTATE PLND1 and a stable key in
// `details`; this module turns each into a reason the app can say.

export interface PlanDraftSummary {
	name: string;
	goalEvent: string | null;
	goalDistanceM: number | null;
	startDate: string | null;
	endDate: string | null;
	weeks: number;
	daysPerWeek: number;
	totalM: number;
}

function isRecord(v: unknown): v is Record<string, unknown> {
	return typeof v === 'object' && v !== null && !Array.isArray(v);
}

function isoDate(v: unknown): string | null {
	return typeof v === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(v) ? v : null;
}

function finite(v: unknown): number | null {
	return typeof v === 'number' && Number.isFinite(v) ? v : null;
}

export function planDraftSummary(plan: unknown, weeks: unknown): PlanDraftSummary {
	const p = isRecord(plan) ? plan : {};
	const ws = Array.isArray(weeks) ? weeks.filter(isRecord) : [];
	let totalM = 0;
	for (const w of ws) {
		const workouts = Array.isArray(w.workouts) ? w.workouts.filter(isRecord) : [];
		const planned = workouts.reduce(
			(sum, wo) => sum + (wo.kind === 'rest' ? 0 : Math.max(finite(wo.target_distance_m) ?? 0, 0)),
			0,
		);
		totalM += planned > 0 ? planned : Math.max(finite(w.target_volume_m) ?? 0, 0);
	}
	return {
		name: typeof p.name === 'string' ? p.name : '',
		goalEvent: typeof p.goal_event === 'string' ? p.goal_event : null,
		goalDistanceM: finite(p.goal_distance_m),
		startDate: isoDate(p.start_date),
		endDate: isoDate(p.end_date),
		weeks: ws.length,
		daysPerWeek: Math.max(Math.round(finite(p.days_per_week) ?? 0), 0),
		totalM,
	};
}

export type PlanDraftReason =
	| { code: 'week_load_elevated'; week: number }
	| { code: 'hard_days_adjacent'; first: string; second: string }
	| { code: 'history_too_short' }
	| { code: 'more_near_race'; date: string }
	| { code: 'race_dropped'; date: string }
	| { code: 'race_moved'; from: string; to: string }
	| { code: 'replaces_plan'; name: string }
	| { code: 'trims_plan'; name: string; endsOn: string | null }
	| { code: 'other' };

/// The reasons a draft needs the runner's yes, in the order the grader gave
/// them; one the app does not know is `other`, never its raw code.
export function planDraftReasons(reasons: unknown): PlanDraftReason[] {
	if (!Array.isArray(reasons)) return [];
	const out: PlanDraftReason[] = [];
	for (const r of reasons) {
		if (!isRecord(r)) continue;
		const date = isoDate(r.date);
		switch (r.code) {
			case 'week_load_elevated':
			case 'week_load_high': {
				const week = finite(r.week);
				out.push(week != null ? { code: 'week_load_elevated', week } : { code: 'other' });
				break;
			}
			case 'hard_days_adjacent': {
				const [first, second] = Array.isArray(r.dates) ? r.dates.map(isoDate) : [];
				out.push(first && second ? { code: 'hard_days_adjacent', first, second } : { code: 'other' });
				break;
			}
			case 'history_too_short':
				out.push({ code: 'history_too_short' });
				break;
			case 'more_near_race':
			case 'race_dropped':
				out.push(date ? { code: r.code, date } : { code: 'other' });
				break;
			case 'race_moved': {
				const from = isoDate(r.from);
				const to = isoDate(r.to);
				out.push(from && to ? { code: 'race_moved', from, to } : { code: 'other' });
				break;
			}
			case 'replaces_plan':
				out.push({ code: 'replaces_plan', name: typeof r.name === 'string' ? r.name : '' });
				break;
			case 'trims_plan':
				out.push({ code: 'trims_plan', name: typeof r.name === 'string' ? r.name : '', endsOn: isoDate(r.ends_on) });
				break;
			default:
				out.push({ code: 'other' });
		}
	}
	return out;
}

export type PlanDraftRefusal = 'expired' | 'gone' | 'planChanged' | 'regraded' | 'needsYes';

/// The reason start_drafted_plan refused, from the error's SQLSTATE and
/// `details`, or null when it is not one of its refusals.
export function planDraftRefusal(code: unknown, details: unknown): PlanDraftRefusal | null {
	if (code !== 'PLND1') return null;
	switch (details) {
		case 'expired':
			return 'expired';
		case 'not_open':
		case 'not_found':
			return 'gone';
		case 'plan_changed':
			return 'planChanged';
		case 'regraded':
			return 'regraded';
		case 'needs_yes':
			return 'needsYes';
		default:
			return null;
	}
}

export interface PlanDraftStartResult {
	outcome: 'started' | 'sent_to_coach';
	planId: string | null;
}

export function parsePlanDraftStart(raw: unknown): PlanDraftStartResult | null {
	if (!isRecord(raw)) return null;
	if (raw.outcome !== 'started' && raw.outcome !== 'sent_to_coach') return null;
	return { outcome: raw.outcome, planId: typeof raw.plan_id === 'string' ? raw.plan_id : null };
}
