/// Deterministic ordering for the event live-leaderboard.
///
/// Sorting by distance alone leaves runners who share a distance in an
/// arbitrary, fetch-order-dependent position, so two consecutive
/// refreshes can swap their ranks and the board visibly jitters. The
/// tie-break makes the order a total order: furthest first, then —
/// among runners at the same distance — the one with the lower elapsed
/// time (they covered it faster), then the user_id as a final stable
/// discriminator so the result is identical on every client and every
/// refresh.
///
/// `distance_m` / `elapsed_s` are nullable on a ping (a watch may push
/// raw GPS with no odometer); a missing distance sorts to the back
/// (treated as 0) and a missing elapsed sorts after a present one
/// (treated as +Infinity) so a partial ping never jumps the board.

/// What the live board draws of a runner's newest ping. The heart rate and the
/// race's own keys stay on the server.
export const RACE_BOARD_COLS =
	'user_id, at, lat, lng, distance_m, elapsed_s, coarse, since_start_line_s' as const;
/// What a trail behind a runner needs; the server orders it.
export const RACE_TRAIL_COLS = 'user_id, lat, lng' as const;

export interface LeaderboardSortable {
	user_id: string;
	distance_m: number | null;
	elapsed_s: number | null;
}

export function compareLeaderboard(a: LeaderboardSortable, b: LeaderboardSortable): number {
	const byDistance = (b.distance_m ?? 0) - (a.distance_m ?? 0);
	if (byDistance !== 0) return byDistance;
	// Compared, not subtracted: two runners who both lack an elapsed time gave
	// Infinity - Infinity = NaN, and `NaN !== 0` short-circuited the user_id
	// discriminator this module exists to reach.
	const aElapsed = a.elapsed_s ?? Infinity;
	const bElapsed = b.elapsed_s ?? Infinity;
	if (aElapsed !== bElapsed) return aElapsed - bElapsed;
	return a.user_id < b.user_id ? -1 : a.user_id > b.user_id ? 1 : 0;
}
