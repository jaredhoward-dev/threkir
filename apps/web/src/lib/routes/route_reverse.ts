/**
 * A saved route run the other way: its line, its climb, its markers and their
 * times, flipped together so no surface can flip one and not another.
 *
 * A view, never a save. The route row keeps its own direction and its id, and
 * a run on the reversed line links to that id: route coverage already counts
 * a run in either direction (decisions § 3011).
 *
 * What does not mirror is dropped rather than guessed (decisions § 3015). A
 * cut-off or a target counted from the start belongs to the route's own
 * direction: the far aid station's "5 h" says nothing about reaching it first.
 * A cut-off given as a time of day is when that place shuts, whichever way it
 * is reached, so it stays with its place.
 *
 * Twin of `apps/mobile_android/lib/route_reverse.dart`, held to
 * `fixtures/route_reverse_cases.json`.
 */

import { haversineMetres } from '../runs/run_stats';
import { parseCutoff, parseTarget, sortMarkers, type MarkerLike } from './route_markers';

export interface ReverseLinePoint {
	lat: number;
	lng: number;
	ele?: number | null;
}

export interface ReversibleMarker extends MarkerLike {
	meta?: unknown;
}

/** Ends this close are one place, as in the route follower's `CLOSED_GAP_M`. */
const CLOSED_GAP_M = 50;

/** The line from its far end. The points are the same objects, the array is new. */
export function reverseLine<T>(line: readonly T[]): T[] {
	return [...line].reverse();
}

/**
 * The climb of the route run backwards: the descent of the route as saved.
 *
 * Stated from the stored climb and the line's two ends, as `routeElevation`
 * states the descent, because the points are thinner than the data the climb
 * was measured on. A line that ends where it began climbs the same both ways.
 * Null when neither says.
 */
export function reverseClimbM(
	climbM: number | null | undefined,
	line: readonly ReverseLinePoint[],
): number | null {
	if (climbM == null || !Number.isFinite(climbM) || line.length < 2) return null;
	const first = line[0];
	const last = line[line.length - 1];
	const from = first.ele;
	const to = last.ele;
	if (from != null && to != null && Number.isFinite(from) && Number.isFinite(to)) {
		const climb = climbM - (to - from);
		return climb >= 0 ? climb : null;
	}
	return haversineMetres(first.lat, first.lng, last.lat, last.lng) <= CLOSED_GAP_M ? climbM : null;
}

/** A marker's extras without the times that only hold in the route's own direction. */
export function reverseMarkerMeta(meta: unknown): Record<string, unknown> {
	if (meta == null || typeof meta !== 'object' || Array.isArray(meta)) return {};
	const out = { ...(meta as Record<string, unknown>) };
	delete out.cutoff_elapsed_s;
	delete out.target_elapsed_s;
	delete out.target_clock;
	return out;
}

/**
 * The markers in the order they are met running the other way, each measured
 * from the new start. `lineLengthM` is the length of the line being shown. A
 * marker with no position keeps none.
 */
export function reverseMarkers<T extends ReversibleMarker>(
	markers: readonly T[],
	lineLengthM: number,
): T[] {
	return sortMarkers(
		markers.map((mk) => ({
			...mk,
			position_m: mk.position_m == null ? null : Math.max(0, lineLengthM - mk.position_m),
			meta: reverseMarkerMeta(mk.meta),
		})),
	);
}

/** Whether reversing leaves any marker's time out, so the page can say so. */
export function reverseDropsTimes(markers: readonly { meta?: unknown }[]): boolean {
	return markers.some(
		(mk) => parseCutoff(mk.meta)?.elapsedS !== undefined || parseTarget(mk.meta) !== null,
	);
}
