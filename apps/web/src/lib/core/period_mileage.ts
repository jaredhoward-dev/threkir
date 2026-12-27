/// Pure month and year bucketing for the dashboard's mileage chart.
///
/// Buckets are keyed by a locale-independent count of months or years in the
/// runner's local calendar and emitted oldest first, whatever order the runs
/// arrive in; only the labels are localised.
///
/// The output is continuous, like the Week view's: every month or year from
/// the first run's to the one holding `now` gets a bucket, zero where nothing
/// was run, so time off reads as a gap and the last bar is always the current
/// period. Nothing is drawn before the first run, because an empty slot there
/// would claim a month off for a runner who had not started (decisions § 3350).
/// A run dated after the current period is dropped, as the Week view does: one
/// import with a wrong clock would otherwise stretch the axis out to its date.
///
/// The dashboard holds a bounded window of runs, not the history, and the
/// window starts on an arbitrary day. The month and the year that day falls in
/// are therefore drawn from only the part after it: a bar for "2024" that is
/// five days of December. `coveredFrom` is the window's start, and the bucket
/// it cuts carries `partialFrom`, the day its total starts, so the chart can
/// mark the bar and say so in words (decisions § 3346). Pass `null` when the
/// caller holds the whole history.

import type { WeekBar } from './weekly_mileage';

export interface PeriodBar extends WeekBar {
	/// The localised day this bar's total starts on when its month or year
	/// began before the caller's runs do; null when the whole period is covered.
	partialFrom: string | null;
}

export function bucketPeriodMileage(
	runs: { started_at: string; distance_m: number }[],
	view: 'monthly' | 'yearly',
	coveredFrom: Date | null,
	/// The window's right-hand edge, injected so a test can pin it.
	now: Date,
	locale?: string,
): PeriodBar[] {
	const monthly = view === 'monthly';
	const indexOf = (d: Date): number =>
		monthly ? d.getFullYear() * 12 + d.getMonth() : d.getFullYear();
	const startOf = (index: number): Date =>
		monthly ? new Date(Math.floor(index / 12), index % 12, 1) : new Date(index, 0, 1);

	const current = indexOf(now);
	const totals = new Map<number, number>();
	for (const run of runs) {
		const index = indexOf(new Date(run.started_at));
		if (index <= current) totals.set(index, (totals.get(index) ?? 0) + run.distance_m);
	}
	if (totals.size === 0) return [];

	const partialFrom =
		coveredFrom === null
			? null
			: coveredFrom.toLocaleDateString(locale, { day: 'numeric', month: 'short' });

	const bars: PeriodBar[] = [];
	for (let index = Math.min(...totals.keys()); index <= current; index++) {
		const start = startOf(index);
		bars.push({
			week: monthly
				? start.toLocaleDateString(locale, { month: 'short', year: 'numeric' })
				: String(index),
			axis: monthly ? start.toLocaleDateString(locale, { month: 'short' }) : String(index),
			distance_m: Math.round(totals.get(index) ?? 0),
			partialFrom:
				coveredFrom !== null && start.getTime() < coveredFrom.getTime() ? partialFrom : null,
		});
	}
	return bars;
}
