/// Shaping for the operator's Home metrics page (/admin/home-metrics, issue
/// #1362). Weeks are ISO weeks (Monday start) in UTC, as the RPCs count them.

/** The day the redesigned Home shipped (decisions § 2387). A Sunday, so its
 *  ISO week (from Monday 2 November) is mostly the old Home. */
export const HOME_REDESIGN_DATE = '2026-11-08';

function utcDay(iso: string): number {
	return Date.parse(`${iso}T00:00:00Z`);
}

/** Whether the ISO week starting `weekStart` (YYYY-MM-DD) contains `day`. */
export function weekContains(weekStart: string, day: string): boolean {
	const start = utcDay(weekStart);
	const d = utcDay(day);
	if (Number.isNaN(start) || Number.isNaN(d)) return false;
	return d >= start && d < start + 7 * 86_400_000;
}

/** Whether `weekStart` is the UTC ISO week `now` falls in. */
export function isCurrentWeek(weekStart: string, now: Date): boolean {
	return weekContains(weekStart, now.toISOString().slice(0, 10));
}

/** "2 Nov 2026" in the reader's locale, read as a UTC date. */
export function formatWeekStart(weekStart: string, locale: string): string {
	const instant = utcDay(weekStart);
	if (Number.isNaN(instant)) return weekStart;
	return new Intl.DateTimeFormat(locale, { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' }).format(
		instant,
	);
}

/** A one-decimal percentage, or null when the week had no denominator. */
export function formatPct(pct: number | null, locale: string): string | null {
	if (pct === null || !Number.isFinite(pct)) return null;
	return new Intl.NumberFormat(locale, { style: 'percent', minimumFractionDigits: 1, maximumFractionDigits: 1 }).format(
		pct / 100,
	);
}

/** The kinds `happening_near` blends, in the order the Near you section lists
 *  them (issue #1596), each with the supply count that feeds it. */
export const SUPPLY_KINDS = [
	'public_upcoming_events',
	'located_public_clubs',
	'upcoming_verified_races',
	'open_park_courses',
	'discoverable_routes',
] as const;

export type SupplyKind = (typeof SUPPLY_KINDS)[number];

export type NearYouSupplyCounts = Record<SupplyKind, number>;

/** The counts in blend order, for the table. */
export function supplyRows(supply: NearYouSupplyCounts): { kind: SupplyKind; count: number }[] {
	return SUPPLY_KINDS.map((kind) => ({ kind, count: supply[kind] }));
}

/** Whether the blend leans on place-bound content that needs no other users
 *  (park courses and routes) more than on what clubs have posted (events and
 *  clubs). The question the supply check exists to answer. */
export function leansOnContent(supply: NearYouSupplyCounts): boolean {
	const social = supply.public_upcoming_events + supply.located_public_clubs;
	const content = supply.open_park_courses + supply.discoverable_routes;
	return content > social;
}

/** What a new account can do in its first 7 days, in the order the cohort
 *  table shows it (issue #1596); `any_action` is at least one of the four. */
export const ACTIVATION_ACTIONS = ['rsvped', 'joined_club', 'saved_route', 'recorded_run', 'any_action'] as const;

export type ActivationAction = (typeof ACTIVATION_ACTIONS)[number];

export type ActivationCohort = Record<ActivationAction, number> & { complete: boolean; new_accounts: number };

/** The share of a cohort that did something, as a percentage. Null while the
 *  cohort's 7 days are still running (a count that is still rising is not a
 *  rate) and for a week with no new accounts. */
export function activationPct(count: number, cohort: { complete: boolean; new_accounts: number }): number | null {
	if (!cohort.complete || cohort.new_accounts <= 0) return null;
	return (100 * count) / cohort.new_accounts;
}

/** One cohort's cells in column order, each count with its share. */
export function activationCells(cohort: ActivationCohort): { action: ActivationAction; count: number; pct: number | null }[] {
	return ACTIVATION_ACTIONS.map((action) => ({
		action,
		count: cohort[action],
		pct: activationPct(cohort[action], cohort),
	}));
}
