/// How long one run can last, and the entry rules for a typed duration.
/// Shared with `packages/core_models/lib/src/run_duration.dart`: keep the two
/// in lockstep — constants, algorithm, edge cases, and test counts.
///
/// Nothing bounded a manual duration at any layer, so a runner who typed
/// "12333" into the Hours box saved a 2 km run lasting 12,333 hours and every
/// weekly total, recap and challenge that summed it read the same absurd
/// number (issue #1300 § 5, decisions § 2359).

/// Ten days. The longest single efforts this product records are multi-day
/// ultras — the Moab 240's cutoff is 112 h, the longest plausible push about
/// five days — so ten days refuses no real activity and refuses every typo
/// that lands an hours figure in the thousands. `runs_duration_s_max_check`
/// on the server holds the same literal.
export const MAX_RUN_DURATION_S = 864_000;

/// 1 km/h. A typed duration this slow for its distance is almost certainly a
/// figure in the wrong box, so the form asks before saving rather than
/// refusing. By Naismith's rule (5 km/h, plus an hour per 600 m climbed) a
/// sustained 45 % grade still moves about 1.15 km/h along the slope; only
/// vertical-kilometre terrain near 60 % drops under 1 km/h, and that rare case
/// gets the question, not a refusal. A 240-mile ultra finishing at its 112 h
/// cutoff averages 3.4 km/h.
export const SLOW_PACE_CONFIRM_S_PER_KM = 3600;

/// The fastest pace taken as human, in seconds per km, by the least distance it
/// holds from. Each step sits a few percent past the world record for its
/// distance (marathon 1:59:30, 169.9 s/km, against 163), so a real run never
/// meets it, and nobody averages faster over a longer distance than the record
/// for a shorter one, so a step holds until the next. Walks and hikes are held
/// to race walking, rides to time trials and descents. The SQL half is
/// `private.fastest_plausible_s_per_km` (decisions § 3114).
const FASTEST_S_PER_KM: Record<'foot' | 'walk' | 'cycle', readonly (readonly [number, number])[]> = {
	foot: [
		[300_000, 260],
		[160_000, 235],
		[100_000, 210],
		[50_000, 185],
		[42_000, 163],
		[21_000, 155],
		[10_000, 150],
		[5_000, 145],
		[3_000, 140],
		[1_500, 130],
		[800, 120],
		[400, 103],
		[0, 90],
	],
	walk: [
		[50_000, 240],
		[20_000, 220],
		[10_000, 215],
		[0, 200],
	],
	cycle: [
		[500_000, 78],
		[100_000, 60],
		[50_000, 57],
		[20_000, 50],
		[0, 36],
	],
};

/// The phone's Add run date picker starts here, and the server refuses an
/// earlier run from Claude.
export const EARLIEST_RUN_YEAR = 2000;

/// Input widths. Three hour digits hold 240 h, the whole bound; two are the
/// most 0–59 ever needs.
export const HOURS_MAX_DIGITS = 3;
export const MINUTES_SECONDS_MAX_DIGITS = 2;

export type ManualDurationError =
	| 'invalid'
	| 'minutesOutOfRange'
	| 'secondsOutOfRange'
	| 'zero'
	| 'tooLong';

export type ManualDurationResult =
	| { ok: true; seconds: number }
	| { ok: false; error: ManualDurationError };

const DIGITS = /^\d*$/;

/// Past nine significant digits a box is over every bound, and Dart's
/// `int.parse` would throw where `Number` returns Infinity — so both halves
/// read it as this one value instead.
const OVERFLOW = 1_000_000_000;

function part(raw: string): number | null {
	const t = raw.trim();
	if (!DIGITS.test(t)) return null;
	if (t.replace(/^0+/, '').length > 9) return OVERFLOW;
	return t === '' ? 0 : Number(t);
}

/// Grade the three boxes of a typed duration. An empty box reads as 0; any
/// character other than a digit is `invalid`, so a sign or a decimal point can
/// never be read as something else. Minutes and seconds are clock fields, 0–59.
export function validateManualDuration(
	hours: string,
	minutes: string,
	seconds: string,
): ManualDurationResult {
	const h = part(hours);
	const m = part(minutes);
	const s = part(seconds);
	if (h === null || m === null || s === null) return { ok: false, error: 'invalid' };
	if (m > 59) return { ok: false, error: 'minutesOutOfRange' };
	if (s > 59) return { ok: false, error: 'secondsOutOfRange' };
	const total = h * 3600 + m * 60 + s;
	if (total <= 0) return { ok: false, error: 'zero' };
	if (total >= MAX_RUN_DURATION_S) return { ok: false, error: 'tooLong' };
	return { ok: true, seconds: total };
}

/// The read-side bound: a stored duration a total may sum. A row outside it
/// predates the CHECK (or reached the table before it was validated) and
/// contributes nothing to a duration aggregate rather than swamping it. The
/// bound itself is outside: exactly `MAX_RUN_DURATION_S` is the placeholder
/// the 20271218000002 repair stored over such a row (decisions § 2464), so
/// it is left out with them, and the form refuses it for the same reason.
export function isPlausibleRunDuration(durationS: number): boolean {
	return Number.isFinite(durationS) && durationS >= 0 && durationS < MAX_RUN_DURATION_S;
}

/// Whether a typed duration is slower than `SLOW_PACE_CONFIRM_S_PER_KM` over
/// its distance. False with no distance — there is no pace to judge.
export function isImplausiblySlow(durationS: number, distanceM: number): boolean {
	if (!(distanceM > 0) || !(durationS > 0)) return false;
	return durationS / (distanceM / 1000) > SLOW_PACE_CONFIRM_S_PER_KM;
}

export function fastestPlausibleSecPerKm(activityType: string, distanceM: number): number {
	const steps =
		activityType === 'cycle'
			? FASTEST_S_PER_KM.cycle
			: activityType === 'walk' || activityType === 'hike'
				? FASTEST_S_PER_KM.walk
				: FASTEST_S_PER_KM.foot;
	return (steps.find(([from]) => distanceM >= from) ?? steps[steps.length - 1])[1];
}

/// Whether a typed time is faster than any person has gone that distance, so
/// the form refuses it: a 10-minute 5 km would otherwise become the runner's
/// record. False with no distance or time, as there is no pace to judge.
export function isImpossiblyFast(
	activityType: string,
	durationS: number,
	distanceM: number,
): boolean {
	if (!(distanceM > 0) || !(durationS > 0)) return false;
	return durationS < (distanceM / 1000) * fastestPlausibleSecPerKm(activityType, distanceM);
}
