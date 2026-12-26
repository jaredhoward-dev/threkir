// What the Coach is told so it agrees with the Threkir connector about the same
// runner (issue #1672 J1). The Coach is first-party and reads every source; the
// connector leaves four out. So the Coach's weekly totals count every run, on
// the runner's own week and time zone as the connector's do, and carry how much
// of each week a connected assistant cannot see, so the Coach can explain a difference.

import { isKnownTimeZone, wallClockIn } from '../social/zoned_time';

/// The connector's `EXCLUDED_RUN_SOURCES` (functions/mcp/lib.ts) and
/// `private.mcp_source_hidden`; `connector_view.test.ts` holds them equal.
export const CONNECTOR_HIDDEN_RUN_SOURCES: ReadonlySet<string> = new Set([
	'healthkit',
	'healthconnect',
	'strava',
	'garmin',
]);

export function hiddenFromConnector(source: unknown): boolean {
	return typeof source === 'string' && CONNECTOR_HIDDEN_RUN_SOURCES.has(source);
}

/// The `time_zone` pref when it names a zone, else UTC, as the connector reads it.
export function runnerZone(pref: unknown): string {
	return typeof pref === 'string' && isKnownTimeZone(pref) ? pref : 'UTC';
}

/// The runner's calendar date (YYYY-MM-DD) an instant falls on in `zone`.
export function runnerDate(iso: string, zone: string): string | null {
	const ms = Date.parse(iso);
	if (!Number.isFinite(ms)) return null;
	const { year, month, day } = wallClockIn(ms, zone);
	return `${String(year).padStart(4, '0')}-${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
}

function addDays(iso: string, days: number): string {
	return new Date(Date.parse(`${iso}T00:00:00Z`) + days * 86_400_000).toISOString().slice(0, 10);
}

/// The first day of the week holding `iso`, as the connector's `weekStartDate`.
export function weekStartOf(iso: string, weekStartDay: unknown): string {
	const dow = new Date(`${iso}T00:00:00Z`).getUTCDay();
	const offset = weekStartDay === 'sunday' ? dow : (dow + 6) % 7;
	return addDays(iso, -offset);
}

export interface CoachWeekTotal {
	week_start: string;
	in_progress: boolean;
	activities: number;
	distance_m: number;
	/// Of the above, the activities from a source the connector cannot read.
	connector_cannot_see_activities: number;
	connector_cannot_see_m: number;
}

export interface WeekRun {
	started_at: string;
	distance_m: number | null;
	source?: string | null;
}

/// The day the weekly window starts on, so the read can be bounded by it.
export function weeklyWindowStart(todayIso: string, weekStartDay: unknown, weeks: number): string {
	return addDays(weekStartOf(todayIso, weekStartDay), -7 * (weeks - 1));
}

/// Whether the read behind the weekly totals returned every run, in the words
/// of the connector's `get_weekly_totals`. A read that filled its cap is cut
/// at the oldest end.
export function weeklyCoverage(read: number, cap: number): { complete: boolean; partial_because: string[] } {
	const partial_because = read >= cap ? ['too_many_activities'] : [];
	return { complete: partial_because.length === 0, partial_because };
}

/// Newest week first, every week in the window present even when empty, each
/// run on the day it started in the runner's zone, as the connector's
/// `weeklyTotals` places it.
export function coachWeeklyTotals(
	runs: readonly WeekRun[],
	todayIso: string,
	zone: string,
	weekStartDay: unknown,
	weeks: number,
): CoachWeekTotal[] {
	const first = weeklyWindowStart(todayIso, weekStartDay, weeks);
	const current = weekStartOf(todayIso, weekStartDay);
	const acc = new Map<string, CoachWeekTotal>();
	for (let i = 0; i < weeks; i++) {
		const start = addDays(first, 7 * i);
		acc.set(start, {
			week_start: start,
			in_progress: start === current,
			activities: 0,
			distance_m: 0,
			connector_cannot_see_activities: 0,
			connector_cannot_see_m: 0,
		});
	}
	for (const r of runs) {
		const day = runnerDate(r.started_at, zone);
		if (day === null || day < first || day > todayIso) continue;
		const w = acc.get(weekStartOf(day, weekStartDay));
		if (!w) continue;
		const m = r.distance_m != null && Number.isFinite(r.distance_m) ? r.distance_m : 0;
		w.activities += 1;
		w.distance_m += m;
		if (hiddenFromConnector(r.source)) {
			w.connector_cannot_see_activities += 1;
			w.connector_cannot_see_m += m;
		}
	}
	return [...acc.values()].reverse().map((w) => ({
		...w,
		distance_m: Math.round(w.distance_m),
		connector_cannot_see_m: Math.round(w.connector_cannot_see_m),
	}));
}
