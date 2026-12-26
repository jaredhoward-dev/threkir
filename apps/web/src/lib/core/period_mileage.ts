/// Pure month and year bucketing for the dashboard's mileage chart.
///
/// Buckets are keyed by a locale-independent `YYYY-MM` / `YYYY` of the
/// runner's local calendar and emitted oldest first, whatever order the runs
/// arrive in; only the labels are localised.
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
	locale?: string,
): PeriodBar[] {
	const groups = new Map<string, { start: Date; distance_m: number }>();
	for (const run of runs) {
		const d = new Date(run.started_at);
		const key =
			view === 'monthly'
				? `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`
				: String(d.getFullYear());
		const cur = groups.get(key);
		if (cur) {
			cur.distance_m += run.distance_m;
		} else {
			groups.set(key, {
				start: new Date(d.getFullYear(), view === 'monthly' ? d.getMonth() : 0, 1),
				distance_m: run.distance_m,
			});
		}
	}

	const partialFrom =
		coveredFrom === null
			? null
			: coveredFrom.toLocaleDateString(locale, { day: 'numeric', month: 'short' });

	return Array.from(groups.entries())
		.sort(([a], [b]) => a.localeCompare(b))
		.map(([key, g]) => ({
			week:
				view === 'monthly'
					? g.start.toLocaleDateString(locale, { month: 'short', year: 'numeric' })
					: key,
			axis:
				view === 'monthly' ? g.start.toLocaleDateString(locale, { month: 'short' }) : key,
			distance_m: Math.round(g.distance_m),
			partialFrom:
				coveredFrom !== null && g.start.getTime() < coveredFrom.getTime()
					? partialFrom
					: null,
		}));
}
