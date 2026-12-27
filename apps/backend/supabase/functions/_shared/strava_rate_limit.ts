// When Strava will take requests again after a 429.
//
// Strava sends no wait of its own. It documents two limits and their resets:
// the short one on the quarter hour, the daily one at midnight UTC, each
// reported as "<15-minute>,<daily>" in a limit and a usage header, once for
// all requests and once for reads
// (https://developers.strava.com/docs/rate-limits/, decisions § 3349).

const QUARTER_HOUR_MS = 15 * 60_000;
const DAY_MS = 86_400_000;

const HEADER_PAIRS = [
	['X-RateLimit-Limit', 'X-RateLimit-Usage'],
	['X-ReadRateLimit-Limit', 'X-ReadRateLimit-Usage'],
] as const;

function pair(raw: string | null): [number, number] | null {
	const m = raw?.match(/^\s*(\d+)\s*,\s*(\d+)\s*$/);
	return m ? [Number(m[1]), Number(m[2])] : null;
}

/// The instant the limit the headers show as spent resets, or null when they
/// show none: a 503, a missing header or one that does not parse is an unknown
/// wait, never a guessed one.
export function stravaLimitResetsAt(headers: Headers, now: number): number | null {
	let quarterSpent = false;
	for (const [limitName, usageName] of HEADER_PAIRS) {
		const limit = pair(headers.get(limitName));
		const usage = pair(headers.get(usageName));
		if (!limit || !usage) continue;
		if (usage[1] >= limit[1]) return (Math.floor(now / DAY_MS) + 1) * DAY_MS;
		if (usage[0] >= limit[0]) quarterSpent = true;
	}
	return quarterSpent ? (Math.floor(now / QUARTER_HOUR_MS) + 1) * QUARTER_HOUR_MS : null;
}

/// Whole seconds until `resetsAt`, for an answer's `retry_after_s`.
export function secondsUntil(resetsAt: number | null, now: number): number | null {
	return resetsAt === null ? null : Math.max(1, Math.ceil((resetsAt - now) / 1000));
}
